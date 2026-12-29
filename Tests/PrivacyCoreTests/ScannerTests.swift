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

private func process(_ name: String, _ pid: Int32 = 1, _ args: [String] = [], path: String? = nil) -> RunningProcess {
    var b = withUnsafeBytes(of: Int32(args.count + 1)) { Array($0) }
    for s in ["/bin/" + name, "", name] + args { b += Array(s.utf8) + [0] }
    return RunningProcess(pid: pid, path: path ?? "/bin/" + name, buffer: b)!
}
private func claude(_ pid: Int32, _ args: String...) -> RunningProcess { process("claude", pid, args) }

@Test func claudeLogsGiveFoldersAndTheLatestModePerSession() {
    let f = Fixture()
    f.write(".claude/projects/p/s.jsonl", """
    {"type":"user","sessionId":"s","timestamp":"\(at(1))","permissionMode":"auto"}
    {"type":"user","sessionId":"s","timestamp":"\(at(2))","permissionMode":"bypassPermissions"}
    {"type":"user","sessionId":"old","timestamp":"\(at(30))","permissionMode":"bypassPermissions"}
    {"type":"assistant","timestamp":"\(at(1))","cwd":"/w","message":{"content":[{"type":"tool_use","id":"a","name":"Read","input":{"file_path":"/w/.env"}},{"type":"tool_use","id":"b","name":"Write","input":{"file_path":"/w/x.swift"}}]}}
    """)
    let a = Activity.claude(f.home, days: 7)
    #expect(a.lastMode.mapValues(\.mode) == ["s": "auto"])
    #expect(a.topFolders.first?.path == "/w" && a.topFolders.first?.reads == 1 && a.topFolders.first?.writes == 1)
    #expect(a.sensitive == ["/w/.env": 1])
}

