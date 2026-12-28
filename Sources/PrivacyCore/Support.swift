import Foundation
import Darwin

/// File access rooted at a home folder, so tests can point it at a fixture.
public struct Home: Sendable {
    public let path: String
    /// Set when the scanner itself holds Full Disk Access.
    public var fullDisk = false

    public init(_ path: String = NSHomeDirectory()) { self.path = path }

    public func callAsFunction(_ rel: String) -> String { path + "/" + rel }
    public func short(_ p: String) -> String {
        p == path ? "~" : p.hasPrefix(path + "/") ? "~" + p.dropFirst(path.count) : p
    }
    public func expand(_ p: String) -> String {
        p == "~" ? path : p.hasPrefix("~/") ? path + p.dropFirst(1) : p
    }
    public func exists(_ p: String) -> Bool { FileManager.default.fileExists(atPath: p) }

    /// Opening files here makes macOS show a permission prompt, so the scanner stays out.
    public func isGuarded(_ p: String) -> Bool {
        guard !fullDisk else { return false }
        return ["Desktop", "Documents", "Downloads", "Library/Mobile Documents", "Library/CloudStorage"]
            .contains { p == self($0) || p.hasPrefix(self($0) + "/") } || p.hasPrefix("/Volumes/")
    }
    public func data(_ p: String) -> Data? {
        isGuarded(p) ? nil : FileManager.default.contents(atPath: p)
    }
    /// JSON5 parsing covers the comments and trailing commas editors allow.
    public func json(_ p: String) -> [String: Any]? {
        guard let d = data(p) else { return nil }
        return (try? JSONSerialization.jsonObject(with: d, options: [.json5Allowed])) as? [String: Any]
    }
    public func text(_ p: String) -> String? { data(p).flatMap { String(data: $0, encoding: .utf8) } }
}

extension Dictionary where Key == String, Value == Any {
    func dict(_ k: String) -> [String: Any]? { self[k] as? [String: Any] }
    func bool(_ k: String) -> Bool? { self[k] as? Bool }
    func str(_ k: String) -> String? { self[k] as? String }
    func strs(_ k: String) -> [String]? { self[k] as? [String] }
}

/// Just enough TOML for Codex's config: tables, dotted and quoted keys, and raw scalar values.
public struct Toml: Sendable {
    public private(set) var entries: [(path: [String], value: String)] = []
    public private(set) var tables: [[String]] = []

