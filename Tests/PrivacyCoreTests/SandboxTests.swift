import Foundation
import Testing
@testable import PrivacyCore

private func text(_ f: Fixture) throws -> String { try String(contentsOfFile: f.home(".claude/settings.json"), encoding: .utf8) }

@Test func sandboxSettingsAreAddedWithoutTouchingTheRest() throws {
    let f = Fixture(), before = "{\n  \"env\": {\"A\": \"b\\/c\"},   \"n\": 1.50\n}\n"
    f.write(".claude/settings.json", before)
    try SandboxSettings.save(.allowWrite, .list(["~/.cache/x"]), replacing: nil, home: f.home)
    #expect(try text(f) == "{\n  \"env\": {\"A\": \"b\\/c\"},   \"n\": 1.50,\n  \"sandbox\": {\n    \"filesystem\": {\n      \"allowWrite\": [\n        \"~/.cache/x\"\n      ]\n    }\n  }\n}\n")
    try SandboxSettings.save(.enabled, .flag(true), replacing: nil, home: f.home)
    try SandboxSettings.save(.enabled, .flag(false), replacing: .flag(true), home: f.home)
    #expect(try text(f).contains("\"enabled\": false"))
    try SandboxSettings.save(.enabled, nil, replacing: .flag(false), home: f.home)
    try SandboxSettings.save(.allowWrite, .list([]), replacing: .list(["~/.cache/x"]), home: f.home)
    #expect(try text(f) == before, "clearing every setting restores the file")
}

@Test func everySandboxSettingRoundTrips() throws {
    for start in [nil, "{}", "{\"sandbox\":{}}", "{\"sandbox\":{\"filesystem\":{\"ask\":[\"~/N\"]},\"network\":{},\"credentials\":{}},\"z\":1}"] {
        let f = Fixture()
        if let start { f.write(".claude/settings.json", start) }
        var want: [SandboxSettings.Key: SandboxSettings.Value] = [:]
        for k in SandboxSettings.Key.allCases {
            want[k] = k.standard.map { .flag(!$0) } ?? .list(["a", "b"])
            try SandboxSettings.save(k, want[k], replacing: nil, home: f.home)
        }
        #expect(try SandboxSettings.load(f.home).values == want)
        for k in SandboxSettings.Key.allCases { try SandboxSettings.save(k, nil, replacing: want[k], home: f.home) }
        #expect(try SandboxSettings.load(f.home).values.isEmpty)
        #expect(try SandboxSettings.load(f.home).others == (start?.contains("ask") == true ? ["filesystem.ask"] : []))
    }
}

@Test func sandboxValuesUseClaudeCodesOwnForm() throws {
    let f = Fixture()
    #expect(try SandboxSettings.load(f.home).isOn(.unsandboxed) && !SandboxSettings.load(f.home).isOn(.enabled))
    try SandboxSettings.save(.hideCredentials, .flag(false), replacing: nil, home: f.home)
    try SandboxSettings.save(.hiddenVariables, .list(["TOKEN"]), replacing: nil, home: f.home)
    let c = try #require(f.home.json(f.home(".claude/settings.json"))?.dict("sandbox")?.dict("credentials"))
    #expect(c.str("preset") == "none" && c["envVars"] as? [[String: String]] == [["name": "TOKEN", "mode": "deny"]])
}

@Test func sandboxRefusesWhatItCantReadOrWhatChanged() throws {
    let f = Fixture()
    for s in ["{ // note\n}", "{\"sandbox\": true}", "{\"sandbox\": {\"network\": []}}"] {
        f.write(".claude/settings.json", s)
        #expect(throws: ClaudeSettings.Problem.unreadable) { try SandboxSettings.save(.enabled, .flag(true), replacing: nil, home: f.home) }
        #expect(try text(f) == s)
    }
    // One odd value doesn't stop the others from being edited.
    let odd = #"{"sandbox":{"enabled":1,"credentials":{"envVars":[{"name":"T","mode":"mask","injectHosts":["a.com"]}]}}}"#
    f.write(".claude/settings.json", odd)
    #expect(try SandboxSettings.load(f.home).unreadable == [.enabled, .hiddenVariables])
    for (k, v) in [(SandboxSettings.Key.enabled, SandboxSettings.Value.flag(true)), (.hiddenVariables, .list(["X"]))] {
        #expect(throws: ClaudeSettings.Problem.changed) { try SandboxSettings.save(k, v, replacing: nil, home: f.home) }
    }
    #expect(try text(f) == odd)
    try SandboxSettings.save(.autoAllow, .flag(true), replacing: nil, home: f.home)
    f.write(".claude/settings.json", #"{"sandbox":{"enabled":true}}"#)
    #expect(throws: ClaudeSettings.Problem.changed) { try SandboxSettings.save(.enabled, .flag(false), replacing: nil, home: f.home) }
}

@Test func sandboxEntriesThatWouldDoNothingAreCaught() {
    let ok: [(SandboxSettings.Key, String)] = [(.allowWrite, "~/x"), (.denyRead, "/etc"), (.allowedDomains, "github.com"), (.allowedDomains, "*.a.com"), (.allowedDomains, "a.com:443"), (.allowedDomains, "[::1]:443"), (.hiddenVariables, "GITHUB_TOKEN"), (.excluded, "docker *")]
    for (k, s) in ok { #expect(k.problem(with: s) == nil, "\(s)") }
    let bad: [(SandboxSettings.Key, String)] = [(.allowWrite, "build"), (.allowWrite, "$HOME/x"), (.allowedDomains, "https://github.com"), (.allowedDomains, "a.com/b"), (.allowedDomains, "example.*"), (.allowedDomains, "*"), (.hiddenVariables, "A=b"), (.hiddenVariables, "$A")]
    for (k, s) in bad { #expect(k.problem(with: s) != nil, "\(s)") }
}

@Test func projectsThatOverrideTheSandboxAreListed() {
    let f = Fixture()
    f.write("p/.claude/settings.json", #"{"sandbox":{"enabled":false}}"#)
    f.write("p/.claude/settings.local.json", #"{"sandbox":{"enabled":true}}"#)
    f.write("q/.claude/settings.json", #"{"sandbox":{"enabled":false}}"#)
    f.write(".claude/settings.json", #"{"sandbox":{"enabled":true}}"#)
    #expect(SandboxSettings.overrides(in: ["~/p", "~/q", "~/r", "~"], home: f.home) == [.init(file: "~/p/.claude/settings.local.json", on: true), .init(file: "~/q/.claude/settings.json", on: false)])
}

@Test func sandboxWithoutFileLimitsIsNotReportedAsFine() throws {
    let f = Fixture()
    f.write(".local/bin/claude", "")
    f.write(".claude/settings.json", #"{"sandbox":{"enabled":true,"filesystem":{"disabled":true}}}"#)
    let t = try #require(f.scan().tools.first { $0.id == "claude-code" })
    #expect(t.status(.sandbox)?.level == .notice && t.status(.sandbox)?.short == "On, without file limits")
}
