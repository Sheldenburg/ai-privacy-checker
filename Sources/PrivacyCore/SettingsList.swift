import Foundation

/// Reads and saves one list of strings in ~/.claude/settings.json, such as `permissions.deny`, and leaves the rest of the file as it was.
/// A path is always two keys: a block and a list inside it.
enum SettingsList {
    static func read(_ d: Data, _ path: [String]) throws -> [String]? {
        guard let root = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { throw AutoModeRules.Problem.unreadable }
        guard let raw = root[path[0]] else { return nil }
        guard let block = raw as? [String: Any] else { throw AutoModeRules.Problem.unreadable }
        guard let v = block[path[1]] else { return nil }
        guard let s = v as? [String] else { throw AutoModeRules.Problem.unreadable }
        return s
    }

    /// Saves the list, unless it no longer holds `before`. Nil removes it.
    static func save(_ path: [String], _ entries: [String]?, replacing before: [String]?, home: Home) throws {
        let fm = FileManager.default, url = URL(fileURLWithPath: home.expand(AutoModeRules.file)).resolvingSymlinksInPath()
        for _ in 0..<5 {
            let old = try contents(home)
            guard try old.flatMap({ try read($0, path) }) == before else { throw AutoModeRules.Problem.changed }
            let new = try edit(old ?? Data("{}\n".utf8), path, entries)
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
        throw AutoModeRules.Problem.changed
    }

    /// Nil when there is no file, or an empty one.
    static func contents(_ home: Home) throws -> Data? {
        let p = home.expand(AutoModeRules.file)
        guard FileManager.default.fileExists(atPath: p) else { return nil }
        guard let d = FileManager.default.contents(atPath: p) else { throw AutoModeRules.Problem.unreadable }
        return d.allSatisfy { [32, 9, 10, 13].contains($0) } ? nil : d
    }

    static func edit(_ data: Data, _ path: [String], _ entries: [String]?) throws -> Data {
        guard let old = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw AutoModeRules.Problem.unreadable }
        var block = old[path[0]] as? [String: Any] ?? [:], want = old
        block[path[1]] = entries
        want[path[0]] = block.isEmpty ? nil : block
        if (want as NSDictionary).isEqual(to: old) { return data }

        let e = JSONEditor([UInt8](data))
        let out: [UInt8]?
        if let entries {
            if e.find(path) != nil { out = e.replace(path, with: e.array(entries, depth: 2)) }
            else if e.find([path[0]]) != nil { out = e.insert(path[1], e.array(entries, depth: 2), into: [path[0]]) }
            else { out = e.insert(path[0], "{\n\(e.indent(2))\(e.string(path[1])): \(e.array(entries, depth: 2))\n\(e.indent(1))}", into: []) }
        } else { out = e.remove(block.isEmpty ? [path[0]] : path) }
        // Check the result: this list differs and nothing else does.
        guard let out, let new = try? JSONSerialization.jsonObject(with: Data(out)) as? [String: Any], (new as NSDictionary).isEqual(to: want) else { throw AutoModeRules.Problem.unexpected }
        return Data(out)
    }
}