    public init(_ text: String) {
        var table: [String] = []
        var closing: String?          // inside a multi-line string
        var pending: (path: [String], value: String)?   // inside a multi-line array or inline table
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if let c = closing { if line.contains(c) { closing = nil }; continue }
            if var p = pending {
                p.value += " " + Self.stripComment(line)
                if Self.balanced(p.value) { entries.append(p); pending = nil } else { pending = p }
                continue
            }
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line.hasPrefix("[") {
                let body = Self.stripComment(line).trimmingCharacters(in: CharacterSet(charactersIn: "[] \t"))
                table = Self.keys(body); tables.append(table)
                continue
            }
            guard let eq = Self.firstUnquoted("=", in: line) else { continue }
            let path = table + Self.keys(String(line[..<eq]))
            let value = String(line[line.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            if let q = ["\"\"\"", "'''"].first(where: { value.hasPrefix($0) }) {
                if !value.dropFirst(3).contains(q) { closing = q }
                entries.append((path, "<text>")); continue
            }
            let v = Self.stripComment(value)
            if Self.balanced(v) { entries.append((path, v)) } else { pending = (path, v) }
        }
    }

    public func raw(_ path: String...) -> String? { entries.last { $0.path == path }?.value }
    public func string(_ path: String...) -> String? { entries.last { $0.path == path }.map { Self.unquote($0.value) } }
    public func bool(_ path: String...) -> Bool? {
        switch entries.last(where: { $0.path == path })?.value { case "true": true; case "false": false; default: nil }
    }
    /// Names of the tables directly under `prefix`, in file order.
    public func children(of prefix: String) -> [String] {
        var seen = Set<String>()
        return (tables + entries.map(\.path)).filter { $0.count > 1 && $0[0] == prefix }.map { $0[1] }
            .filter { seen.insert($0).inserted }
    }

    static func unquote(_ s: String) -> String {
        guard s.count >= 2, let f = s.first, f == s.last, f == "\"" || f == "'" else { return s }
        return String(s.dropFirst().dropLast())
    }
    private static func scan(_ s: String, _ body: (String.Index, Character) -> Bool) {
        var quote: Character?, escaped = false
        for i in s.indices {
            let c = s[i]
            if escaped { escaped = false; continue }
            if let q = quote { if c == "\\" && q == "\"" { escaped = true } else if c == q { quote = nil }; continue }
            if c == "\"" || c == "'" { quote = c; continue }
            if !body(i, c) { return }
        }
    }
    private static func firstUnquoted(_ ch: Character, in s: String) -> String.Index? {
        var hit: String.Index?
        scan(s) { i, c in if c == ch { hit = i; return false }; return true }
        return hit
    }
    private static func stripComment(_ s: String) -> String {
        guard let i = firstUnquoted("#", in: s) else { return s }
        return s[..<i].trimmingCharacters(in: .whitespaces)
    }
    private static func balanced(_ s: String) -> Bool {
        var depth = 0
        scan(s) { _, c in if "[{".contains(c) { depth += 1 }; if "]}".contains(c) { depth -= 1 }; return true }
        return depth <= 0
    }
    private static func keys(_ s: String) -> [String] {
        var out: [String] = [], start = s.startIndex
        scan(s) { i, c in
            if c == "." { out.append(String(s[start..<i])); start = s.index(after: i) }
            return true
        }
        out.append(String(s[start...]))
        return out.map { unquote($0.trimmingCharacters(in: .whitespaces)) }
    }
}

public enum SecretNames {
    static let words: Set<String> = ["KEY", "KEYS", "APIKEY", "TOKEN", "TOKENS", "SECRET", "SECRETS", "PASSWORD",
                                     "PASSWD", "PASSPHRASE", "CREDENTIAL", "CREDENTIALS", "PAT", "DSN", "AUTHORIZATION"]
    /// Handshake variables the tools create for themselves. They are not the user's secrets.
    static let internalPrefixes = ["GIT_CONFIG_KEY_", "CLAUDE_CODE_", "CODEX_", "T3CODE_", "BROWSER_USE_", "NODE_REPL_", "CURSOR_", "VSCODE_"]

    public static func looksSecret(_ name: String) -> Bool {
        let n = name.uppercased()
        if internalPrefixes.contains(where: n.hasPrefix) { return false }
        if n == "DATABASE_URL" { return true }
        return !words.isDisjoint(with: n.split { "_-.".contains($0) }.map(String.init))
    }
}

/// Environment variables whose values may be read, because they are privacy switches and not secrets.
enum Switches {
    static let names: Set<String> = [
        "DISABLE_TELEMETRY", "DO_NOT_TRACK", "DISABLE_ERROR_REPORTING", "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC",
        "CLAUDE_CODE_ENABLE_TELEMETRY", "OTEL_LOG_USER_PROMPTS", "GEMINI_TELEMETRY_ENABLED", "T3CODE_TELEMETRY_ENABLED",
        "CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_VERTEX", "CLAUDE_CODE_USE_FOUNDRY",
    ]
    static func on(_ v: String?) -> Bool { v.map { !["", "0", "false", "no", "off"].contains($0.lowercased()) } ?? false }
}

public struct ShellProfile: Sendable {
    public var names: [String: String] = [:]     // variable -> file
    public var switches: [String: String] = [:]

