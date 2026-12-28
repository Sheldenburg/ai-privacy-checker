import Foundation
import Testing
@testable import PrivacyCore

/// A throwaway home folder.
final class Fixture {
    let home: Home
    init() { home = Home(NSTemporaryDirectory() + "aiprivacy-" + UUID().uuidString) }
    deinit { try? FileManager.default.removeItem(atPath: home.path) }
    func write(_ rel: String, _ text: String) {
        let p = home(rel)
        try! FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try! text.write(toFile: p, atomically: true, encoding: .utf8)
    }
    func scan(_ mac: MacPermissions = .init(readable: false, grants: []), procs: [RunningProcess] = []) -> Report {
        Scanner(home: home, processes: procs, permissions: mac, appDirs: [home("Applications")]).run()
    }
}
func at(_ daysAgo: Double) -> String { Date.now.addingTimeInterval(-daysAgo * 86400).ISO8601Format() }

@Test func tomlReadsQuotedTablesCommentsAndMultilineValues() {
    let t = Toml("""
    model = "x" # note
    [projects."/a/b.c"]
    trust_level = "trusted"
    [mcp_servers.gh.http_headers]
    Authorization = "Bearer a#b"
    [sandbox_workspace_write]
    writable_roots = [
      "/one", # first
      "/two",
    ]
    network_access = true
    """)
    #expect(t.string("model") == "x")
    #expect(t.string("projects", "/a/b.c", "trust_level") == "trusted")
    #expect(t.string("mcp_servers", "gh", "http_headers", "Authorization") == "Bearer a#b")
    #expect(t.bool("sandbox_workspace_write", "network_access") == true)
    #expect(t.children(of: "projects") == ["/a/b.c"])
}

