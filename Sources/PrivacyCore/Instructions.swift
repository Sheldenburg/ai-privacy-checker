import Foundation

/// A file of standing instructions an agent reads at the start of a session, such as CLAUDE.md.
public struct InstructionFile: Identifiable, Hashable, Sendable {
    public var id: String { path }
    /// Full path.
    public var path: String
    public var exists: Bool
    public var note: String?
}

/// Finds, reads and saves those files. Their text is never part of a report.
public enum Instructions {
    public enum Problem: Error, LocalizedError {
        case unreadable, changed
        public var errorDescription: String? {
            switch self {
            case .unreadable: "Couldn't read this file as text, so it can't be edited here."
            case .changed: "This file changed on disk after you opened it. Nothing was saved."
            }
        }
    }

    /// Where each tool keeps them: a folder in the home folder, the names it uses there, and the names it uses in a project.
    private static let places: [String: (dir: String, user: [String], project: [String])] = [
        "claude-code": (".claude", ["CLAUDE.md"], ["CLAUDE.md", ".claude/CLAUDE.md", "CLAUDE.local.md"]),
        "openai": (".codex", ["AGENTS.md", "AGENTS.override.md"], ["AGENTS.md", "AGENTS.override.md"]),
        "gemini-cli": (".gemini", ["GEMINI.md"], ["GEMINI.md"]),
        "copilot-cli": (".copilot", ["copilot-instructions.md"], [".github/copilot-instructions.md", "AGENTS.md", "CLAUDE.md", ".claude/CLAUDE.md", "GEMINI.md"]),
    ]

    /// The name to show for a tool's main file. Nil when the tool has no such file on this Mac.
    public static func fileName(for tool: String) -> String? { places[tool]?.user[0] }

    /// Files that apply to every project. The main one is listed even if it doesn't exist yet.
    public static func global(for tool: String, home: Home) -> [InstructionFile] {
        guard let p = place(tool, home) else { return [] }
        return collect(home(p.dir), p.user, tool, home)
    }

    /// Files that apply to one project folder. The main one is listed if there is no other.
    public static func project(_ folder: String, for tool: String, home: Home) -> [InstructionFile] {
        guard let p = place(tool, home) else { return [] }
        // The home folder can be a project too. Its .claude/CLAUDE.md is the global file.
        let shared = p.user.map { home(p.dir + "/" + $0) }, dir = home.expand(folder)
        let all = collect(dir, p.project.filter { !shared.contains(dir + "/" + $0) }, tool, home)
        let found = all.filter(\.exists)
        return found.isEmpty ? Array(all.prefix(1)) : found
    }

    /// The file name to show next to a project folder, or nil when it has none. Folders macOS guards aren't looked into
    /// until someone asks, so they always get the usual name.
    public static func projectFileName(_ folder: String, for tool: String, home: Home) -> String? {
        if home.isGuarded(home.expand(folder)) { return place(tool, home).map { ($0.project[0] as NSString).lastPathComponent } }
        return project(folder, for: tool, home: home).first { $0.exists }.map { ($0.path as NSString).lastPathComponent }
    }

    private static func place(_ tool: String, _ home: Home) -> (dir: String, user: [String], project: [String])? {
        guard var p = places[tool] else { return nil }
        if tool == "gemini-cli", let set = home.json(home(".gemini/settings.json"))?.dict("context")?["fileName"] {
            let names = (set as? [String] ?? [set as? String].compactMap { $0 }).filter { !$0.isEmpty }
            if !names.isEmpty { p.user = names; p.project = names }
        }
        return p
    }

    private static func collect(_ dir: String, _ names: [String], _ tool: String, _ home: Home) -> [InstructionFile] {
        names.enumerated().compactMap { i, name in
            let path = dir + "/" + name, exists = home.exists(path)
            guard exists || i == 0 else { return nil }
            var file = file(path, home: home)
            if tool == "openai", name == "AGENTS.md", let text = try? read(dir + "/AGENTS.override.md"), !text.allSatisfy(\.isWhitespace) {
                file.note = "Codex skips this file because AGENTS.override.md is next to it."
            }
            return file
        }
    }

    public static func file(_ path: String, home: Home) -> InstructionFile {
        let link = (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) != nil
        return .init(path: path, exists: home.exists(path),
                     note: link ? "This is a link. Saving changes \(home.short(URL(fileURLWithPath: path).resolvingSymlinksInPath().path))." : nil)
    }

    /// Files that `text`, the contents of `path`, pulls in with lines such as @AGENTS.md. Only Claude Code and Gemini CLI do this.
    /// As in those tools, an @ inside code doesn't count. Names that match no file, such as @someone, are left out.
    public static func included(in text: String, at path: String, for tool: String, home: Home) -> [String] {
        guard ["claude-code", "gemini-cli"].contains(tool) else { return [] }
        var fence: String?, seen: Set<String> = [path], out: [String] = []
        let dir = URL(fileURLWithPath: path).deletingLastPathComponent()
        for line in text.split(whereSeparator: \.isNewline) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if let f = fence { if t.hasPrefix(f) { fence = nil }; continue }
            if let f = ["```", "~~~"].first(where: t.hasPrefix) { fence = f; continue }
            let prose = t.replacingOccurrences(of: "`[^`]*`", with: "`", options: .regularExpression)
            for word in prose.split(whereSeparator: \.isWhitespace) where word.hasPrefix("@") && word.count > 1 {
                let name = String(word.dropFirst())
                for n in [name, name.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?)"))] where !n.isEmpty {
                    let full = URL(fileURLWithPath: home.expand(n), relativeTo: dir).standardizedFileURL.path
                    var folder: ObjCBool = false
                    guard FileManager.default.fileExists(atPath: full, isDirectory: &folder), !folder.boolValue else { continue }
                    if seen.insert(full).inserted { out.append(full) }
                    break
                }
            }
        }
        return out
    }

    /// Nil when there is no file yet.
    public static func read(_ path: String) throws -> String? {
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        guard let d = FileManager.default.contents(atPath: path), let s = String(data: d, encoding: .utf8) else { throw Problem.unreadable }
        return s
    }

    /// Saves `text`, unless the file no longer holds `before`, the text that was opened. Links are followed and permissions kept.
    public static func save(_ text: String, to path: String, replacing before: String?) throws {
        let fm = FileManager.default, url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        guard try read(url.path).map({ Data($0.utf8) }) == before.map({ Data($0.utf8) }) else { throw Problem.changed }
        let dir = url.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let mode = (try? fm.attributesOfItem(atPath: url.path)[.posixPermissions]) ?? 0o644
        // Checked here because replacing a file needs only a writable folder.
        guard before == nil || fm.isWritableFile(atPath: url.path) else { throw CocoaError(.fileWriteNoPermission) }
        let temp = dir.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        defer { try? fm.removeItem(at: temp) }
        guard fm.createFile(atPath: temp.path, contents: Data(text.utf8), attributes: [.posixPermissions: mode]),
              rename(temp.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }
}