    public init(_ home: Home) {
        for f in [".zshenv", ".zprofile", ".zshrc", ".bash_profile", ".bashrc", ".profile"] {
            for line in (home.text(home(f)) ?? "").split(separator: "\n") {
                let t = line.trimmingCharacters(in: .whitespaces)
                guard t.hasPrefix("export "), let eq = t.firstIndex(of: "=") else { continue }
                let name = t[t.index(t.startIndex, offsetBy: 7)..<eq].trimmingCharacters(in: .whitespaces)
                names[name] = "~/" + f
                if Switches.names.contains(name) {
                    let v = t[t.index(after: eq)...].split(whereSeparator: { " #;".contains($0) }).first ?? ""
                    switches[name] = v.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                }
            }
        }
    }
}

public struct RunningProcess: Sendable {
    public var pid: Int32
    public var path: String
    /// Command-line options only. Prompts can be passed as arguments, so the rest is dropped.
    public var flags: [String]
    /// The program and script, to recognise tools that run inside Node.
    public var programs: [String]
    public var envNames: Set<String>
    public var switches: [String: String]
    /// Codex session logs this process has open. Codex keeps the log of every loaded session open.
    public var sessionLogs: [String] = []

    /// Decodes a KERN_PROCARGS2 buffer. Environment values are discarded here, except privacy switches.
    public init?(pid: Int32, path: String, buffer: [UInt8]) {
        guard buffer.count > 4 else { return nil }
        let argc = Int(buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        var i = 4
        func next() -> String? {
            guard i < buffer.count else { return nil }
            let end = buffer[i...].firstIndex(of: 0) ?? buffer.count
            defer { i = end + 1 }
            return String(decoding: buffer[i..<end], as: UTF8.self)
        }
        _ = next()
        while i < buffer.count, buffer[i] == 0 { i += 1 }
        var args: [String] = []
        for _ in 0..<max(0, argc) { if let a = next() { args.append(a) } }
        self.pid = pid; self.path = path
        programs = Array(args.prefix(2))
        flags = []
        for (n, a) in args.enumerated() where (a.hasPrefix("--") || a == "-y") && a.count < 60 && !a.contains(" ") {
            flags.append(a)
            if ["--permission-mode", "--sandbox", "--approval-mode", "--ask-for-approval"].contains(a), n + 1 < args.count {
                flags[flags.count - 1] = a + "=" + args[n + 1].prefix(30)
            }
        }
        envNames = []; switches = [:]
        while let e = next(), !e.isEmpty {
            guard let eq = e.firstIndex(of: "=") else { continue }
            let name = String(e[..<eq])
            envNames.insert(name)
            if Switches.names.contains(name) { switches[name] = String(e[e.index(after: eq)...]) }
        }
    }

    public static func all() -> [RunningProcess] {
        var pids = [Int32](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let n = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
        return pids.prefix(Int(max(0, n))).compactMap { pid in
            var buf = [CChar](repeating: 0, count: 4096)
            guard pid > 0, proc_pidpath(pid, &buf, 4096) > 0 else { return nil }
            var mib = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
            guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 else { return nil }
            var args = [UInt8](repeating: 0, count: size)
            guard sysctl(&mib, 3, &args, &size, nil, 0) == 0 else { return nil }
            var p = RunningProcess(pid: pid, path: String(cString: buf), buffer: Array(args.prefix(size)))
            if (p?.path as NSString?)?.lastPathComponent == "codex" {
                p?.sessionLogs = openFiles(pid).filter { $0.contains("/sessions/") && ($0 as NSString).lastPathComponent.hasPrefix("rollout-") && $0.hasSuffix(".jsonl") }
            }
            return p
        }
    }

    static func openFiles(_ pid: Int32) -> [String] {
        let one = MemoryLayout<proc_fdinfo>.stride
        let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard size > 0 else { return [] }
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(size) / one + 16)
        let got = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(fds.count * one))
        return fds.prefix(Int(max(0, got)) / one).filter { $0.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) }.compactMap { fd in
            var info = vnode_fdinfowithpath()
            let n = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
            guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, n) == n else { return nil }
            return withUnsafeBytes(of: &info.pvip.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        }
    }
}

func plural(_ n: Int, _ one: String, _ many: String? = nil) -> String { "\(n.formatted()) \(n == 1 ? one : many ?? one + "s")" }
func list(_ items: [String], max: Int = 6) -> String {
    items.count <= max ? items.joined(separator: ", ") : items.prefix(max).joined(separator: ", ") + " and \(items.count - max) more"
}
