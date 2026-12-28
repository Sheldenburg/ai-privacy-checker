import Foundation
import Testing
@testable import PrivacyCore

private func tool(_ id: String, _ folders: [String] = []) -> Tool {
    var t = Tool(id: id, name: id, vendor: "", symbol: "", presence: .installed, running: false)
    t.folders = folders.map { FolderAccess(path: $0, read: .auto, write: .auto, basis: "", exists: true) }
    return t
}

@Test func instructionsListTheMainFileThenProjectsThatHaveOne() {
    let f = Fixture()
    f.write("w/a/CLAUDE.md", "a"); f.write("w/b/x", ""); f.write("Documents/c/CLAUDE.md", "c")
    let t = tool("claude-code", [Scanner.everything, "~/w/a", "~/w/a", "~/w/b", "~/Documents/c"])
    let files = Instructions.files(for: t, home: f.home)
    #expect(files.map(\.path) == [f.home(".claude/CLAUDE.md"), f.home("w/a/CLAUDE.md")])
    #expect(files.map(\.exists) == [false, true])
    #expect(files.map(\.project) == [nil, "~/w/a"])
    #expect(Instructions.skipped(for: t, home: f.home) == 1)
    #expect(Instructions.fileName(for: "openai") == "AGENTS.md")
    #expect(Instructions.fileName(for: "cursor") == nil)
}

@Test func instructionsFollowOverridesAndRenames() {
    let f = Fixture()
    f.write(".codex/AGENTS.md", "x"); f.write(".codex/AGENTS.override.md", " \n")
    #expect(Instructions.files(for: tool("openai"), home: f.home).first?.note == nil, "an empty override is ignored")
    f.write(".codex/AGENTS.override.md", "y")
    #expect(Instructions.files(for: tool("openai"), home: f.home).first?.note != nil)
    f.write(".gemini/settings.json", #"{"context":{"fileName":["AGENTS.md","GEMINI.md"]}}"#)
    #expect(Instructions.files(for: tool("gemini-cli"), home: f.home).map(\.path) == [f.home(".gemini/AGENTS.md")])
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
