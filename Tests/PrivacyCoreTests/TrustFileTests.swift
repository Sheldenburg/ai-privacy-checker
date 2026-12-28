import Foundation
import Testing
@testable import PrivacyCore

private let sample = #"""
{
  "numStartups": 12, "big": 1.50, "slash": "a\/b", "note": "\"hasTrustDialogAccepted\": true, {[",
  "projects": {
    "/w/a": { "allowedTools": [ { "x": "}" } ], "hasTrustDialogAccepted": true, "after": null },
    "/w/caf\u00e9 \"q\"": {"hasTrustDialogAccepted":true},
    "/w/none": {}
  },
  "oauth": { "token": "keep-me", "hasTrustDialogAccepted": true }
}
"""#

@Test func trustEditChangesOneWordAndUndoRestoresEveryByte() throws {
    let f = Fixture()
    f.write(".claude.json", sample)
    let file = f.home(".claude.json")
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file)
    let t = TrustFile(f.home)
    try t.set("/w/a", trusted: false)
    #expect(try String(contentsOfFile: file, encoding: .utf8) == sample.replacingOccurrences(of: "], \"hasTrustDialogAccepted\": true", with: "], \"hasTrustDialogAccepted\": false"))
    #expect(try FileManager.default.attributesOfItem(atPath: file)[.posixPermissions] as? Int == 0o600)
    try t.set("/w/a", trusted: true)
    #expect(try String(contentsOfFile: file, encoding: .utf8) == sample)
    try t.set("/w/café \"q\"", trusted: false)
    #expect(try String(contentsOfFile: file, encoding: .utf8).contains(#"{"hasTrustDialogAccepted":false}"#))
    #expect(try FileManager.default.contentsOfDirectory(atPath: f.home.path) == [".claude.json"], "no lock or temporary file left behind")
}

@Test func trustEditRefusesInsteadOfGuessing() throws {
    let f = Fixture(), file = f.home(".claude.json")
    f.write("other", "")
    #expect(throws: TrustFile.Problem.unreadable) { try TrustFile(f.home).set("/w/a", trusted: false) }
    f.write(".claude.json", sample)
    for p in ["/w/none", "/w/missing"] { #expect(throws: TrustFile.Problem.notListed) { try TrustFile(f.home).set(p, trusted: false) } }
    try FileManager.default.createDirectory(atPath: file + ".lock", withIntermediateDirectories: false)
    #expect(throws: TrustFile.Problem.busy) { try TrustFile(f.home).set("/w/a", trusted: false) }
    #expect(try String(contentsOfFile: file, encoding: .utf8) == sample)
    try FileManager.default.removeItem(atPath: file + ".lock")
    f.write(".claude.json", String(sample.dropLast(4)))
    #expect(throws: TrustFile.Problem.unreadable) { try TrustFile(f.home).set("/w/a", trusted: false) }
}

@Test func removedFolderLeavesTheReport() throws {
    let f = Fixture()
    f.write(".local/bin/claude", ""); f.write("w/a/x", "")
    f.write(".claude.json", #"{"projects":{"\#(f.home("w/a"))":{"hasTrustDialogAccepted":true}}}"#)
    func trusted() throws -> [String] { try #require(f.scan().tools.first { $0.id == "claude-code" }).folders.filter { $0.basis == Scanner.trusted }.map(\.path) }
    #expect(try trusted() == ["~/w/a"])
    try TrustFile(f.home).set(f.home.expand("~/w/a"), trusted: false)
    #expect(try trusted().isEmpty)
}

@Test func settingsLinePointsAtTheFolder() {
    let j = [UInt8](sample.utf8)
    #expect(SettingsLine.json(j, nil) == 3)
    #expect(SettingsLine.json(j, "/w/a") == 4 && SettingsLine.json(j, "/w/café \"q\"") == 5 && SettingsLine.json(j, "/w/none") == 6)
    #expect(SettingsLine.json(j, "/w/missing") == 3, "falls back to the start of the list")
    let t = "model = \"x\"\n\n[projects.\"/w/ab\"]\ntrust_level = \"trusted\"\n[projects.\"/w/a\"]\ntrust_level = \"trusted\"\n"
    #expect(SettingsLine.toml(t, nil) == 3 && SettingsLine.toml(t, "/w/a") == 5)
    #expect(SettingsLine.toml("model = 1", nil) == nil)
}

@Test func severalFoldersChangeTogetherOrNotAtAll() throws {
    let f = Fixture(), t = TrustFile(f.home), file = f.home(".claude.json")
    f.write(".claude.json", sample)
    let both = ["/w/a", "/w/café \"q\""]
    #expect(throws: TrustFile.Problem.notListed) { try t.set(both + ["/w/missing"], trusted: false) }
    #expect(try String(contentsOfFile: file, encoding: .utf8) == sample)
    try t.set(both, trusted: false)
    #expect(try String(contentsOfFile: file, encoding: .utf8).components(separatedBy: "\"hasTrustDialogAccepted\": false").count == 2)
    #expect(try String(contentsOfFile: file, encoding: .utf8).contains(#""keep-me", "hasTrustDialogAccepted": true"#))
    try t.set(both, trusted: true)
    #expect(try String(contentsOfFile: file, encoding: .utf8) == sample)
}
