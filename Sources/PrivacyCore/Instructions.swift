import Foundation

/// A file of standing instructions an agent reads at the start of a session, such as CLAUDE.md.
public struct InstructionFile: Identifiable, Hashable, Sendable {
    public var id: String { path }
    /// Full path.
    public var path: String
    /// The project it applies to, with ~ for the home folder. Nil when it applies to every project.
    public var project: String?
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

    /// The file for every project comes first, even if it doesn't exist yet. The rest are listed only if they exist.
    public static func files(for tool: Tool, home: Home) -> [InstructionFile] {
        guard var place = places[tool.id] else { return [] }
        if tool.id == "gemini-cli", let set = home.json(home(".gemini/settings.json"))?.dict("context")?["fileName"] {
            let names = (set as? [String] ?? [set as? String].compactMap { $0 }).filter { !$0.isEmpty }
            if !names.isEmpty { place.user = names; place.project = names }
        }
        var seen = Set<String>()
        func collect(_ dir: String, _ names: [String], project: String?) -> [InstructionFile] {
            names.enumerated().compactMap { i, name in
                let path = dir + "/" + name, exists = home.exists(path)
                guard exists || (project == nil && i == 0), seen.insert(path).inserted else { return nil }
                var note: String?
                let real = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
                if (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) != nil { note = "This is a link. Saving changes \(home.short(real))." }
                let over = dir + "/AGENTS.override.md"
                if tool.id == "openai", name == "AGENTS.md", let text = home.text(over), !text.allSatisfy(\.isWhitespace) {
                    note = "Codex skips this file because AGENTS.override.md is next to it."
                }
                return .init(path: path, project: project, exists: exists, note: note)
            }
        }
        var out = collect(home(place.dir), place.user, project: nil)
        for f in projects(tool, home) where !home.isGuarded(f) { out += collect(f, place.project, project: home.short(f)) }
        return out
    }

    /// Trusted folders left out because opening files there makes macOS ask for permission.
    public static func skipped(for tool: Tool, home: Home) -> Int { projects(tool, home).filter(home.isGuarded).count }

    private static func projects(_ tool: Tool, _ home: Home) -> [String] {
        var seen = Set<String>()
        return tool.folders.filter(\.exists).map { home.expand($0.path) }.filter { $0.hasPrefix("/") && seen.insert($0).inserted }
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
