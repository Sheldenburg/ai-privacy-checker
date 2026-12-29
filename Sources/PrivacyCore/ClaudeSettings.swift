import Foundation

/// Changes one setting at a time in ~/.claude/settings.json and leaves the rest of the file as it was written.
public enum ClaudeSettings {
    public enum Problem: Error, LocalizedError {
        case unreadable, changed, unexpected
        public var errorDescription: String? {
            switch self {
            case .unreadable: "~/.claude/settings.json has something this page can't read, so nothing can be changed here. Open the file to check it."
            case .changed: "These settings changed on disk since you opened this page. Nothing was saved. The page now shows the new version."
            case .unexpected: "The edit would have changed more than this setting, so nothing was saved."
            }
        }
    }

    public static let file = "~/.claude/settings.json"

    /// Nil when there is no file, or an empty one.
    static func contents(_ home: Home) throws -> Data? {
        let p = home.expand(file)
        guard FileManager.default.fileExists(atPath: p) else { return nil }
        guard let d = FileManager.default.contents(atPath: p) else { throw Problem.unreadable }
        return d.allSatisfy { [32, 9, 10, 13].contains($0) } ? nil : d
    }

    /// Replaces the file with what `change` makes of it, in one step.
    static func write(_ home: Home, _ change: (Data?) throws -> Data) throws {
        let fm = FileManager.default, url = URL(fileURLWithPath: home.expand(file)).resolvingSymlinksInPath()
        for _ in 0..<5 {
            let old = try contents(home), new = try change(old)
            let dir = url.deletingLastPathComponent()
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            guard old == nil || fm.isWritableFile(atPath: url.path) else { throw CocoaError(.fileWriteNoPermission) }
            let mode = (try? fm.attributesOfItem(atPath: url.path)[.posixPermissions]) ?? 0o600
            let temp = dir.appendingPathComponent(".settings.json.\(UUID().uuidString).tmp")
            defer { try? fm.removeItem(at: temp) }
            guard fm.createFile(atPath: temp.path, contents: new, attributes: [.posixPermissions: mode]) else { throw CocoaError(.fileWriteUnknown) }
            // Start again if something else saved the file in the meantime.
            guard try contents(home) == old else { continue }
            guard rename(temp.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
            return
        }
        throw Problem.changed
    }

    /// Sets the value at `path`. Nil removes it, along with any object that leaves empty.
    static func edit(_ data: Data, _ path: [String], _ value: Any?) throws -> Data {
        guard let old = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Problem.unreadable }
        let want = setting(old, path[...], value)
        if (want as NSDictionary).isEqual(to: old) { return data }
        let e = JSONEditor([UInt8](data)), out: [UInt8]?
        if let value { out = e.set(path, value) } else {
            // The outermost object that's no longer needed, or the value itself.
            var keep = 0, at = want
            while keep < path.count - 1, let next = at[path[keep]] as? [String: Any] { at = next; keep += 1 }
            out = e.remove(Array(path[...keep]))
        }
        // Check the result: this setting differs and nothing else does.
        guard let out, let new = try? JSONSerialization.jsonObject(with: Data(out)) as? [String: Any], (new as NSDictionary).isEqual(to: want) else { throw Problem.unexpected }
        return Data(out)
    }

    private static func setting(_ d: [String: Any], _ path: ArraySlice<String>, _ value: Any?) -> [String: Any] {
        guard let key = path.first else { return d }
        var d = d
        if path.count == 1 { d[key] = value; return d }
        let inner = setting(d[key] as? [String: Any] ?? [:], path.dropFirst(), value)
        d[key] = inner.isEmpty ? nil : inner
        return d
    }
}

/// Changes one value in JSON text and keeps the rest of the text as it was written.
struct JSONEditor {
    let b: [UInt8]
    init(_ b: [UInt8]) { self.b = b }
    private func blank(_ i: Int) -> Bool { [32, 9, 10, 13].contains(b[i]) }

