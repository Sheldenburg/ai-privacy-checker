import Foundation

/// Changes whether Claude Code trusts a folder, in ~/.claude.json.
/// This is the only place the app edits another tool's file, and it only runs when someone clicks a button.
/// It replaces only the `true` or `false` of the chosen folders and leaves every other byte alone, because the file also holds account details.
public struct TrustFile: Sendable {
    public enum Problem: Error, LocalizedError {
        case unreadable, notListed, busy, unexpected
        public var errorDescription: String? {
            switch self {
            case .unreadable: "Couldn't read ~/.claude.json. Nothing was changed."
            case .notListed: "This folder is no longer in ~/.claude.json. Nothing was changed."
            case .busy: "Claude Code is saving this file right now. Nothing was changed. Try again in a moment."
            case .unexpected: "The edit would have changed more than the chosen folders, so nothing was saved."
            }
        }
    }

    let url: URL
    public init(_ home: Home) { url = URL(fileURLWithPath: home(".claude.json")).resolvingSymlinksInPath() }

    public func set(_ folder: String, trusted: Bool) throws { try set([folder], trusted: trusted) }

    /// Changes all the folders in one save, or none of them.
    public func set(_ folders: [String], trusted: Bool) throws {
        try locked {
            for _ in 0..<5 {
                guard let before = try? Data(contentsOf: url) else { throw Problem.unreadable }
                let after = try folders.reduce(before) { try Self.edit($0, folder: $1, trusted: trusted) }
                if after == before { return }
                let fm = FileManager.default
                let mode = (try? fm.attributesOfItem(atPath: url.path)[.posixPermissions]) ?? 0o600
                let temp = url.deletingLastPathComponent().appendingPathComponent(".claude.json.\(UUID().uuidString).tmp")
                defer { try? fm.removeItem(at: temp) }
                guard fm.createFile(atPath: temp.path, contents: after, attributes: [.posixPermissions: mode]) else { throw CocoaError(.fileWriteUnknown) }
                // Start again if Claude Code saved the file in the meantime.
                guard (try? Data(contentsOf: url)) == before else { continue }
                guard rename(temp.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
                return
            }
            throw Problem.busy
        }
    }

    /// Claude Code marks the file as in use with a folder next to it.
    private func locked(_ work: () throws -> Void) throws {
        let lock = url.path + ".lock"
        for _ in 0..<20 {
            if mkdir(lock, 0o700) == 0 { defer { rmdir(lock) }; return try work() }
            guard errno == EEXIST else { throw CocoaError(.fileWriteNoPermission) }
            let changed = (try? FileManager.default.attributesOfItem(atPath: lock)[.modificationDate]) as? Date
            // Left behind by a crash.
            if let changed, changed.timeIntervalSinceNow < -30 { return try work() }
            usleep(100_000)
        }
        throw Problem.busy
    }

    static func edit(_ data: Data, folder: String, trusted: Bool) throws -> Data {
        guard let old = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Problem.unreadable }
        let path = ["projects", folder, "hasTrustDialogAccepted"]
        let bytes = [UInt8](data)
        guard let r = JSONLocator(bytes).find(path) else { throw Problem.notListed }
        guard ["true", "false"].contains(String(decoding: bytes[r], as: UTF8.self)) else { throw Problem.unexpected }
        let out = Data(bytes[..<r.lowerBound] + Array((trusted ? "true" : "false").utf8) + bytes[r.upperBound...])
        // Check the result: this one value differs and nothing else does.
        var want = old, projects = old["projects"] as? [String: Any] ?? [:], entry = projects[folder] as? [String: Any] ?? [:]
        entry[path[2]] = trusted; projects[folder] = entry; want["projects"] = projects
        guard let new = try? JSONSerialization.jsonObject(with: out) as? [String: Any], (new as NSDictionary).isEqual(to: want) else { throw Problem.unexpected }
        return out
    }
}

/// Finds where a value sits in JSON text that is already known to be valid.
struct JSONLocator {
    let b: [UInt8]
    init(_ b: [UInt8]) { self.b = b }

    func find(_ path: [String]) -> Range<Int>? {
        var at = space(0)
        for (depth, key) in path.enumerated() {
            guard at < b.count, b[at] == UInt8(ascii: "{") else { return nil }
            var i = space(at + 1), found: Range<Int>?
            while i < b.count, b[i] == UInt8(ascii: "\"") {
                let end = string(i), name = try? JSONDecoder().decode(String.self, from: Data(b[i..<end]))
                let v = space(space(end) + 1), stop = value(v)
                if name == key { found = v..<stop }     // the last duplicate wins, as in JavaScript
                i = space(stop)
                if i < b.count, b[i] == UInt8(ascii: ",") { i = space(i + 1) }
            }
            guard let found else { return nil }
            if depth == path.count - 1 { return found }
            at = found.lowerBound
        }
        return nil
    }
    private func space(_ i: Int) -> Int { var i = i; while i < b.count, [32, 9, 10, 13].contains(b[i]) { i += 1 }; return i }
    /// Index just after the string that starts at `i`.
    private func string(_ i: Int) -> Int {
        var i = i + 1
        while i < b.count, b[i] != UInt8(ascii: "\"") { i += b[i] == UInt8(ascii: "\\") ? 2 : 1 }
        return min(i + 1, b.count)
    }
    private func value(_ start: Int) -> Int {
        var i = start, depth = 0
        while i < b.count {
            switch b[i] {
            case UInt8(ascii: "\""): i = string(i); if depth == 0 { return i }; continue
            case UInt8(ascii: "{"), UInt8(ascii: "["): depth += 1
            case UInt8(ascii: "}"), UInt8(ascii: "]"):
                if depth == 0 { return i }
                depth -= 1
                if depth == 0 { return i + 1 }
            case UInt8(ascii: ","), 32, 9, 10, 13: if depth == 0 { return i }
            default: break
            }
            i += 1
        }
        return i
    }
}
