import Foundation

/// The command for Claude Code's own check of an instruction file. The app never runs it by itself, because it sends the file to Anthropic.
public enum Audit {
    /// Anthropic's advice for one CLAUDE.md file.
    public static let suggestedLines = 200

    public static func lines(_ text: String) -> Int {
        var n = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).count
        if text.last?.isNewline != false { n -= 1 }
        return n
    }

    /// Starts Claude Code in `folder` and audits `file`. Both are full paths. Approvals are on, so it asks before changing anything.
    /// Nil if a name holds a line break or another control character, which could change what the command does.
    public static func command(for file: String, in folder: String) -> String? {
        guard !(file + folder).unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
        let name = file.hasPrefix(folder + "/") ? String(file.dropFirst(folder.count + 1)) : file
        return "cd \(quote(folder)) && claude --permission-mode default \(quote("/doctor prompt-audit " + name))"
    }

    /// A script that Terminal can open. It deletes itself, then runs the command in the user's own shell so `claude` is found.
    public static func script(_ command: String) -> String {
        "#!/bin/sh\nrm -f \"$0\"\nexec \"${SHELL:-/bin/zsh}\" -ilc \(quote(command))\n"
    }

    static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}
