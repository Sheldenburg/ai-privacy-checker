import Foundation

/// What a tool actually did, taken from the session logs it keeps on this Mac.
/// Only modes, file paths and counts leave this type. Prompts and file contents are never kept.
public struct Activity: Sendable {
    /// Claude Code: the permission mode of each session's latest prompt.
    public var lastMode: [String: (at: String, mode: String)] = [:]
    public var folders: [String: (reads: Int, writes: Int)] = [:]
    public var sensitive: [String: Int] = [:]
    public var commands = 0

    public var topFolders: [FolderUse] {
        folders.map { FolderUse(path: $0.key, reads: $0.value.reads, writes: $0.value.writes) }
            .sorted { ($0.reads + $0.writes, $1.path) > ($1.reads + $1.writes, $0.path) }
    }

    // MARK: Claude Code

    public static func claude(_ home: Home, days: Int, now: Date = .now) -> Activity {
        var a = Activity(), seen = Set<String>()
        let cutoff = stamp(now, days)
        eachLine(in: home(".claude/projects"), newerThan: now.addingTimeInterval(-Double(days) * 86400)) { line in
            let isTool = line.has("\"tool_use\"") && line.has("\"assistant\"")
            guard isTool || line.has("\"permissionMode\""), let d = line.json(),
                  let ts = d.str("timestamp"), ts >= cutoff else { return }
            if d.str("type") == "user", let mode = d.str("permissionMode"), let id = d.str("sessionId"), ts >= a.lastMode[id]?.at ?? "" {
                a.lastMode[id] = (ts, mode)
            }
            guard d.str("type") == "assistant", let blocks = d.dict("message")?["content"] as? [[String: Any]] else { return }
            for b in blocks where b.str("type") == "tool_use" {
                // Resumed sessions copy earlier lines into a new file.
                if let id = b.str("id"), !seen.insert(id).inserted { continue }
                let name = b.str("name") ?? ""
                if name == "Bash" { a.commands += 1 }
                guard ["Read", "Edit", "Write", "NotebookEdit"].contains(name),
                      let p = b.dict("input")?.str("file_path") ?? b.dict("input")?.str("notebook_path") else { continue }
                a.touch(p, write: name != "Read", cwd: d.str("cwd"), home)
            }
        }
        return a
    }

    mutating func touch(_ p: String, write: Bool, cwd: String?, _ home: Home) {
        let bucket: String
        if let cwd, cwd != home.path, cwd != "/", p.hasPrefix(cwd + "/") { bucket = cwd } else {
            let inHome = p.hasPrefix(home.path + "/")
            let parts = (inHome ? String(p.dropFirst(home.path.count)) : p).split(separator: "/").dropLast()
            let hidden = parts.first?.hasPrefix(".") ?? false
            bucket = (inHome ? home.path : "") + "/" + parts.prefix(hidden ? 1 : 2).joined(separator: "/")
        }
        folders[bucket, default: (0, 0)].reads += write ? 0 : 1
        folders[bucket, default: (0, 0)].writes += write ? 1 : 0
        if Self.isSensitive(p) { sensitive[p, default: 0] += 1 }
    }

    public static func isSensitive(_ p: String) -> Bool {
        let name = (p as NSString).lastPathComponent.lowercased()
        if [".example", ".sample", ".template"].contains(where: name.hasSuffix) { return false }
        if ["/.ssh/", "/.aws/", "/.gnupg/", "/.config/gcloud/", "/.config/gh/", "/.kube/"].contains(where: p.contains) { return true }
        return name == ".env" || name.hasPrefix(".env.") || name.hasSuffix(".pem") || name.hasSuffix(".p12")
            || [".netrc", ".npmrc", "credentials.json", "auth.json", "id_rsa", "id_ed25519", ".zshrc", ".zshenv"].contains(name)
    }

    // MARK: Codex

    public static func codex(_ home: Home, days: Int, now: Date = .now) -> Activity {
        var a = Activity(), seen = Set<String>()
        let cutoff = stamp(now, days)
        eachLine(in: home(".codex/sessions"), newerThan: now.addingTimeInterval(-Double(days) * 86400)) { line in
            guard line.has("\"turn_context\"", within: 300), let d = line.json(), d.str("type") == "turn_context",
                  let ts = d.str("timestamp"), ts >= cutoff, let p = d.dict("payload") else { return }
            if let id = p.str("turn_id"), !seen.insert(id).inserted { return }
            if let cwd = p.str("cwd") { a.folders[cwd, default: (0, 0)].reads += 1 }
        }
        return a
    }

    /// The access level of the latest turn in one Codex session log.
    static func codexLevel(_ log: String) -> (sandbox: String, approval: String?)? {
        var last: (String, String?)?
        eachLine(of: URL(fileURLWithPath: log)) { line in
            guard line.has("\"turn_context\"", within: 300), let d = line.json(), d.str("type") == "turn_context", let p = d.dict("payload"),
                  let s = p.dict("sandbox_policy")?.str("type") ?? p.str("sandbox_policy") else { return }
            last = (s, p.str("approval_policy"))
        }
        return last
    }

    // MARK: Files

    private static func stamp(_ now: Date, _ days: Int) -> String {
        now.addingTimeInterval(-Double(days) * 86400).ISO8601Format()
    }

    struct Line {
        let base: UnsafeRawPointer, count: Int
        func has(_ needle: StaticString, within: Int = .max) -> Bool {
            memmem(base, min(count, within), needle.utf8Start, needle.utf8CodeUnitCount) != nil
        }
        func json() -> [String: Any]? {
            (try? JSONSerialization.jsonObject(with: Data(bytesNoCopy: .init(mutating: base), count: count, deallocator: .none))) as? [String: Any]
        }
    }

    static func eachLine(in dir: String, newerThan: Date, _ body: (Line) -> Void) {
        guard let en = FileManager.default.enumerator(at: URL(fileURLWithPath: dir), includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        for case let url as URL in en where url.pathExtension == "jsonl" {
            guard let m = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, m > newerThan else { continue }
            eachLine(of: url, body)
        }
    }

    static func eachLine(of file: URL, _ body: (Line) -> Void) {
        guard let data = try? Data(contentsOf: file, options: .alwaysMapped) else { return }
        data.withUnsafeBytes { raw in
            guard var p = raw.baseAddress else { return }
            let end = p + raw.count
            while p < end {
                let stop = memchr(p, 10, end - p).map { UnsafeRawPointer($0) } ?? end
                if stop > p { autoreleasepool { body(Line(base: p, count: stop - p)) } }
                p = stop + 1
            }
        }
    }
}

struct Stored { var files = 0, bytes = 0
    var size: String { ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) }
    init(_ dir: String) {
        guard let en = FileManager.default.enumerator(at: URL(fileURLWithPath: dir), includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) else { return }
        for case let u as URL in en {
            guard let v = try? u.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]), v.isRegularFile == true else { continue }
            files += 1; bytes += v.fileSize ?? 0
        }
    }
}
