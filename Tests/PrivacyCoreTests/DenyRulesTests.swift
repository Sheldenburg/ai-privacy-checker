import Foundation
import Testing
@testable import PrivacyCore

@Test func denyRulesAreBuiltFromPlainInput() {
    let cases: [(DenyRules.Kind, String, String?)] = [
        (.command, " git reset --hard ", "Bash(git reset --hard *)"), (.command, "git push * --force", "Bash(git push * --force)"),
        (.command, "Bash(git reset --hard *)", "Bash(git reset --hard *)"), (.command, "a && b", nil), (.command, "a\nb", nil), (.command, " ", nil),
        (.file, "~/.ssh/", "Read(~/.ssh/**)"), (.file, "/etc/hosts", "Read(//etc/hosts)"), (.file, "//etc/hosts", "Read(//etc/hosts)"),
        (.file, ".env", "Read(.env)"), (.file, "Edit(/src/**)", "Edit(/src/**)"),
        (.website, "https://Example.com:443/a?b", "WebFetch(domain:example.com)"), (.website, "*.example.com", "WebFetch(domain:*.example.com)"),
        (.website, "https://", nil), (.website, "two words", nil),
        (.other, "WebSearch", "WebSearch"), (.other, "mcp__github__*", "mcp__github__*"), (.other, "rm -rf", nil), (.other, "Bash(ls) x", nil), (.other, "Bash()", nil),
    ]
    for (kind, typed, rule) in cases { #expect(DenyRules.rule(kind, typed) == rule, "\(kind) \(typed)") }
}

@Test func denyRulesAreSavedWithoutTouchingTheRest() throws {
    let f = Fixture(), p = f.home(".claude/settings.json")
    func text() throws -> String { try String(contentsOfFile: p, encoding: .utf8) }
    #expect(try DenyRules.load(f.home) == nil)
    try DenyRules.save(["Bash(x *)"], replacing: nil, home: f.home)
    #expect(try DenyRules.load(f.home) == ["Bash(x *)"])

    let before = "{\n  \"permissions\": {\n    \"allow\": [\"Bash(ls *)\"]\n  },\n  \"n\": 1.50\n}\n"
    f.write(".claude/settings.json", before)
    try DenyRules.save(["Bash(git reset --hard *)", "Read(//etc/**)"], replacing: nil, home: f.home)
    #expect(try text() == "{\n  \"permissions\": {\n    \"allow\": [\"Bash(ls *)\"],\n    \"deny\": [\n      \"Bash(git reset --hard *)\",\n      \"Read(//etc/**)\"\n    ]\n  },\n  \"n\": 1.50\n}\n")
    #expect(throws: AutoModeRules.Problem.changed) { try DenyRules.save(["y"], replacing: ["old"], home: f.home) }
    try DenyRules.save(nil, replacing: ["Bash(git reset --hard *)", "Read(//etc/**)"], home: f.home)
    #expect(try text() == before)

    f.write(".claude/settings.json", #"{"permissions":{"deny":"x"}}"#)
    #expect(throws: AutoModeRules.Problem.unreadable) { try DenyRules.save(["y"], replacing: nil, home: f.home) }
}

@Test func denyRulesAreListedInTheReport() throws {
    let f = Fixture()
    f.write(".local/bin/claude", ""); f.write(".claude/settings.json", #"{"permissions":{"deny":["Bash(git reset --hard *)"]}}"#)
    let t = try #require(f.scan().tools.first { $0.id == "claude-code" })
    #expect(t.findings.contains { $0.title.contains("1 deny rule") && $0.level == .ok })
}

@Test func denyRulesCoverCredentialPlaces() throws {
    let f = Fixture()
    f.write(".config/gh/hosts.yml", ""); f.write(".ssh/id_rsa", ""); f.write(".npmrc", "")
    let h = f.home.path
    for (place, rule) in [(".config/gh", "Read(~/.config)"), (".config/gh", "Read(~/.config/**)"), (".config/gh", "Read(~/.config/*)"), (".config/gh", "Read(~/.config/gh/)"),
                          (".ssh", "Read(/\(h)/.ssh/**)"), (".ssh", "Read(//**/.ssh/**)"), (".ssh", "Read(~/.s*)"), (".ssh", "Read(//**)"),
                          (".ssh", "Read"), (".npmrc", "Read(~/.npmrc)"), (".npmrc", "Read(~/*)")] {
        #expect(DenyRules.blocksReading(place, rule: rule, home: f.home), "\(place) \(rule)")
    }
    for (place, rule) in [(".config/gh", "Read(~/.conf)"), (".config/gh", "Read(~/.config/gcloud)"), (".ssh", "Read(~/.ssh/id_rsa)"), (".ssh", "Read(~/.ssh/*.pub)"),
                          (".ssh", "Bash(cat ~/.ssh/*)"), (".ssh", "Edit(~/.ssh/**)"), (".ssh", "Read(.ssh/**)"), (".ssh", "Read(/.ssh/**)"), (".npmrc", "Read(~/.npmrc/**)")] {
        #expect(!DenyRules.blocksReading(place, rule: rule, home: f.home), "\(place) \(rule)")
    }

    f.write(".local/bin/claude", "")
    f.write(".claude/settings.json", #"{"permissions":{"deny":["Read(~/.config)"]}}"#)
    let t = try #require(f.scan().tools.first { $0.id == "claude-code" })
    let found = try #require(t.findings.first { $0.key == "credentials" })
    #expect(found.items == ["~/.ssh", "~/.npmrc"] && found.evidence == .onDisk)
}
