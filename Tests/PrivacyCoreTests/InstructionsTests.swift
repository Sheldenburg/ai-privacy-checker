import Foundation
import Testing
@testable import PrivacyCore

@Test func instructionsKeepGlobalAndProjectFilesApart() {
    let f = Fixture()
    f.write("w/a/CLAUDE.md", "a"); f.write("w/a/CLAUDE.local.md", "l"); f.write("w/b/x", ""); f.write("w/c/.claude/CLAUDE.md", "c")
    let global = Instructions.global(for: "claude-code", home: f.home)
    #expect(global.map(\.path) == [f.home(".claude/CLAUDE.md")])
    #expect(global.map(\.exists) == [false])
    func names(_ p: String) -> [String] { Instructions.project(p, for: "claude-code", home: f.home).map { f.home.short($0.path) } }
    #expect(names("~/w/a") == ["~/w/a/CLAUDE.md", "~/w/a/CLAUDE.local.md"])
    #expect(names("~/w/c") == ["~/w/c/.claude/CLAUDE.md"])
    #expect(names("~/w/b") == ["~/w/b/CLAUDE.md"], "somewhere to create one")
    #expect(Instructions.fileName(for: "openai") == "AGENTS.md")
    #expect(Instructions.fileName(for: "cursor") == nil)
}

@Test func projectButtonShowsOnlyWhereThereIsAFile() {
    let f = Fixture()
    f.write("w/a/CLAUDE.md", "a"); f.write("w/b/AGENTS.md", ""); f.write(".claude/CLAUDE.md", "global")
    func name(_ p: String, _ tool: String = "claude-code") -> String? { Instructions.projectFileName(p, for: tool, home: f.home) }
    #expect(name("~/w/a") == "CLAUDE.md")
    #expect(name("~/w/b") == nil)
    #expect(name("~/w/b", "copilot-cli") == "AGENTS.md")
    #expect(name("~/w/a", "cursor") == nil)
    #expect(name("~") == nil, "the global file isn't a project file of the home folder")
    #expect(name("~/Documents/x") == "CLAUDE.md", "guarded folders aren't looked into")
}

@Test func instructionsFollowOverridesAndRenames() {
    let f = Fixture()
    f.write(".codex/AGENTS.md", "x"); f.write(".codex/AGENTS.override.md", " \n")
    #expect(Instructions.global(for: "openai", home: f.home).first?.note == nil, "an empty override is ignored")
    f.write(".codex/AGENTS.override.md", "y")
    #expect(Instructions.global(for: "openai", home: f.home).first?.note != nil)
    f.write(".gemini/settings.json", #"{"context":{"fileName":["AGENTS.md","GEMINI.md"]}}"#)
    #expect(Instructions.global(for: "gemini-cli", home: f.home).map(\.path) == [f.home(".gemini/AGENTS.md")])
}

@Test func instructionsSaveCreatesKeepsModeAndFollowsLinks() throws {
    let f = Fixture(), fm = FileManager.default, file = f.home(".claude/CLAUDE.md")
    #expect(try Instructions.read(file) == nil)
    try Instructions.save("one\r\n", to: file, replacing: nil)
    #expect(try Instructions.read(file) == "one\r\n")
    try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file)
    let link = f.home("LINK.md")
    try fm.createSymbolicLink(atPath: link, withDestinationPath: file)
    try Instructions.save("two", to: link, replacing: "one\r\n")
    #expect(try Instructions.read(file) == "two")
    #expect(try fm.destinationOfSymbolicLink(atPath: link) == file)
    #expect(try fm.attributesOfItem(atPath: file)[.posixPermissions] as? Int == 0o600)
    #expect(try fm.contentsOfDirectory(atPath: f.home(".claude")) == ["CLAUDE.md"], "no temporary file left behind")
}

@Test func instructionsSaveNeverOverwritesWhatWasNotOpened() throws {
    let f = Fixture(), file = f.home("CLAUDE.md")
    f.write("CLAUDE.md", "theirs")
    #expect(throws: Instructions.Problem.changed) { try Instructions.save("mine", to: file, replacing: "old") }
    #expect(throws: Instructions.Problem.changed) { try Instructions.save("mine", to: file, replacing: nil) }
    #expect(try Instructions.read(file) == "theirs")
    try Data([0xff, 0xfe, 0x00]).write(to: URL(fileURLWithPath: file))
    #expect(throws: Instructions.Problem.unreadable) { try Instructions.read(file) }
    #expect(throws: Instructions.Problem.unreadable) { try Instructions.save("mine", to: file, replacing: "theirs") }
    try FileManager.default.removeItem(atPath: file)
    #expect(throws: Instructions.Problem.changed) { try Instructions.save("mine", to: file, replacing: "theirs") }
}

@Test func instructionsFindIncludedFiles() {
    let f = Fixture()
    for p in ["w/AGENTS.md", "w/docs/a.md", "w/code.md", "w/span.md", "shared.md", "w/dir/x"] { f.write(p, "") }
    let text = """
    @AGENTS.md\r
    See @docs/a.md, and @~/shared.md. Again @./AGENTS.md
    Ask @someone or me@AGENTS.md about @dir and `@span.md`
    ```
    @code.md
    ```
    @CLAUDE.md
    """
    f.write("w/CLAUDE.md", text)
    func found(_ tool: String) -> [String] { Instructions.included(in: text, at: f.home("w/CLAUDE.md"), for: tool, home: f.home).map(f.home.short) }
    #expect(found("claude-code") == ["~/w/AGENTS.md", "~/w/docs/a.md", "~/shared.md"])
    #expect(found("openai").isEmpty, "Codex doesn't include files")
}