@Test func onlyRunningClaudeSessionsCountAsBypassed() throws {
    let f = Fixture()
    f.write(".local/bin/claude", "")
    f.write(".claude/projects/p/s.jsonl", #"{"type":"user","sessionId":"s","timestamp":"\#(at(1))","permissionMode":"bypassPermissions"}"#)
    func session(startedDaysAgo d: Double) {
        f.write(".claude/sessions/7.json", #"{"sessionId":"s","startedAt":\#(Int(Date.now.addingTimeInterval(-d * 86400).timeIntervalSince1970 * 1000))}"#)
    }
    func check(_ procs: RunningProcess..., short: String, _ level: Level, write: Access) throws {
        let t = try #require(f.scan(procs: procs).tools.first { $0.id == "claude-code" })
        let a = try #require(t.findings.first { $0.key == "approval-mode" })
        #expect(a.short == short && a.level == level && t.folders[0].write == write)
    }
    // Finished sessions don't count, and neither does bypass being merely available.
    try check(short: "Asks first", .ok, write: .ask)
    try check(claude(7, "--permission-mode=auto", "--allow-dangerously-skip-permissions"), short: "AI-reviewed (Auto mode)", .notice, write: .reviewed)
    // Resumed in auto after bypassed prompts.
    session(startedDaysAgo: 0.5)
    try check(claude(7, "--permission-mode=auto"), short: "AI-reviewed (Auto mode)", .notice, write: .reviewed)
    // Switched to bypass after it started.
    session(startedDaysAgo: 2)
    try check(claude(7, "--permission-mode=auto"), short: "Never asks", .high, write: .auto)
    // One bypassed session is enough.
    try check(claude(8, "--permission-mode", "auto"), claude(9, "--dangerously-skip-permissions"), short: "Never asks", .high, write: .auto)
}

@Test func environmentCheckSaysItLookedAtTheRunningTool() throws {
    let f = Fixture()
    f.write(".local/bin/claude", "")
    func evidence(_ vars: String...) throws -> Evidence? {
        var p = claude(1)
        p.envNames = Set(vars)
        return try #require(f.scan(procs: [p]).tools.first { $0.id == "claude-code" }).findings.first { $0.category == .secrets && $0.title.contains("environment") }?.evidence
    }
    #expect(try evidence("PATH") == .running)
    #expect(try evidence("PATH", "API_KEY") == .running)
    #expect(try evidence() == .setting)
}

@Test func quietClaudeSetupIsNotFlagged() throws {
    let f = Fixture()
    f.write(".local/bin/claude", "")
    f.write(".claude/settings.json", #"{"env":{"DISABLE_TELEMETRY":"1","DISABLE_ERROR_REPORTING":"1"},"sandbox":{"enabled":true}}"#)
    let t = try #require(f.scan().tools.first { $0.id == "claude-code" })
    #expect(t.highCount == 0)
    #expect(t.status(.sandbox)?.short == "On" && t.status(.connections)?.short == "None found" && t.status(.connections)?.level == .ok)
    #expect(t.folders[0].read == .ask && t.folders[0].write == .ask)
    #expect(t.status(.telemetry)?.short == "Off" && t.findings(in: .telemetry).contains { $0.title == "Model training choice" && $0.evidence == .online && $0.link?.host() == "claude.ai" })
    #expect(t.findings(in: .telemetry).allSatisfy { $0.level <= .unknown })
}

@Test func codexFullAccessOnlyCountsInRunningSessions() throws {
    let f = Fixture()
    f.write(".local/bin/codex", "")
    f.write(".codex/config.toml", "[analytics]\nenabled = false\n[mcp_servers.gh]\nurl = \"u\"\n[mcp_servers.gh.http_headers]\nAuthorization = \"Bearer sekret-value\"\n")
    let safe = try #require(f.scan().tools.first { $0.id == "openai" })
    #expect(safe.folders[0].read == .auto && safe.folders[0].write == .ask)
    f.write(".codex/sessions/s.jsonl", #"{"timestamp":"\#(at(1))","type":"turn_context","payload":{"turn_id":"t","cwd":"/w","sandbox_policy":{"type":"danger-full-access"}}}"#)
    // A finished session, or an app server with nothing loaded, says nothing about now.
    var server = process("codex", 1, ["app-server"])
    for procs in [[], [server]] {
        let t = try #require(f.scan(procs: procs).tools.first { $0.id == "openai" })
        #expect(t.top(.approvals)?.level == .ok && t.top(.sandbox)?.level == .ok && t.folders[0].write == .ask)
    }
    server.sessionLogs = [f.home(".codex/sessions/s.jsonl")]
    let r = f.scan(procs: [server]), t = try #require(r.tools.first { $0.id == "openai" })
    #expect(t.top(.sandbox)?.short == "Off" && t.top(.sandbox)?.level == .high && t.top(.approvals)?.short == "Asks sometimes" && t.folders[0].write == .auto)
    #expect(t.findings.contains { $0.title.contains("plain text") && $0.category == .secrets })
    #expect(!String(decoding: try JSONEncoder().encode(r), as: UTF8.self).contains("sekret-value"))
}

@Test func runningCodexSessionOverridesItsConfigAndItsOwnEarlierTurns() throws {
    let f = Fixture()
    f.write(".local/bin/codex", "")
    f.write(".codex/config.toml", "sandbox_mode = \"danger-full-access\"\napproval_policy = \"never\"\n")
    func turn(_ s: String, _ a: String) -> String { #"{"timestamp":"\#(at(20))","type":"turn_context","payload":{"sandbox_policy":{"type":"\#(s)"},"approval_policy":"\#(a)"}}"# }
    f.write(".codex/sessions/s.jsonl", turn("danger-full-access", "never") + "\n" + turn("workspace-write", "on-request"))
    func top(_ p: [RunningProcess]) throws -> Finding { try #require(f.scan(procs: p).tools.first { $0.id == "openai" }?.top(.approvals)) }
    #expect(try top([]).level == .high)
    var p = process("codex"); p.sessionLogs = [f.home(".codex/sessions/s.jsonl")]
    #expect(try top([p]).level == .ok)
    // Before its first turn, a session is judged by how it was started.
    #expect(try top([process("codex", 1, ["--sandbox", "read-only", "--ask-for-approval", "on-request"])]).level == .ok)
    #expect(try top([p, process("codex", 2, ["--yolo"])]).level == .high)
}

@Test func openSessionLogsAreFoundInARealProcess() throws {
    let f = Fixture()
    f.write("sessions/rollout-x.jsonl", "")
    let h = try #require(FileHandle(forReadingAtPath: f.home("sessions/rollout-x.jsonl")))
    defer { try? h.close() }
    #expect(RunningProcess.openFiles(getpid()).contains { $0.hasSuffix("/sessions/rollout-x.jsonl") })
}

@Test func geminiAndCopilotFollowTheirRunningSessions() throws {
    let f = Fixture()
    for n in ["gemini", "copilot"] { f.write(".local/bin/" + n, "") }
    f.write(".ssh/id", "")
    f.write(".gemini/settings.json", #"{"general":{"defaultApprovalMode":"auto_edit"}}"#)
    func levels(_ id: String, _ p: [RunningProcess]) throws -> [Level?] {
        let t = try #require(f.scan(procs: p).tools.first { $0.id == id })
        return [t.top(.approvals)?.level, t.top(.files)?.level]
    }
    #expect(try levels("gemini-cli", []) == [.notice, .ok])
    #expect(try levels("gemini-cli", [process("gemini", 1, ["--approval-mode=default"])]) == [.ok, .ok])
    #expect(try levels("gemini-cli", [process("gemini", 1, ["-y"])]) == [.high, .high])
    #expect(try levels("copilot-cli", [process("copilot")]) == [.ok, .ok])
    #expect(try levels("copilot-cli", [process("copilot", 1, ["--yolo"])]) == [.high, .high])
}

@Test func leftoverCrashReporterIsNotARunningApp() throws {
    let f = Fixture()
    f.write("Applications/ChatGPT.app/Contents/Info.plist", "")
    let p = process("browser_crashpad_handler", path: f.home("Applications/ChatGPT.app/Contents/Helpers/browser_crashpad_handler"))
    #expect(try #require(f.scan(procs: [p]).tools.first { $0.id == "openai" }).running == false)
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
