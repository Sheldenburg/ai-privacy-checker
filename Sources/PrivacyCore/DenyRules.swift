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
}