    func find(_ path: [String]) -> Range<Int>? {
        if !path.isEmpty { return JSONLocator(b).find(path) }
        guard let first = b.indices.first(where: { !blank($0) }), let last = b.indices.last(where: { !blank($0) }) else { return nil }
        return first..<last + 1
    }
    /// Follows the file's own indentation, taken from its first line that has any.
    func indent(_ depth: Int) -> String {
        for line in b.split(separator: 10).dropFirst() {
            let lead = line.prefix { $0 == 32 || $0 == 9 }
            if !lead.isEmpty, lead.count < line.count { return String(repeating: String(decoding: lead, as: UTF8.self), count: depth) }
        }
        return String(repeating: "  ", count: depth)
    }
    func string(_ s: String) -> String {
        let e = JSONEncoder(); e.outputFormatting = .withoutEscapingSlashes
        return String(decoding: (try? e.encode(s)) ?? Data("\"\"".utf8), as: UTF8.self)
    }
    /// Text for the values these settings use: true or false, text, lists, and small objects on one line.
    func text(_ v: Any, depth: Int) -> String? {
        switch v {
        case let s as String: return string(s)
        case let f as Bool: return f ? "true" : "false"
        case let a as [Any]:
            let items = a.compactMap { text($0, depth: depth + 1) }
            guard items.count == a.count else { return nil }
            return a.isEmpty ? "[]" : "[\n" + items.map { indent(depth + 1) + $0 }.joined(separator: ",\n") + "\n\(indent(depth))]"
        case let o as [String: String]: return "{ " + o.sorted { $0.key > $1.key }.map { "\(string($0.key)): \(string($0.value))" }.joined(separator: ", ") + " }"
        default: return nil
        }
    }
    /// Sets the value at `path`, adding the objects that lead to it when they're missing.
    func set(_ path: [String], _ value: Any) -> [UInt8]? {
        guard var new = text(value, depth: path.count) else { return nil }
        if find(path) != nil { return replace(path, with: new) }
        var have = path.count - 1
        while have > 0, find(Array(path[..<have])) == nil { have -= 1 }
        for d in stride(from: path.count - 1, to: have, by: -1) { new = "{\n\(indent(d + 1))\(string(path[d])): \(new)\n\(indent(d))}" }
        return insert(path[have], new, into: Array(path[..<have]))
    }
    func replace(_ path: [String], with text: String) -> [UInt8]? {
        find(path).map { Array(b[..<$0.lowerBound]) + Array(text.utf8) + Array(b[$0.upperBound...]) }
    }
    /// Adds a member at the end of the object at `path`.
    func insert(_ key: String, _ text: String, into path: [String]) -> [UInt8]? {
        guard let r = find(path), b[r.lowerBound] == UInt8(ascii: "{") else { return nil }
        let close = r.upperBound - 1
        guard let last = (r.lowerBound..<close).last(where: { !blank($0) }) else { return nil }
        let member = "\n\(indent(path.count + 1))\(string(key)): \(text)"
        if last == r.lowerBound { return Array(b[...last]) + Array((member + "\n" + indent(path.count)).utf8) + Array(b[close...]) }
        return Array(b[...last]) + Array(("," + member).utf8) + Array(b[(last + 1)...])
    }
    /// Takes out a member together with its key and one comma.
    func remove(_ path: [String]) -> [UInt8]? {
        guard let v = find(path), let parent = find(Array(path.dropLast())) else { return nil }
        // Back over the colon and the key.
        guard var i = (parent.lowerBound..<v.lowerBound).last(where: { b[$0] == UInt8(ascii: ":") }) else { return nil }
        repeat { i -= 1 } while blank(i)
        repeat { i -= 1 } while !(b[i] == UInt8(ascii: "\"") && b[i - 1] != UInt8(ascii: "\\"))
        var start = i, end = v.upperBound
        while blank(start - 1) { start -= 1 }
        if b[start - 1] == UInt8(ascii: ",") { start -= 1 }
        else if let c = (end..<parent.upperBound).first(where: { !blank($0) }), b[c] == UInt8(ascii: ",") { end = c + 1 }
        return Array(b[..<start]) + Array(b[end...])
    }
}
