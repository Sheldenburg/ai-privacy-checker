import Foundation
import Testing
@testable import PrivacyCore

@Test func auditCommandKeepsOddNamesInsideQuotes() throws {
    #expect(Audit.command(for: "/w/a b/.claude/CLAUDE.md", in: "/w/a b") == "cd '/w/a b' && claude --permission-mode default '/doctor prompt-audit .claude/CLAUDE.md'")
    #expect(Audit.command(for: "/other/AGENTS.md", in: "/w/a") == "cd '/w/a' && claude --permission-mode default '/doctor prompt-audit /other/AGENTS.md'")
    #expect(Audit.command(for: "/w/a\nrm x/CLAUDE.md", in: "/w") == nil)
}

@Test func auditScriptRunsInTheRightFolderAndRemovesItself() throws {
    let f = Fixture(), folder = f.home("it's $(touch pwned) `x`; \"q\"")
    f.write("it's $(touch pwned) `x`; \"q\"/CLAUDE.md", "")
    f.write("bin/claude", "#!/bin/sh\npwd -P\nfor a in \"$@\"; do echo \"[$a]\"; done\n")
    let sh = f.home("run.command")
    let command = try #require(Audit.command(for: folder + "/CLAUDE.md", in: folder)).replacingOccurrences(of: "&& claude ", with: "&& \(Audit.quote(f.home("bin/claude"))) ")
    f.write("run.command", Audit.script(command))
    for p in [sh, f.home("bin/claude")] { try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: p) }
    let p = Process(), out = Pipe()
    p.executableURL = URL(fileURLWithPath: sh); p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
    p.environment = ["SHELL": "/bin/bash", "HOME": f.home.path, "PATH": "/usr/bin:/bin"]
    try p.run()
    let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self); p.waitUntilExit()
    #expect(text.contains("/it's $(touch pwned) `x`; \"q\"\n[--permission-mode]\n[default]\n[/doctor prompt-audit CLAUDE.md]\n"))
    #expect(!f.home.exists(sh) && !f.home.exists(folder + "/pwned") && !f.home.exists(f.home("pwned")))
}

@Test func countsLinesLikeAnEditor() {
    #expect(Audit.lines("") == 0 && Audit.lines("a") == 1 && Audit.lines("a\n") == 1 && Audit.lines("a\r\nb\r\n") == 2 && Audit.lines("a\n\nb") == 3)
}
