import Foundation

/// Reads and saves one list of strings in ~/.claude/settings.json, such as `permissions.deny`, and leaves the rest of the file as it was.
/// A path is always two keys: a block and a list inside it.
enum SettingsList {
    static func read(_ d: Data, _ path: [String]) throws -> [String]? {
        guard let root = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { throw ClaudeSettings.Problem.unreadable }
        guard let raw = root[path[0]] else { return nil }
        guard let block = raw as? [String: Any] else { throw ClaudeSettings.Problem.unreadable }
        guard let v = block[path[1]] else { return nil }
        guard let s = v as? [String] else { throw ClaudeSettings.Problem.unreadable }
        return s
    }

    /// Saves the list, unless it no longer holds `before`. Nil removes it.
    static func save(_ path: [String], _ entries: [String]?, replacing before: [String]?, home: Home) throws {
        try ClaudeSettings.write(home) { old in
            guard try old.flatMap({ try read($0, path) }) == before else { throw ClaudeSettings.Problem.changed }
            return try ClaudeSettings.edit(old ?? Data("{}\n".utf8), path, entries)
        }
    }
}
