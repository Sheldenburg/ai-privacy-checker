import Foundation
import Testing
@testable import PrivacyCore

private func report(_ findings: [Finding], folders: [String] = [], mac: Bool = true, day: Double = 0, id: String = "x") -> Report {
    var t = Tool(id: id, name: "X", vendor: "V", symbol: "", presence: .installed, running: false)
    t.findings = findings
    t.folders = folders.map { .init(path: $0, read: .auto, write: .ask, basis: "", exists: true) }
    return Report(scannedAt: Date(timeIntervalSince1970: day * 86400), logDays: 7, canReadMacPermissions: mac, tools: [t])
}
private func connectors(_ n: [String]) -> Finding {
    Finding(.connections, .notice, short: "", "\(n.count) connectors", evidence: .setting).tracked("connectors", n, "MCP connector")
}
private func reach(_ l: Level) -> Finding { Finding(.files, l, short: "", "reach \(l)", evidence: .observed).tracked("file-reach") }
private let screen = Finding(.system, .high, short: "", "X: Record the screen", evidence: .macOS).tracked("mac:Record the screen")

@Test func firstScanAndUnchangedScansAreSilent() {
    var w = AccessWatch()
    #expect(w.update(with: report([connectors(["a"]), reach(.high)], folders: ["~/p"])).isEmpty)
    #expect(w.update(with: report([connectors(["a"]), reach(.high)], folders: ["~/p"])).isEmpty)
}

@Test func namesOnlyWhatWasAdded() {
    var w = AccessWatch()
    _ = w.update(with: report([connectors(["a"])]))
    let c = w.update(with: report([connectors(["a", "b"])]))
    #expect(c.map(\.text) == ["New MCP connector: b"] && c[0].urgent)
    #expect(w.history == c)
}

@Test func risingAccessAlertsOnceAndFallingAccessDoesNot() {
    var w = AccessWatch()
    _ = w.update(with: report([reach(.notice)]))
    #expect(w.update(with: report([reach(.high)], day: 1)).map(\.level) == [.high])
    #expect(w.update(with: report([reach(.notice)], day: 2)).isEmpty)
    // Bypass mode seen again a few days later is not news. After a quiet month it is.
    #expect(w.update(with: report([reach(.high)], day: 9)).isEmpty)
    #expect(w.update(with: report([reach(.notice)], day: 50)).isEmpty)
    #expect(w.update(with: report([reach(.high)], day: 51)).count == 1)
}

@Test func aSettingsFileCaughtMidSaveIsNotNewAccess() {
    var w = AccessWatch()
    _ = w.update(with: report([connectors(["a"])]))
    #expect(w.update(with: report([])).isEmpty)
    #expect(w.update(with: report([connectors(["a"])])).isEmpty)
    _ = w.update(with: report([])); _ = w.update(with: report([]))
    #expect(w.update(with: report([connectors(["a"])])).count == 1, "removed for good, then added back")
}

@Test func givingFullDiskAccessDoesNotFloodButLaterGrantsAlert() {
    var w = AccessWatch()
    _ = w.update(with: report([], mac: false))
    #expect(w.update(with: report([screen])).isEmpty)
    #expect(w.update(with: report([], mac: false)).isEmpty)
    #expect(w.update(with: report([screen])).isEmpty)
    var v = AccessWatch()
    _ = v.update(with: report([]))
    #expect(v.update(with: report([screen])).map(\.text) == ["Now allowed in macOS: Record the screen"])
}

@Test func newToolIsOneAlertAndFoldersStayQuiet() {
    var w = AccessWatch()
    _ = w.update(with: report([], id: "y"))
    #expect(w.update(with: report([connectors(["a"]), reach(.high)], folders: ["~/p"])).map(\.text) == ["Installed on this Mac"])
    let c = w.update(with: report([connectors(["a"]), reach(.high)], folders: ["~/p", "~/p/worktree", "~/q"]))
    #expect(c.map(\.text) == ["New trusted folder: ~/q"] && !c[0].urgent)
}

@Test func savesPrivatelyAndSurvivesReload() throws {
    let url = URL(fileURLWithPath: NSTemporaryDirectory() + "watch-\(UUID().uuidString)/known.json")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    var w = AccessWatch.load(url)
    _ = w.update(with: report([connectors(["a"])])); try w.save(url)
    let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
    #expect(mode == 0o600)
    var again = AccessWatch.load(url)
    #expect(again.update(with: report([connectors(["a", "b"])])).count == 1)
}

@Test func realSettingsChangeProducesAnAlert() {
    let f = Fixture()
    f.write(".local/bin/codex", "")
    f.write(".codex/config.toml", "[mcp_servers.one]\ncommand = \"x\"\n")
    var w = AccessWatch()
    _ = w.update(with: f.scan())
    f.write(".codex/config.toml", "[mcp_servers.one]\ncommand = \"x\"\n[mcp_servers.two]\ncommand = \"y\"\n[plugins.\"gmail@z\"]\nenabled = true\n")
    #expect(Set(w.update(with: f.scan()).map(\.text)) == ["New MCP connector: two", "1 plugin switched on: gmail"])
}

@Test func riskyCommandRulesAlertAndOtherRulesAreNotStored() throws {
    let f = Fixture()
    f.write("Applications/Visual Studio Code.app/Contents/Info.plist", "")
    let file = "Library/Application Support/Code/User/settings.json"
    f.write(file, #"{"chat.tools.terminal.autoApprove": {"sed": true, "deploy --token abc123": true}}"#)
    var w = AccessWatch()
    _ = w.update(with: f.scan())
    #expect(!String(decoding: try JSONEncoder().encode(w), as: UTF8.self).contains("abc123"))
    f.write(file, #"{"chat.tools.terminal.autoApprove": {"sed": true, "rm": true}}"#)
    let c = w.update(with: f.scan())
    #expect(c.map(\.text) == ["New risky command that runs without asking: rm"] && c[0].urgent)
}

@Test func appleTerminalIsNeverReportedAsNewlyInstalled() {
    var w = AccessWatch()
    _ = w.update(with: report([], id: "y"))
    #expect(w.update(with: report([], id: "host-com.apple.Terminal")).isEmpty)
}
