import Foundation

/// The rules someone added for Claude Code's auto mode, from `autoMode` in ~/.claude/settings.json.
/// Claude Code reads this block from user settings, not from a project's settings.
public struct AutoModeRules: Equatable, Sendable {
    public enum List: String, CaseIterable, Sendable {
        case environment, allow, softDeny = "soft_deny", hardDeny = "hard_deny"
    }
    public enum Problem: Error, LocalizedError {
        case unreadable, changed, unexpected
        public var errorDescription: String? {
            switch self {
            case .unreadable: "~/.claude/settings.json has something this page can't read, so nothing can be changed here. Open the file to check it."
            case .changed: "These rules changed on disk since you opened this page. Nothing was saved. The page now shows the new version."
            case .unexpected: "The edit would have changed more than these rules, so nothing was saved."
            }
        }
    }

    /// Stands for Claude Code's built-in entries. A list without it replaces them.
    public static let defaults = "$defaults"
    public static let file = "~/.claude/settings.json"

    /// Only the lists the file sets, exactly as written.
    public var lists: [List: [String]] = [:]

    public func own(_ l: List) -> [String] { lists[l]?.filter { $0 != Self.defaults } ?? [] }
    public func builtInsOff(_ l: List) -> Bool { lists[l].map { !$0.contains(Self.defaults) } ?? false }
    public var count: Int { List.allCases.reduce(0) { $0 + own($1).count } }

    public static func load(_ home: Home) throws -> AutoModeRules {
        guard let d = try contents(home) else { return .init() }
        return try parse(d)
    }

    static func parse(_ d: Data) throws -> AutoModeRules {
        guard let root = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { throw Problem.unreadable }
        guard let raw = root["autoMode"] else { return .init() }
        guard let block = raw as? [String: Any] else { throw Problem.unreadable }
        var out = AutoModeRules()
        for l in List.allCases {
            guard let v = block[l.rawValue] else { continue }
            guard let s = v as? [String] else { throw Problem.unreadable }
            out.lists[l] = s
        }
        return out
    }

    /// Project settings that hold an `autoMode` block, which Claude Code ignores.
    public static func ignored(in folders: [String], home: Home) -> [String] {
        folders.flatMap { f in ["settings.json", "settings.local.json"].map { home.expand(f) + "/.claude/" + $0 } }
            .filter { $0 != home.expand(file) && home.json($0)?["autoMode"] != nil }.map(home.short)
    }

    /// Saves one list, unless it no longer holds `before`. Nil removes the list, which brings back the built-in one.
    public static func save(_ list: List, _ entries: [String]?, replacing before: [String]?, home: Home) throws {
        let fm = FileManager.default, url = URL(fileURLWithPath: home.expand(file)).resolvingSymlinksInPath()
        for _ in 0..<5 {
            let old = try contents(home)
            guard try (old.map(parse) ?? .init()).lists[list] == before else { throw Problem.changed }
            let new = try edit(old ?? Data("{}\n".utf8), list, entries)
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

    /// Nil when there is no file, or an empty one.
    private static func contents(_ home: Home) throws -> Data? {
        let p = home.expand(file)
        guard FileManager.default.fileExists(atPath: p) else { return nil }
        guard let d = FileManager.default.contents(atPath: p) else { throw Problem.unreadable }
        return d.allSatisfy { [32, 9, 10, 13].contains($0) } ? nil : d
    }

    static func edit(_ data: Data, _ list: List, _ entries: [String]?) throws -> Data {
        guard let old = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Problem.unreadable }
        var block = old["autoMode"] as? [String: Any] ?? [:], want = old
        block[list.rawValue] = entries
        want["autoMode"] = block.isEmpty ? nil : block
        if (want as NSDictionary).isEqual(to: old) { return data }

        let e = JSONEditor([UInt8](data)), path = ["autoMode", list.rawValue]
        let out: [UInt8]?
        if let entries {
            if e.find(path) != nil { out = e.replace(path, with: e.array(entries, depth: 2)) }
            else if e.find(["autoMode"]) != nil { out = e.insert(list.rawValue, e.array(entries, depth: 2), into: ["autoMode"]) }
            else { out = e.insert("autoMode", "{\n\(e.indent(2))\(e.string(list.rawValue)): \(e.array(entries, depth: 2))\n\(e.indent(1))}", into: []) }
        } else { out = e.remove(block.isEmpty ? ["autoMode"] : path) }
        // Check the result: these rules differ and nothing else does.
        guard let out, let new = try? JSONSerialization.jsonObject(with: Data(out)) as? [String: Any], (new as NSDictionary).isEqual(to: want) else { throw Problem.unexpected }
        return Data(out)
    }

    /// An older Claude Code doesn't know the command below and would send its words to Anthropic as a prompt.
    static let oldestWithRules = [2, 1, 228]

    /// The rules built into the newest Claude Code on this Mac. It prints them itself, so nothing has to be copied into the app.
    public static func builtIn(_ home: Home) -> AutoModeRules? {
        let copies = Scanner(home: home, processes: [], permissions: .init(readable: false, grants: [])).clis("claude")
        let newest = copies.compactMap { exe in run(exe, ["--version"]).flatMap(version).map { (exe: exe, version: $0) } }
            .max { $0.version.lexicographicallyPrecedes($1.version) }
        guard let newest, !newest.version.lexicographicallyPrecedes(oldestWithRules),
              let d = run(newest.exe, ["auto-mode", "defaults"]), let json = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        var r = AutoModeRules()
        for l in List.allCases { r.lists[l] = json[l.rawValue] as? [String] }
        return r.lists.isEmpty ? nil : r
    }

    /// Reads "2.1.357 (Claude Code)".
    static func version(_ d: Data) -> [Int]? {
        let parts = String(decoding: d, as: UTF8.self).prefix { $0.isNumber || $0 == "." }.split(separator: ".").compactMap { Int($0) }
        return parts.count == 3 ? parts : nil
    }

    private static func run(_ exe: String, _ args: [String]) -> Data? {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        p.currentDirectoryURL = FileManager.default.temporaryDirectory
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = (exe as NSString).deletingLastPathComponent + ":/usr/bin:/bin:/usr/sbin:/sbin"
        for k in ["DISABLE_TELEMETRY", "DISABLE_ERROR_REPORTING", "DISABLE_AUTOUPDATER", "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"] { env[k] = "1" }
        p.environment = env
        p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        DispatchQueue.global().asyncAfter(deadline: .now() + 20) { if p.isRunning { p.terminate() } }
        let d = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? d : nil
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
    func array(_ a: [String], depth: Int) -> String {
        a.isEmpty ? "[]" : "[\n" + a.map { indent(depth + 1) + string($0) }.joined(separator: ",\n") + "\n\(indent(depth))]"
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