@Test func secretNamesSkipToolInternals() {
    for n in ["OPENAI_API_KEY", "GITHUB_TOKEN", "DB_PASSWORD", "DATABASE_URL", "Authorization"] { #expect(SecretNames.looksSecret(n), "\(n)") }
    for n in ["PATH", "GIT_CONFIG_KEY_0", "KEYBOARD_LAYOUT", "CLAUDE_CODE_MESSAGING_TOKEN", "MONKEY"] { #expect(!SecretNames.looksSecret(n), "\(n)") }
}

@Test func processParsingKeepsNamesAndDropsValuesAndPrompts() throws {
    var b = withUnsafeBytes(of: Int32(4)) { Array($0) }
    for s in ["/bin/claude", "", "claude", "--permission-mode", "bypassPermissions", "my private prompt", "API_KEY=hunter2", "DISABLE_TELEMETRY=1"] { b += Array(s.utf8) + [0] }
    let p = try #require(RunningProcess(pid: 1, path: "/bin/claude", buffer: b))
    #expect(p.flags == ["--permission-mode=bypassPermissions"])
    #expect(p.envNames == ["API_KEY", "DISABLE_TELEMETRY"])
    #expect(p.switches == ["DISABLE_TELEMETRY": "1"])
    #expect(!"\(p)".contains("hunter2") && !"\(p)".contains("private prompt"))
}

@Test func usageOverridesASafeLookingClaudeConfig() throws {
    let f = Fixture()
    f.write(".claude/settings.json", "{}")
    f.write(".claude/projects/p/s.jsonl", """
    {"type":"user","uuid":"1","timestamp":"\(at(1))","permissionMode":"bypassPermissions"}
    {"type":"user","uuid":"1","timestamp":"\(at(1))","permissionMode":"bypassPermissions"}
    {"type":"user","uuid":"2","timestamp":"\(at(1))","permissionMode":"default"}
    {"type":"user","uuid":"3","timestamp":"\(at(30))","permissionMode":"bypassPermissions"}
    {"type":"assistant","timestamp":"\(at(1))","cwd":"/w","message":{"content":[{"type":"tool_use","id":"a","name":"Read","input":{"file_path":"/w/.env"}},{"type":"tool_use","id":"b","name":"Write","input":{"file_path":"/w/x.swift"}}]}}
    """)
    let a = Activity.claude(f.home, days: 7)
    #expect(a.modes == ["bypassPermissions": 1, "default": 1])
    #expect(a.topFolders.first?.path == "/w" && a.topFolders.first?.reads == 1 && a.topFolders.first?.writes == 1)
    #expect(a.sensitive == ["/w/.env": 1])
    f.write(".local/bin/claude", "")
    let t = try #require(f.scan().tools.first { $0.id == "claude-code" })
    #expect(t.top(.approvals)?.level == .high)
    #expect(t.folders[0].write == .auto)
}

@Test func quietClaudeSetupIsNotFlagged() throws {
    let f = Fixture()
    f.write(".local/bin/claude", "")
    f.write(".claude/settings.json", #"{"env":{"DISABLE_TELEMETRY":"1","DISABLE_ERROR_REPORTING":"1"},"sandbox":{"enabled":true}}"#)
    let t = try #require(f.scan().tools.first { $0.id == "claude-code" })
    #expect(t.highCount == 0)
    #expect(t.folders[0].read == .ask && t.folders[0].write == .ask)
    #expect(t.findings(in: .telemetry).allSatisfy { $0.level <= .unknown })
}

@Test func codexFullAccessSeenInLogs() throws {
    let f = Fixture()
    f.write(".local/bin/codex", "")
    f.write(".codex/config.toml", "[analytics]\nenabled = false\n[mcp_servers.gh]\nurl = \"u\"\n[mcp_servers.gh.http_headers]\nAuthorization = \"Bearer sekret-value\"\n")
    let safe = try #require(f.scan().tools.first { $0.id == "openai" })
    #expect(safe.folders[0].read == .auto && safe.folders[0].write == .ask)
    f.write(".codex/sessions/s.jsonl", #"{"timestamp":"\#(at(1))","type":"turn_context","payload":{"turn_id":"t","cwd":"/w","sandbox_policy":{"type":"danger-full-access"}}}"#)
    let r = f.scan(), t = try #require(r.tools.first { $0.id == "openai" })
    #expect(t.top(.approvals)?.level == .high && t.folders[0].write == .auto)
    #expect(t.findings.contains { $0.title.contains("plain text") && $0.category == .secrets })
    #expect(!String(decoding: try JSONEncoder().encode(r), as: UTF8.self).contains("sekret-value"))
}

@Test func leftoverSettingsNeverAlarm() throws {
    let f = Fixture()
    f.write("Library/Application Support/Cursor/User/settings.json", "{ // c\n \"chat.tools.terminal.autoApprove\": {\"rm\": true}, }")
    let t = try #require(f.scan().tools.first { $0.id == "cursor" })
    #expect(t.presence == .leftover && t.top(.approvals)?.level == .notice)
}

@Test func macPermissionsMatchTheRightAppAndReachItsAgents() throws {
    let f = Fixture()
    f.write("Applications/Claude.app/Contents/Info.plist", "")
    f.write("Applications/Ghostty.app/Contents/Info.plist", "")
    f.write(".local/bin/claude", "")
    let mac = MacPermissions(readable: true, grants: [
        .init(service: "kTCCServiceScreenCapture", client: "com.mitchellh.ghostty", auth: 2),
        .init(service: "kTCCServiceMicrophone", client: "com.anthropic.claudefordesktop", auth: 0),
        .init(service: "kTCCServiceAccessibility", client: "com.anthropic.claude-code", auth: 2)])
    let r = f.scan(mac)
    #expect(r.tools.first { $0.id == "claude-desktop" }?.top(.system)?.level == .ok)
    #expect(r.tools.first { $0.name == "Ghostty" }?.top(.system)?.level == .high)
    #expect(r.tools.first { $0.id == "claude-code" }?.findings.contains { $0.title.contains("Claude Code: Control the Mac") } == true)
    #expect(r.tools.first { $0.id == "claude-code" }?.findings.contains { $0.detail.contains("Ghostty (Record the screen)") } == true)
}

@Test func scannerStaysOutOfGuardedFoldersWithoutFullDiskAccess() {
    let f = Fixture()
    f.write("Documents/x.json", "{}")
    #expect(f.home.json(f.home("Documents/x.json")) == nil)
    var h = f.home; h.fullDisk = true
    #expect(h.json(h("Documents/x.json")) != nil)
}

@Test func permissionPagesListOnlyAppsThatCouldAsk() throws {
    let f = Fixture()
    f.write("Applications/Claude.app/Contents/Info.plist", #"<?xml version="1.0"?><plist version="1.0"><dict><key>NSMicrophoneUsageDescription</key><string>x</string></dict></plist>"#)
    f.write("Applications/Ghostty.app/Contents/Info.plist", "")
    f.write(".local/bin/claude", "")
    let tools = f.scan().tools
    func names(_ id: String) throws -> Set<String> { Set(try #require(MacPane.all.first { $0.id == id }).candidates(tools).map(\.name)) }
    #expect(try names("Privacy_Microphone") == ["Claude", "Claude Code"])
    #expect(try names("Privacy_ScreenCapture") == ["Claude", "Claude Code", "Ghostty", "Terminal"], "any app can ask")
    #expect(try names("Privacy_Camera").isEmpty)
}
