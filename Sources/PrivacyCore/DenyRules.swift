import Foundation

/// Claude Code's deny rules, from `permissions.deny` in ~/.claude/settings.json. Claude Code checks them before auto mode does, in every
/// permission mode. They match text patterns, unlike auto mode's own rules, which a model reads.
public enum DenyRules {
    static let path = ["permissions", "deny"]

    /// Nil when the file has no such list.
    public static func load(_ home: Home) throws -> [String]? { try ClaudeSettings.contents(home).flatMap { try SettingsList.read($0, path) } }
    public static func save(_ rules: [String]?, replacing before: [String]?, home: Home) throws {
        try SettingsList.save(path, rules, replacing: before, home: home)
    }

    public enum Kind: String, CaseIterable, Sendable { case command, file, website, other }

    /// Turns what someone typed into a rule. Nil when it can't be one. A finished rule is kept as it is, whatever the kind.
    public static func rule(_ kind: Kind, _ typed: String) -> String? {
        let s = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, !s.contains(where: \.isNewline) else { return nil }
        func matches(_ p: String) -> Bool { s.range(of: "^(?:\(p))$", options: .regularExpression) != nil }
        if matches(#"(?:[A-Z]|mcp__)[\w*-]*\(.+\)"#) { return s }
        switch kind {
        case .command:
            // Claude Code checks each part of a joined command by itself, so a rule with a joined one never matches.
            guard !s.contains(where: { ";|&".contains($0) }) else { return nil }
            // The ending also covers the command with nothing after it.
            return "Bash(\(s.contains("*") ? s : s + " *"))"
        case .file:
            // One slash would mean the folder of the settings file. Two mean the whole disk.
            let p = s.hasPrefix("/") && !s.hasPrefix("//") ? "/" + s : s
            return "Read(\(p.hasSuffix("/") ? p + "**" : p))"
        case .website:
            var h = s.lowercased()
            if let r = h.range(of: "://") { h = String(h[r.upperBound...]) }
            h = String(h.prefix { !"/?#:".contains($0) })
            return h.range(of: #"^[^\s@()]*[^\s@().]$"#, options: .regularExpression) == nil ? nil : "WebFetch(domain:\(h))"
        case .other:
            return matches(#"\*|(?:[A-Z]|mcp__)[\w*-]*"#) ? s : nil
        }
    }

    /// Whether a rule in the user's settings keeps Claude Code's file tools out of all of `rel`, a path in the home folder.
    /// Only `~/` and `//` paths count: the other forms are tied to the settings folder or to the folder a session runs in.
    static func blocksReading(_ rel: String, rule: String, home: Home) -> Bool {
        if ["*", "Read", "Read(*)"].contains(rule) { return true }
        guard rule.hasPrefix("Read("), rule.hasSuffix(")") else { return false }
        var p = String(rule.dropFirst(5).dropLast())
        if p.hasPrefix("//") { p.removeFirst() } else if p.hasPrefix("~/") { p = home.expand(p) } else { return false }
        func parts(_ s: String) -> [String] { s.split(separator: "/").map(String.init) }
        var pattern = parts(p), target = parts(home(rel))
        // "x/**" covers what is inside x, so it says nothing about x when x is a file.
        let inside = ["*", "**"].contains(pattern.last) || p.hasSuffix("/")
        while let l = pattern.last, ["*", "**"].contains(l) { pattern.removeLast(); if l == "*" { break } }
        var isFolder: ObjCBool = false
        if inside, !(FileManager.default.fileExists(atPath: home(rel), isDirectory: &isFolder) && isFolder.boolValue) { target.removeLast() }
        // A rule for a folder also covers everything below it.
        return (0...target.count).contains { matches(pattern[...], target.prefix($0)) }
    }

    /// Compares path parts one by one. "**" stands for any number of them.
    private static func matches(_ pattern: ArraySlice<String>, _ path: ArraySlice<String>) -> Bool {
        guard let first = pattern.first else { return path.isEmpty }
        if first == "**" { return (0...path.count).contains { matches(pattern.dropFirst(), path.dropFirst($0)) } }
        guard let part = path.first else { return false }
        return fnmatch(first, part, 0) == 0 && matches(pattern.dropFirst(), path.dropFirst())
    }
}
