import Foundation
import Testing
@testable import PrivacyCore

private let D = AutoModeRules.defaults
private func text(_ f: Fixture) throws -> String { try String(contentsOfFile: f.home(".claude/settings.json"), encoding: .utf8) }

@Test func autoModeRulesAreAddedWithoutTouchingTheRest() throws {
    let f = Fixture(), before = "{\n    \"env\": {\"A\": \"b\\/c\"},   \"n\": 1.50,\n    \"hooks\": {}\n}\n"
    f.write(".claude/settings.json", before)
    #expect(try AutoModeRules.load(f.home) == .init())
    try AutoModeRules.save(.hardDeny, [D, "Never \"x\" https://a/b é"], replacing: nil, home: f.home)
    #expect(try text(f) == "{\n    \"env\": {\"A\": \"b\\/c\"},   \"n\": 1.50,\n    \"hooks\": {},\n    \"autoMode\": {\n        \"hard_deny\": [\n            \"$defaults\",\n            \"Never \\\"x\\\" https://a/b é\"\n        ]\n    }\n}\n")
    try AutoModeRules.save(.allow, [D, "ok"], replacing: nil, home: f.home)
    let r = try AutoModeRules.load(f.home)
    #expect(r.own(.hardDeny) == ["Never \"x\" https://a/b é"] && r.own(.allow) == ["ok"] && r.count == 2 && !r.builtInsOff(.allow))
    try AutoModeRules.save(.hardDeny, nil, replacing: r.lists[.hardDeny], home: f.home)
    #expect(try AutoModeRules.load(f.home).lists == [.allow: [D, "ok"]])
    try AutoModeRules.save(.allow, nil, replacing: [D, "ok"], home: f.home)
    #expect(try text(f) == before, "removing every rule restores the file")
}

@Test func autoModeHandlesMissingEmptyAndCompactFiles() throws {
    let f = Fixture()
    try AutoModeRules.save(.environment, [D, "a"], replacing: nil, home: f.home)
    #expect(try AutoModeRules.load(f.home).own(.environment) == ["a"])
    for s in ["{}", "", "{\"autoMode\":{}}", "{\"autoMode\":{\"classifyAllShell\":true},\"z\":[1,{\"autoMode\":2}]}", "{\"autoMode\":{\"environment\":[],\"allow\":[\"$defaults\"]}}"] {
        f.write(".claude/settings.json", s)
        let was = try AutoModeRules.load(f.home).lists[.environment]
        try AutoModeRules.save(.environment, [D, "a"], replacing: was, home: f.home)
        #expect(try AutoModeRules.load(f.home).own(.environment) == ["a"], "\(s)")
        try AutoModeRules.save(.environment, nil, replacing: [D, "a"], home: f.home)
        #expect(try AutoModeRules.load(f.home).lists[.environment] == nil, "\(s)")
    }
    #expect(try FileManager.default.contentsOfDirectory(atPath: f.home(".claude")) == ["settings.json"])
}

@Test func autoModeRefusesWhatItCantReadOrWhatChanged() throws {
    let f = Fixture()
    for s in ["{ // note\n}", "[]", "{\"autoMode\": 3}", "{\"autoMode\": {\"allow\": [1]}}"] {
        f.write(".claude/settings.json", s)
        #expect(throws: AutoModeRules.Problem.unreadable) { try AutoModeRules.save(.allow, [D, "a"], replacing: nil, home: f.home) }
        #expect(try text(f) == s)
    }
    f.write(".claude/settings.json", "{\"autoMode\":{\"allow\":[\"new\"]}}")
    #expect(throws: AutoModeRules.Problem.changed) { try AutoModeRules.save(.allow, [D, "a"], replacing: nil, home: f.home) }
}

@Test func autoModeWithoutDefaultsIsFlagged() throws {
    let f = Fixture()
    f.write(".local/bin/claude", "")
    func finding() throws -> Finding? { try #require(f.scan().tools.first { $0.id == "claude-code" }).findings.first { $0.key == "auto-mode-defaults" } }
    f.write(".claude/settings.json", #"{"autoMode":{"hard_deny":["Never x"],"allow":["y"]}}"#)
    #expect(try finding()?.level == .high && finding()?.items == ["always blocked"])
    f.write(".claude/settings.json", #"{"autoMode":{"environment":["y"]}}"#)
    #expect(try finding()?.level == .notice)
    f.write(".claude/settings.json", #"{"autoMode":{"hard_deny":["$defaults","Never x"],"allow":["y"]}}"#)
    #expect(try finding() == nil)
}

@Test func autoModeInAProjectIsReportedAsIgnored() {
    let f = Fixture()
    f.write("p/.claude/settings.local.json", #"{"autoMode":{"allow":["x"]}}"#)
    f.write("q/.claude/settings.json", "{}")
    f.write(".claude/settings.json", #"{"autoMode":{}}"#)
    #expect(AutoModeRules.ignored(in: ["~/p", "~/q", "~"], home: f.home) == ["~/p/.claude/settings.local.json"])
}

@Test func builtInRulesNeverReachAnOldClaudeCode() throws {
    let f = Fixture()
    func install(_ dir: String, _ version: String) throws {
        // Any words other than --version leave a mark, as a prompt would.
        f.write("\(dir)/claude", "#!/bin/sh\nif [ \"$1\" = --version ]; then echo '\(version) (Claude Code)'; else echo \"$*\" > \"$0.asked\"; echo '{\"allow\":[\"from \(version)\"]}'; fi\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: f.home("\(dir)/claude"))
    }
    let scan = Scanner(home: f.home, processes: [], permissions: .init(readable: false, grants: []))
    #expect(Array(scan.clis("claude").filter { $0.hasPrefix(f.home.path) }).isEmpty)
    try install(".local/bin", "2.0.22"); try install(".bun/bin", "999.10.0"); try install(".npm-global/bin", "999.9.0")
    #expect(AutoModeRules.builtIn(f.home)?.lists == [.allow: ["from 999.10.0"]])
    #expect(!f.home.exists(f.home(".local/bin/claude.asked")) && !f.home.exists(f.home(".npm-global/bin/claude.asked")))
    #expect(AutoModeRules.version(Data("2.1.357 (Claude Code)\n".utf8)) == [2, 1, 357] && AutoModeRules.version(Data("API Error".utf8)) == nil)
    #expect([2, 1, 90].lexicographicallyPrecedes(AutoModeRules.oldestWithRules))
}
