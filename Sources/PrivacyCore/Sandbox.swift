import Foundation

/// Claude Code's shell sandbox, from `sandbox` in ~/.claude/settings.json.
/// Covers the on/off settings and lists that work on a Mac and that a user, not only an administrator, can set.
public struct SandboxSettings: Equatable, Sendable {
    public enum Value: Equatable, Sendable { case flag(Bool), list([String]) }
    public enum Entry: Sendable { case path, domain, command, variable, other }

    public enum Key: String, CaseIterable, Sendable {
        case enabled, autoAllow = "autoAllowBashIfSandboxed", unsandboxed = "allowUnsandboxedCommands", required = "failIfUnavailable"
        case allowWrite = "filesystem.allowWrite", denyWrite = "filesystem.denyWrite", denyRead = "filesystem.denyRead", allowRead = "filesystem.allowRead"
        case strictDomains = "network.strictAllowlist", allowedDomains = "network.allowedDomains", deniedDomains = "network.deniedDomains"
        case hideCredentials = "credentials.preset", hiddenVariables = "credentials.envVars"
        case excluded = "excludedCommands", localServers = "network.allowLocalBinding", newRepositories = "allowNewRepositories"
        case appleEvents = "allowAppleEvents", sockets = "network.allowUnixSockets", allSockets = "network.allowAllUnixSockets"
        case machServices = "network.allowMachLookup", trustService = "enableWeakerNetworkIsolation", filesOpen = "filesystem.disabled"

        var path: [String] { ["sandbox"] + rawValue.split(separator: ".").map(String.init) }

        /// What Claude Code does when a switch isn't set. Nil for a list.
        public var standard: Bool? { entry != nil ? nil : self == .unsandboxed || self == .hideCredentials }
        /// What a list holds. Nil for a switch.
        public var entry: Entry? {
            switch self {
            case .allowWrite, .denyWrite, .denyRead, .allowRead, .sockets: .path
            case .allowedDomains, .deniedDomains: .domain
            case .excluded: .command
            case .hiddenVariables: .variable
            case .machServices: .other
            default: nil
            }
        }

        /// Nil when the value isn't one this app can edit without losing something.
        func read(_ v: Any) -> Value? {
            if self == .hideCredentials { return (v as? String).flatMap { ["standard": .flag(true), "none": .flag(false)][$0] } }
            if self == .hiddenVariables {
                guard let all = v as? [[String: String]], all.allSatisfy({ $0.count == 2 && $0["mode"] == "deny" && $0["name"] != nil }) else { return nil }
                return .list(all.compactMap { $0["name"] })
            }
            if entry != nil { return (v as? [String]).map(Value.list) }
            // A plain cast would also accept the numbers 0 and 1.
            guard CFGetTypeID(v as CFTypeRef) == CFBooleanGetTypeID(), let f = v as? Bool else { return nil }
            return .flag(f)
        }
        func json(_ v: Value) -> Any {
            switch v {
            case .flag(let f): self == .hideCredentials ? (f ? "standard" : "none") : f
            case .list(let a): self == .hiddenVariables ? a.map { ["name": $0, "mode": "deny"] } : a
            }
        }

        /// Why Claude Code wouldn't use this entry as meant, or nil if it looks right.
        public func problem(with s: String) -> String? {
            switch entry {
            case .path where !s.hasPrefix("/") && !s.hasPrefix("~/"):
                return "Start the path with / or ~/"
            case .domain:
                let name = s.hasPrefix("*.") ? String(s.dropFirst(2)) : s
                if name.isEmpty || name.contains(where: { $0 == "/" || $0.isWhitespace }) { return "Use only the domain, such as github.com" }
                if name.contains("*") { return "* only works at the start, as in *.example.com" }
                return nil
            case .variable where s.wholeMatch(of: #/[A-Za-z_][A-Za-z0-9_]*/#) == nil:
                return "Use only the variable's name, such as GITHUB_TOKEN"
            default: return nil
            }
        }
    }

    /// Only what the file sets.
    public var values: [Key: Value] = [:]
    /// Set in a form that can't be edited here, such as a masked variable.
    public var unreadable: Set<Key> = []
    /// Set in the file, but not covered by `Key`.
    public var others: [String] = []

    public func isOn(_ k: Key) -> Bool { if case .flag(let f)? = values[k] { f } else { k.standard ?? false } }
    public func list(_ k: Key) -> [String] { if case .list(let a)? = values[k] { a } else { [] } }

    public static func load(_ home: Home) throws -> SandboxSettings {
        try ClaudeSettings.contents(home).map(parse) ?? .init()
    }

    static func parse(_ d: Data) throws -> SandboxSettings {
        guard let root = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { throw ClaudeSettings.Problem.unreadable }
        guard let raw = root["sandbox"] else { return .init() }
        guard let block = raw as? [String: Any] else { throw ClaudeSettings.Problem.unreadable }
        var out = SandboxSettings()
        func add(_ name: String, _ v: Any) {
            guard let k = Key(rawValue: name) else { out.others.append(name); return }
            if let value = k.read(v) { out.values[k] = value } else { out.unreadable.insert(k) }
        }
        for (name, v) in block {
            guard ["filesystem", "network", "credentials"].contains(name) else { add(name, v); continue }
            guard let group = v as? [String: Any] else { throw ClaudeSettings.Problem.unreadable }
            for (inner, v) in group { add("\(name).\(inner)", v) }
        }
        out.others.sort()
        return out
    }

    /// Saves one setting, unless it no longer holds `before`. Nil or an empty list removes it, so Claude Code's default applies.
    public static func save(_ key: Key, _ value: Value?, replacing before: Value?, home: Home) throws {
        try ClaudeSettings.write(home) { old in
            let now = try old.map(parse) ?? .init()
            guard !now.unreadable.contains(key), now.values[key] == before else { throw ClaudeSettings.Problem.changed }
            return try ClaudeSettings.edit(old ?? Data("{}\n".utf8), key.path, value == .list([]) ? nil : value.map(key.json))
        }
    }

    public struct Override: Equatable, Sendable {
        public let file: String, on: Bool
    }
    /// Projects that turn the sandbox on or off themselves, which wins over the user's own setting.
    public static func overrides(in folders: [String], home: Home) -> [Override] {
        folders.compactMap { f in
            // Claude Code prefers the local file.
            ["settings.local.json", "settings.json"].lazy.map { home.expand(f) + "/.claude/" + $0 }.filter { $0 != home.expand(ClaudeSettings.file) }
                .compactMap { p in home.json(p)?.dict("sandbox")?.bool("enabled").map { Override(file: home.short(p), on: $0) } }.first
        }
    }
}
