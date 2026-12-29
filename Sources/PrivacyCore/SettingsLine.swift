import Foundation

/// Finds the line of a trusted folder in the file that stores it, so an editor can open there.
public enum SettingsLine {
    /// Line number, counted from 1. Without a folder, or if it is gone, this is where the list starts.
    public static func find(_ file: String, folder: String? = nil) -> Int? {
        guard let d = try? Data(contentsOf: URL(fileURLWithPath: file)) else { return nil }
        return file.hasSuffix(".toml") ? toml(String(decoding: d, as: UTF8.self), folder) : json([UInt8](d), folder)
    }

    /// Where a setting such as `sandbox` starts in Claude Code's settings. Takes the first of these the file has.
    public static func claudeSetting(_ paths: [[String]], in file: String) -> Int? {
        guard let d = try? Data(contentsOf: URL(fileURLWithPath: file)) else { return nil }
        return line([UInt8](d), paths.lazy.compactMap(JSONLocator([UInt8](d)).find).first)
    }
    private static func line(_ b: [UInt8], _ at: Range<Int>?) -> Int? { at.map { r in b[..<r.lowerBound].reduce(1) { $0 + ($1 == 10 ? 1 : 0) } } }

    static func json(_ b: [UInt8], _ folder: String?) -> Int? {
        let find = JSONLocator(b).find
        let at = folder.flatMap { find(["projects", $0, "hasTrustDialogAccepted"]) ?? find(["projects", $0]) } ?? find(["projects"])
        return line(b, at)
    }

    static func toml(_ text: String, _ folder: String?) -> Int? {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        let exact = folder.flatMap { f in lines.firstIndex { l in ["[projects.\"\(f)\"]", "[projects.'\(f)']"].contains { l.hasPrefix($0) } } }
        return (exact ?? lines.firstIndex { $0.hasPrefix("[projects.") }).map { $0 + 1 }
    }
}
