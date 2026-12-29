import Foundation

/// The rules someone added for Claude Code's auto mode, from `autoMode` in ~/.claude/settings.json.
/// Claude Code reads this block from user settings, not from a project's settings.
public struct AutoModeRules: Equatable, Sendable {
    public enum List: String, CaseIterable, Sendable {
        case environment, allow, softDeny = "soft_deny", hardDeny = "hard_deny"
    }
    public typealias Problem = ClaudeSettings.Problem

    /// Stands for Claude Code's built-in entries. A list without it replaces them.
    public static let defaults = "$defaults"
    public static let file = ClaudeSettings.file

    /// Only the lists the file sets, exactly as written.
    public var lists: [List: [String]] = [:]

    public func own(_ l: List) -> [String] { lists[l]?.filter { $0 != Self.defaults } ?? [] }
    public func builtInsOff(_ l: List) -> Bool { lists[l].map { !$0.contains(Self.defaults) } ?? false }
    public var count: Int { List.allCases.reduce(0) { $0 + own($1).count } }

    public static func load(_ home: Home) throws -> AutoModeRules {
        guard let d = try ClaudeSettings.contents(home) else { return .init() }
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
        try ClaudeSettings.write(home) { old in
            guard try (old.map(parse) ?? .init()).lists[list] == before else { throw Problem.changed }
            return try ClaudeSettings.edit(old ?? Data("{}\n".utf8), ["autoMode", list.rawValue], entries)
        }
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
