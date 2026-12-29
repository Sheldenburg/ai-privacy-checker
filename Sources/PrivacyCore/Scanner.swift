import Foundation
import SQLite3

public struct Scanner {
    var home: Home
    let procs: [RunningProcess]
    let shell: ShellProfile
    let mac: MacPermissions
    let appDirs: [String]
    let days: Int
    let now: Date

    public init(home: Home = Home(), processes: [RunningProcess]? = nil, permissions: MacPermissions? = nil,
                appDirs: [String]? = nil, days: Int = 7, now: Date = .now) {
        let mac = permissions ?? .load(home)
        var h = home; h.fullDisk = mac.readable
        self.home = h; self.mac = mac; self.days = days; self.now = now
        procs = processes ?? RunningProcess.all()
        shell = ShellProfile(h)
        self.appDirs = appDirs ?? ["/Applications", home("Applications")]
    }

    public func run() -> Report {
        let launchers = hosts(), editorTool = vscode()
        var tools = [claudeCode(), claudeDesktop(), openAI(), cursor(), editorTool, copilotCLI(), gemini()] + launchers
        for i in tools.indices {
            if ["claude-code", "copilot-cli", "gemini-cli"].contains(tools[i].id) { tools[i].findings.append(inherited(launchers + [editorTool])) }
            if tools[i].id == "claude-code" {
                // It can also hold grants of its own, listed in System Settings as "claude".
                tools[i].findings += mac.findings(clients: ["com.anthropic.claude-code"], app: "Claude Code", bundlePath: nil).filter { $0.evidence == .macOS && $0.level >= .notice }
            }
            // Terminals only start agents, so these two don't apply to them.
            if !tools[i].id.hasPrefix("host-") {
                if tools[i].findings(in: .sandbox).isEmpty {
                    tools[i].findings.append(Finding(.sandbox, .unknown, short: "Not checked", "This app doesn't check \(tools[i].name)'s sandbox yet", evidence: .unreadable))
                }
                if tools[i].findings(in: .connections).isEmpty {
                    tools[i].findings.append(Finding(.connections, .ok, short: "None found", "No connectors found in its settings on this Mac",
                                                     "Connectors added in an online account or for a single project aren't checked.", evidence: .setting))
                }
            }
            // Settings of an app that is gone can't do anything until it is reinstalled.
            if tools[i].presence == .leftover {
                for j in tools[i].findings.indices where tools[i].findings[j].level == .high { tools[i].findings[j].level = .notice }
            }
        }
        return Report(scannedAt: now, logDays: days, canReadMacPermissions: mac.readable, tools: tools.filter { $0.presence != .absent })
    }

    // MARK: Shared pieces

    func app(_ names: String...) -> String? {
        for d in appDirs { for n in names where home.exists("\(d)/\(n).app") { return "\(d)/\(n).app" } }
        return nil
    }
    func version(_ app: String?) -> String? {
        app.flatMap { NSDictionary(contentsOfFile: $0 + "/Contents/Info.plist")?["CFBundleShortVersionString"] as? String }
    }
    func cli(_ name: String) -> String? { clis(name).first }
    /// Every copy, because people often have an old one left over from another installer.
    func clis(_ name: String) -> [String] {
        var dirs = ["/usr/local/bin", "/opt/homebrew/bin", home(".local/bin"), home(".bun/bin"), home(".npm-global/bin"), home(".claude/local")]
        let nvm = home(".nvm/versions/node")
        dirs += ((try? FileManager.default.contentsOfDirectory(atPath: nvm)) ?? []).sorted().reversed().map { "\(nvm)/\($0)/bin" }
        return dirs.map { "\($0)/\(name)" }.filter(home.exists)
    }
    func running(program: String? = nil, inApp: String? = nil) -> [RunningProcess] {
        procs.filter { p in
            // Crash reporters can outlive their app by months.
            if (p.path as NSString).lastPathComponent.contains("crashpad_handler") { return false }
            if let a = inApp, p.path.hasPrefix(a + "/") { return true }
            guard let n = program else { return false }
            return (p.path as NSString).lastPathComponent == n
                || p.programs.contains { ($0 as NSString).lastPathComponent == n }
        }
    }

    /// Looks a privacy switch up in the order it would take effect, and says where it was found.
    func setting(_ name: String, env: [String: Any]?, file: String, _ live: [RunningProcess]) -> (value: String, source: String)? {
        if let v = env?[name] { return ("\(v)", home.short(file)) }
        if let v = live.compactMap({ $0.switches[name] }).first { return (v, "running process") }
        if let v = shell.switches[name] { return (v, shell.names[name] ?? "shell profile") }
        return nil
    }

    static let credentialPlaces = [".ssh", ".aws", ".config/gcloud", ".config/gh", ".azure", ".kube", ".docker/config.json",
                                   ".gnupg", ".netrc", ".npmrc", ".pypirc"]

    func credentials(read: Access, denied: [String] = [], why: String) -> Finding {
        let present = Self.credentialPlaces.filter { home.exists(home($0)) }
        let open = present.filter { p in !denied.contains { DenyRules.blocksReading(p, rule: $0, home: home) } }.map { "~/" + $0 }
        guard !open.isEmpty else {
            return Finding(.secrets, .ok, short: "None found", "No common credential folders in reach", evidence: .onDisk)
        }
        return Finding(.secrets, read == .auto ? .high : .notice, short: read == .auto ? "Can read keys" : read == .reviewed ? "AI-reviewed (Auto mode)" : "Asks first",
                       read == .auto ? "Can read your credential files without asking" : read == .reviewed ? "Can read your credential files if an AI reviewer allows it" : "Can read your credential files if you approve",
                       "\(list(open, max: 12)). \(why)", evidence: .onDisk).tracked("credentials", open, "readable credential location")
    }

    func environment(_ live: [RunningProcess], tool: String) -> Finding {
        let names = Set(live.flatMap(\.envNames)), secret = names.filter(SecretNames.looksSecret).sorted()
        let exported = shell.names.keys.filter(SecretNames.looksSecret).sorted()
        if !secret.isEmpty {
            return Finding(.secrets, .high, short: "Exposed", "\(plural(secret.count, "secret")) in its environment right now",
                           "\(list(secret, max: 12)). Names only; values were not read. Commands it starts normally inherit these.",
                           evidence: .running, source: "running process").tracked("env-secrets", secret, "exposed secret")
        }
        if !exported.isEmpty {
            return Finding(.secrets, .notice, short: "Exposed", "Your shell profile exports \(plural(exported.count, "secret"))",
                           "\(list(exported, max: 12)). Anything started from a terminal inherits these.", evidence: .setting,
                           source: shell.names[exported[0]], fix: "Move them out of the shell profile and load them per project").tracked("shell-secrets", exported, "secret exported by your shell")
        }
        return Finding(.secrets, .ok, short: "None found", "No secret-looking environment variables found",
                       names.isEmpty ? "\(tool) isn't running or hides its environment, so only your shell profile was checked."
                                     : "Checked \(plural(names.count, "variable")) in the running process, by name.",
                       evidence: names.isEmpty ? .setting : .running)
    }

    func connectors(_ servers: [String: Any], file: String) -> [Finding] {
        let on = servers.compactMapValues { $0 as? [String: Any] }.filter { $0.value.bool("disabled") != true && $0.value.bool("enabled") != false }
        guard !on.isEmpty else { return [] }
        var out = [Finding(.connections, .notice, short: plural(on.count, "connector"), "\(plural(on.count, "MCP connector")) switched on",
                           "\(list(on.keys.sorted(), max: 12)). Each one runs its own code or sends data to its own service. Counted from its main settings file on this Mac, so connectors added in an online account or for a single project aren't included.",
                           evidence: .setting, source: home.short(file)).tracked("connectors", on.keys.sorted(), "MCP connector")]
        let plain = on.filter { _, s in
            [s.dict("env"), s.dict("headers"), s.dict("http_headers")].compactMap { $0 }.contains { d in
                d.contains { k, v in SecretNames.looksSecret(k) && !((v as? String) ?? "").isEmpty && !((v as? String) ?? "").contains("${") }
            }
        }.keys.sorted()
        if !plain.isEmpty {
            out.append(Finding(.secrets, .high, short: "Exposed", "Connector credentials stored as plain text",
                               "\(list(plain)). Any tool that can read this file can use them.", evidence: .setting, source: home.short(file),
                               fix: "Move the value into an environment variable or keychain and rotate it").tracked("plain-credentials", plain, "connector with a plain-text credential"))
        }
        return out
    }

    func browser(_ needle: String, _ name: String) -> [Finding] {
        let base = home("Library/Application Support/")
        let found = ["Google/Chrome": "Chrome", "BraveSoftware/Brave-Browser": "Brave", "Microsoft Edge": "Edge", "Arc/User Data": "Arc"].filter { dir, _ in
            ((try? FileManager.default.contentsOfDirectory(atPath: base + dir + "/NativeMessagingHosts")) ?? []).contains { $0.contains(needle) }
        }.values.sorted()
        guard !found.isEmpty else { return [] }
        return [Finding(.connections, .notice, short: "Browser link", "\(name) has a browser link installed",
                        "\(list(found)). If its extension is also installed, it can act in your signed-in browser on sites you allow.",
                        evidence: .setting, source: "NativeMessagingHosts").tracked("browser-link", found, "browser link")]
    }

    func folder(_ p: String, _ read: Access, _ write: Access, _ basis: String) -> FolderAccess {
        let full = home.expand(p)
        return .init(path: home.short(full), read: read, write: write, basis: basis, exists: home.exists(full))
    }
    public static let everything = "Everything your account can open"
    public static let trusted = "Folder you trusted"
    func use(_ a: Activity) -> [FolderUse] {
        a.topFolders.prefix(8).map { .init(path: home.short($0.path), reads: $0.reads, writes: $0.writes) }
    }
    static let claudePrivacy = "https://claude.ai/settings/data-privacy-controls"
    static let training = "Whether chats may train models is saved in your online account, not on this Mac."

    // MARK: Claude Code

    static func claudeAccess(_ mode: String, inside: Bool) -> (Access, Access) {
        switch mode {
        case "bypassPermissions": (.auto, .auto)
        case "auto": (inside ? .auto : .reviewed, inside ? .auto : .reviewed)
        case "acceptEdits": (inside ? .auto : .ask, inside ? .auto : .ask)
        case "plan": (inside ? .auto : .ask, .ask)
        case "dontAsk": (inside ? .auto : .blocked, .blocked)
        default: (inside ? .auto : .ask, .ask)
        }
    }

    static func approvalName(_ mode: String) -> String {
        switch mode {
        case "bypassPermissions": "Never asks"
        case "auto": "AI-reviewed (Auto mode)"
        case "acceptEdits": "Asks sometimes"
        case "dontAsk": "Blocks by default"
        default: "Asks first"
        }
    }

    /// Most permissive last, so several running sessions are judged by the loosest one.
    static func claudeRank(_ mode: String) -> Int {
        ["dontAsk", "plan", "default", "acceptEdits", "auto", "bypassPermissions"].firstIndex(of: mode) ?? 2
    }

    /// The mode a running session is in now: how it was started, unless a later prompt shows it was switched.
    func claudeMode(_ p: RunningProcess, _ act: Activity) -> String? {
        if let s = home.json(home(".claude/sessions/\(p.pid).json")), let id = s.str("sessionId"), let ms = s["startedAt"] as? Double,
           let last = act.lastMode[id], last.at >= Date(timeIntervalSince1970: ms / 1000).ISO8601Format().dropLast() { return last.mode }
        if p.flags.contains("--dangerously-skip-permissions") { return "bypassPermissions" }
        let flag = "--permission-mode="
        return p.flags.last { $0.hasPrefix(flag) }.map { String($0.dropFirst(flag.count)) }
    }

    func claudeCode() -> Tool {
        let file = home(".claude/settings.json")
        let s = home.json(file) ?? [:], state = home.json(home(".claude.json")) ?? [:], env = s.dict("env")
        let live = running(program: "claude").filter { !$0.path.contains("/Claude.app/") }
        let exe = cli("claude")
        var t = Tool(id: "claude-code", name: "Claude Code", vendor: "Anthropic", symbol: "terminal", version: nil,
                     presence: exe != nil || !live.isEmpty ? .installed : home.exists(home(".claude")) ? .leftover : .absent, running: !live.isEmpty)
        guard t.presence != .absent else { return t }
        let act = Activity.claude(home, days: days, now: now)
        let perms = s.dict("permissions") ?? [:]
        let configured = perms.str("defaultMode") ?? "default"
        // Only what is running now counts. Earlier sessions say nothing about the current setup.
        let modes = live.map { claudeMode($0, act) ?? configured }
        let mode = modes.max { Self.claudeRank($0) < Self.claudeRank($1) } ?? configured
        let source = live.isEmpty ? home.short(file) : "running process"
        let evidence: Evidence = !live.isEmpty ? .observed : perms["defaultMode"] == nil ? .vendorDefault : .setting

        // Approvals
        if mode == "bypassPermissions" {
            let n = modes.filter { $0 == mode }.count
            var d = live.isEmpty ? "Your settings start every session in bypass mode." : "\(plural(n, "running session is", "running sessions are")) in bypass mode now."
            if !live.isEmpty && configured != mode { d += " Your settings file doesn't set this, so it came from the app or command that started the session." }
            t.findings.append(Finding(.approvals, .high, short: "Never asks", "Runs without asking you", d, evidence: evidence, source: source,
                                      fix: "Pick the default or plan permission mode in the app that starts Claude Code").tracked("approval-mode"))
        } else {
            t.findings.append(Finding(.approvals, ["auto", "acceptEdits"].contains(mode) ? .notice : .ok, short: Self.approvalName(mode),
                                      live.isEmpty ? "Starts in \(mode) mode" : "Running in \(mode) mode",
                                      live.isEmpty ? "Not running now, so this is from your settings." : "No running session is in bypass mode.",
                                      evidence: evidence, source: source).tracked("approval-mode"))
        }
        let vs = home.json(home("Library/Application Support/Code/User/settings.json")) ?? [:]
        if vs.bool("claudeCode.allowDangerouslySkipPermissions") == true {
            t.findings.append(Finding(.approvals, .notice, short: "", "Bypass mode is unlocked in VS Code", evidence: .setting,
                                      source: "VS Code settings", fix: "Remove claudeCode.allowDangerouslySkipPermissions"))
        }
        if home.json(home("Library/Application Support/Claude/claude_desktop_config.json"))?.dict("preferences")?.bool("bypassPermissionsModeEnabled") == true {
            t.findings.append(Finding(.approvals, .notice, short: "", "Bypass mode is unlocked in the Claude desktop app", evidence: .setting,
                                      source: "claude_desktop_config.json", fix: "Turn it off in the desktop app's Claude Code settings"))
        }
        let sandboxed = s.dict("sandbox")?.bool("enabled") == true
        let filesOpen = sandboxed && s.dict("sandbox")?.dict("filesystem")?.bool("disabled") == true
        t.findings.append(Finding(.sandbox, sandboxed && !filesOpen ? .ok : .notice, short: filesOpen ? "On, without file limits" : sandboxed ? "On" : "Off",
                                  filesOpen ? "Shell sandbox is on, but doesn't limit files" : sandboxed ? "Shell sandbox is on" : "Shell sandbox is off",
                                  filesOpen ? "Commands it runs can change any file you can edit. Only their internet access is limited."
                                            : sandboxed ? "Commands can write only to the project and a temp folder, but can still read most files."
                                            : "Commands it runs can change any file you can edit and reach any website.",
                                  evidence: s.dict("sandbox")?["enabled"] == nil ? .vendorDefault : .setting, source: home.short(file), fix: filesOpen ? "Open Sandbox settings and turn off “Remove all file limits”" : sandboxed ? nil : "Open Sandbox settings and turn on “Use the sandbox”"))
        if let allow = perms.strs("allow"), !allow.isEmpty {
            t.findings.append(Finding(.approvals, .ok, short: "Allow rules", "\(plural(allow.count, "always-allow rule")) for every project", list(allow), evidence: .setting, source: home.short(file)))
        }

        if let deny = perms.strs("deny"), !deny.isEmpty {
            t.findings.append(Finding(.approvals, .ok, short: "Deny rules", "\(plural(deny.count, "deny rule")) for every project", list(deny), evidence: .setting, source: home.short(file)))
        }

        if let rules = try? AutoModeRules.load(home) {
            // Losing the built-in blocks is the serious one. Losing the built-in exceptions only makes auto mode stricter.
            let names: [(AutoModeRules.List, String)] = [(.hardDeny, "always blocked"), (.softDeny, "blocked unless you ask"), (.environment, "your environment")]
            let off = names.filter { rules.builtInsOff($0.0) }
            if !off.isEmpty {
                t.findings.append(Finding(.approvals, off.contains { $0.0 != .environment } ? .high : .notice, short: mode == "auto" ? "AI-reviewed (Auto mode)" : "", "Auto mode's built-in rules are switched off for: \(list(off.map(\.1)))",
                                          "Your own list replaces them because it doesn't include \"$defaults\". This matters when Claude Code runs in auto mode.", evidence: .setting, source: home.short(file),
                                          fix: "Open Auto mode rules and choose Bring back built-in rules").tracked("auto-mode-defaults", off.map(\.1), "auto mode list without built-in rules"))
            } else if rules.count > 0 {
                t.findings.append(Finding(.approvals, .ok, short: "Auto rules", "\(plural(rules.count, "auto mode rule")) of your own", evidence: .setting, source: home.short(file)))
            }
        }

        // Folders
        let outside = Self.claudeAccess(mode, inside: false), inside = Self.claudeAccess(mode, inside: true)
        t.folders = [.init(path: Self.everything, read: outside.0, write: outside.1, basis: mode == "bypassPermissions" ? "Bypass mode" : "\(mode) mode", exists: true)]
        t.folders += (perms.strs("additionalDirectories") ?? []).map { folder($0, inside.0, inside.1, "Extra folder in settings") }
        let projects = (state.dict("projects") ?? [:]).compactMapValues { $0 as? [String: Any] }
        t.folders += projects.filter { $0.value.bool("hasTrustDialogAccepted") == true }.keys.sorted().map { folder($0, inside.0, inside.1, Self.trusted) }
        t.folderFile = "~/.claude.json"
        t.folderNote = "macOS separately guards Desktop, Documents and Downloads. A command-line tool uses the grant of the app that launched it, such as your terminal or editor."
        t.recentUse = use(act)
        t.findings.append(fileFinding(outside, trusted: t.folders.dropFirst().filter(\.exists).count))

        // Secrets
        t.findings.append(credentials(read: outside.0, denied: perms.strs("deny") ?? [], why: outside.0 == .auto ? "Bypass mode skips the prompt." : outside.0 == .reviewed ? "In auto mode, a second AI model decides instead of you." : "Reads outside the project prompt first."))
        t.findings.append(environment(live, tool: "Claude Code"))
        if !act.sensitive.isEmpty {
            let top = act.sensitive.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map { home.short($0.key) }
            t.findings.append(Finding(.secrets, .high, short: "Exposed", "Opened \(plural(top.count, "sensitive file")) in the last \(days) days",
                                      "\(list(top, max: 8)). File tools only; files read by shell commands aren't counted.", evidence: .observed, source: "~/.claude/projects",
                                      fix: "Open Auto mode rules and add a deny rule such as Read(**/.env)").tracked("opened-secrets", top, "opened sensitive file"))
        }

        // Telemetry
        let quiet = setting("CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC", env: env, file: file, live)
        let cloud = ["CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_VERTEX", "CLAUDE_CODE_USE_FOUNDRY"].contains { Switches.on(setting($0, env: env, file: file, live)?.value) }
        func outbound(_ names: [String], title: String, detail: String, fix: String) {
            let hit = names.compactMap { setting($0, env: env, file: file, live) }.first { Switches.on($0.value) } ?? quiet.flatMap { Switches.on($0.value) ? $0 : nil }
            if let hit { t.findings.append(Finding(.telemetry, .ok, short: "Off", "\(title): off", evidence: .setting, source: hit.source)) }
            else if cloud { t.findings.append(Finding(.telemetry, .ok, short: "Off", "\(title): off by default with your cloud provider", evidence: .vendorDefault)) }
            else { t.findings.append(Finding(.telemetry, .notice, short: "On", "\(title): on", detail, evidence: .vendorDefault, source: "code.claude.com/docs/en/data-usage", fix: fix).tracked(title)) }
        }
        outbound(["DISABLE_TELEMETRY", "DO_NOT_TRACK"], title: "Usage metrics", detail: "Anthropic says these never include code, prompts or file paths.", fix: "Add \"DISABLE_TELEMETRY\": \"1\" to env in ~/.claude/settings.json")
        outbound(["DISABLE_ERROR_REPORTING"], title: "Error reports", detail: "This is the default for Pro, Max and Ultra sign-ins; other plans are off. Known secrets and paths are redacted before sending.", fix: "Add \"DISABLE_ERROR_REPORTING\": \"1\" to env in ~/.claude/settings.json")
        let otel = Switches.on(setting("CLAUDE_CODE_ENABLE_TELEMETRY", env: env, file: file, live)?.value)
        let prompts = Switches.on(setting("OTEL_LOG_USER_PROMPTS", env: env, file: file, live)?.value)
        t.findings.append(Finding(.telemetry, otel ? (prompts ? .high : .notice) : .ok, short: otel ? (prompts ? "Sends prompts" : "On") : "Off",
                                  otel ? "OpenTelemetry export: on\(prompts ? ", including your prompts" : "")" : "OpenTelemetry export: off", evidence: otel ? .setting : .vendorDefault).tracked("otel"))
        t.findings.append(Finding(.telemetry, .unknown, short: "", "Model training choice", Self.training, evidence: .online, fix: "Check \(Self.claudePrivacy)").linked(Self.claudePrivacy))

        // Connections and history
        t.findings += connectors(state.dict("mcpServers") ?? [:], file: home(".claude.json"))
        let plugins = (s.dict("enabledPlugins") ?? [:]).filter { $0.value as? Bool == true }.keys.sorted()
        if !plugins.isEmpty { t.findings.append(Finding(.connections, .notice, short: plural(plugins.count, "plugin"), "\(plural(plugins.count, "plugin")) switched on", "\(list(plugins)). Plugins can add commands, hooks and connectors.", evidence: .setting, source: home.short(file)).tracked("plugins", plugins, "plugin")) }
        t.findings += browser("claude_code", "Claude Code")
        let st = Stored(home(".claude/projects")), keep = s["cleanupPeriodDays"] as? Int
        t.findings.append(Finding(.history, .notice, short: st.size, "\(st.size) of session history in plain text", "Includes your prompts and the files it read. Removed after \(keep ?? 30) days\(keep == nil ? " by default" : "").",
                                  evidence: .onDisk, source: "~/.claude/projects", fix: "Lower cleanupPeriodDays in ~/.claude/settings.json"))
        return t
    }

    func fileFinding(_ a: (Access, Access), trusted: Int, scope: String = "trusted") -> Finding {
        let extra = trusted > 0 ? "\(plural(trusted, "\(scope) folder")) listed below." : ""
        switch a {
        case (.auto, .auto): return Finding(.files, .high, short: "Can change any file", "Can read and change any file you can, without asking", extra, evidence: .observed).tracked("file-reach")
        case (.auto, _): return Finding(.files, .notice, short: "Can read any file", "Can read any file you can; asks before changing files outside the project", extra, evidence: .vendorDefault).tracked("file-reach")
        case (.reviewed, _): return Finding(.files, .notice, short: "AI-reviewed (Auto mode)", "An AI reviewer decides on files outside the project",
                                             "Claude Code is in auto mode. When it wants a file outside your project folders, a second AI model allows or blocks it, usually without asking you. Inside trusted folders it doesn't need approval.\(extra.isEmpty ? "" : " " + extra)", evidence: .setting).tracked("file-reach")
        default: return Finding(.files, .ok, short: "Project only", "Limited to project folders unless you approve more", extra, evidence: .vendorDefault)
        }
    }

    // MARK: Claude desktop

    func claudeDesktop() -> Tool {
        let bundle = app("Claude"), file = home("Library/Application Support/Claude/claude_desktop_config.json")
        let c = home.json(file) ?? [:], p = c.dict("preferences") ?? [:], live = bundle.map { running(inApp: $0) } ?? []
        // The browser's helper keeps running on its own after the app is closed.
        let open = live.contains { $0.path.hasSuffix("/MacOS/Claude") }
        var t = Tool(id: "claude-desktop", name: "Claude", vendor: "Anthropic", symbol: "macwindow", appPath: bundle, version: version(bundle),
                     presence: bundle != nil ? .installed : c.isEmpty ? .absent : .leftover, running: open)
        guard t.presence != .absent else { return t }
        t.folders = (p.strs("localAgentModeTrustedFolders") ?? []).map { folder($0, .auto, .unknown, "Folder you trusted in Cowork") }
        let servers = c.dict("mcpServers") ?? [:]
        for (_, v) in servers {
            guard let args = (v as? [String: Any])?.strs("args"), let i = args.firstIndex(where: { $0.contains("server-filesystem") }) else { continue }
            t.folders += args[(i + 1)...].map { folder($0, .ask, .ask, "Filesystem connector") }
        }
        t.findings.append(t.folders.isEmpty
            ? Finding(.files, .ok, short: "No folders allowed", "No folders listed in its settings", evidence: .setting, source: home.short(file))
            : Finding(.files, .notice, short: plural(t.folders.count, "folder") + " allowed", "\(plural(t.folders.count, "folder")) opened up in settings", list(t.folders.map { "\($0.path) (\($0.basis.lowercased()))" }), evidence: .setting, source: home.short(file)).tracked("opened-folders"))
        let all = p.bool("allowAllBrowserActions") == true
        t.findings.append(Finding(.approvals, all ? .high : .ok, short: all ? "Never asks" : "Asks first", all ? "Browser actions run without asking" : "Browser actions are not pre-approved", evidence: .setting, source: home.short(file)))
        t.findings.append(Finding(.telemetry, .unknown, short: "Unknown", "No documented local switch for usage data", "The settings file has no documented telemetry setting to read.", evidence: .unreadable))
        t.findings.append(Finding(.telemetry, .unknown, short: "", "Model training choice", Self.training, evidence: .online, fix: "Check \(Self.claudePrivacy)").linked(Self.claudePrivacy))
        t.findings += mac.findings(clients: ["com.anthropic.claudefordesktop"], app: "Claude", bundlePath: bundle)
        t.findings.append(environment(live, tool: "Claude"))
        t.findings += connectors(servers, file: file) + browser("anthropic.claude_browser", "Claude")
        return t
    }

    // MARK: ChatGPT and Codex

    /// The sessions a Codex process has loaded. One process can hold several, or none while it waits for work.
    func codexSessions(_ p: RunningProcess, sandbox: String?, approval: String?) -> [(sandbox: String?, approval: String?)] {
        guard (p.path as NSString).lastPathComponent == "codex" else { return [] }
        func flag(_ n: String) -> String? { p.flags.last { $0.hasPrefix(n + "=") }.map { String($0.dropFirst(n.count + 1)) } }
        let bypass = p.flags.contains("--dangerously-bypass-approvals-and-sandbox") || p.flags.contains("--yolo")
        let started = (sandbox: bypass ? "danger-full-access" : flag("--sandbox") ?? sandbox, approval: bypass ? "never" : flag("--ask-for-approval") ?? approval)
        if p.sessionLogs.isEmpty { return p.programs.contains("app-server") ? [] : [started] }
        return p.sessionLogs.map { log in Activity.codexLevel(log).map { ($0.sandbox, $0.approval) } ?? started }
    }

    func openAI() -> Tool {
        let bundle = app("ChatGPT", "Codex"), file = home(".codex/config.toml"), exe = cli("codex")
        let c = Toml(home.text(file) ?? "")
        let live = (bundle.map { running(inApp: $0) } ?? []) + running(program: "codex").filter { p in bundle.map { !p.path.hasPrefix($0) } ?? true }
        var t = Tool(id: "openai", name: "ChatGPT & Codex", vendor: "OpenAI", symbol: "bubble.left.and.text.bubble.right", appPath: bundle, version: version(bundle),
                     presence: bundle != nil || exe != nil ? .installed : home.exists(home(".codex")) ? .leftover : .absent, running: !live.isEmpty)
        guard t.presence != .absent else { return t }
        let act = Activity.codex(home, days: days, now: now)
        // As with Claude Code, running sessions decide, and the settings only when there are none.
        let configured = c.string("default_permissions") == ":danger-full-access" ? "danger-full-access" : c.string("sandbox_mode")
        let sessions = live.flatMap { codexSessions($0, sandbox: configured, approval: c.string("approval_policy")) }
        let full = sessions.filter { $0.sandbox == "danger-full-access" }.count
        let open = sessions.isEmpty ? configured == "danger-full-access" : full > 0
        let sandbox = sessions.isEmpty ? configured : sessions.contains { $0.sandbox == "workspace-write" } ? "workspace-write" : sessions[0].sandbox
        let source = sessions.isEmpty ? home.short(file) : "running process"
        let evidence: Evidence = !sessions.isEmpty ? .observed : configured == nil ? .vendorDefault : .setting
        if open {
            t.findings.append(Finding(.sandbox, .high, short: "Off", "Runs with the sandbox switched off",
                (full > 0 ? "\(plural(full, "running session has", "running sessions have")) full access now." : "Set as the default in your config.")
                + (full > 0 && configured != "danger-full-access" ? " Your config file doesn't set this, so it came from the app or command that started the session." : ""),
                evidence: evidence, source: source, fix: "Choose a more limited access level in the Codex composer, or run /permissions in the CLI").tracked("approval-mode"))
        } else {
            t.findings.append(Finding(.sandbox, .ok, short: "On", "Runs in a sandbox (\(sandbox ?? "default"))",
                sessions.isEmpty ? "No session is running now, so this is from your settings." : "No running session has full access.", evidence: evidence, source: source))
        }
        let policies = sessions.isEmpty ? [c.string("approval_policy")] : sessions.map(\.approval), asked: Evidence = sessions.isEmpty ? .setting : .observed
        if policies.contains("never") {
            t.findings.append(Finding(.approvals, .high, short: "Never asks", "Approval prompts are turned off", evidence: asked, source: source, fix: "Set approval_policy = \"on-request\""))
        } else if open {
            t.findings.append(Finding(.approvals, .notice, short: "Asks sometimes", "Approval prompts are on, but the sandbox is off", "With no sandbox to step outside of, it can do most things without asking.", evidence: asked, source: source))
        } else {
            t.findings.append(Finding(.approvals, .ok, short: "Asks first", "Asks before going outside its sandbox", "Commands that stay inside the sandbox can run without asking.", evidence: policies.contains { $0 != nil } ? asked : .vendorDefault, source: source))
        }
        let writeOut: Access = open ? .auto : .ask, writeIn: Access = open || sandbox != "read-only" ? .auto : .ask
        t.folders = [.init(path: Self.everything, read: .auto, write: writeOut, basis: open ? "Full access" : "Sandbox allows reading", exists: true)]
        t.folders += c.children(of: "projects").filter { c.string("projects", $0, "trust_level") == "trusted" }.sorted().map { folder($0, .auto, writeIn, Self.trusted) }
        if home.exists(file) { t.folderFile = home.short(file) }
        t.folderNote = "Even in its read-only and workspace sandboxes, Codex can normally read your whole disk. The sandbox limits writing and network access."
        t.recentUse = act.topFolders.prefix(8).map { .init(path: home.short($0.path), reads: $0.reads, writes: 0) }
        t.findings.append(fileFinding((.auto, writeOut), trusted: t.folders.dropFirst().filter(\.exists).count))
        if !open {
            let net = c.bool("sandbox_workspace_write", "network_access") == true
            t.findings.append(Finding(.sandbox, net ? .notice : .ok, short: net ? "On, with internet" : "On", net ? "Sandboxed commands can use the network" : "Sandboxed commands can't use the network", evidence: net ? .setting : .vendorDefault, source: home.short(file)))
        }

        t.findings.append(credentials(read: .auto, why: "Its sandbox blocks writes, not reads."))
        t.findings.append(environment(live, tool: "Codex"))
        let inherit = c.string("shell_environment_policy", "inherit") ?? "all"
        let filtered = c.bool("shell_environment_policy", "ignore_default_excludes") == false || inherit == "none" || inherit == "core"
        t.findings.append(Finding(.secrets, filtered ? .ok : .notice, short: "", filtered ? "Secret-looking variables are filtered from commands" : "Passes KEY, SECRET and TOKEN variables to commands",
                                  evidence: filtered ? .setting : .vendorDefault, source: home.short(file), fix: filtered ? nil : "Set ignore_default_excludes = false under [shell_environment_policy]"))

        let stats = c.bool("analytics", "enabled")
        t.findings.append(Finding(.telemetry, stats == false ? .ok : .notice, short: stats == false ? "Off" : "On", "Usage analytics: \(stats == false ? "off" : "on")",
                                  stats == false ? "" : "OpenAI describes this as anonymous usage and health data.", evidence: stats == nil ? .vendorDefault : .setting, source: home.short(file), fix: stats == false ? nil : "Add enabled = false under [analytics] in ~/.codex/config.toml"))
        let exporter = c.string("otel", "exporter") ?? (c.tables.contains { $0.starts(with: ["otel", "exporter"]) } ? "custom" : "none"), otel = exporter != "none"
        let prompts = c.bool("otel", "log_user_prompt") == true
        t.findings.append(Finding(.telemetry, otel ? (prompts ? .high : .notice) : .ok, short: otel ? (prompts ? "Sends prompts" : "On") : "Off", "OpenTelemetry export: \(otel ? "on" + (prompts ? ", including your prompts" : "") : "off")", evidence: otel ? .setting : .vendorDefault, source: home.short(file)).tracked("otel"))
        let fb = c.bool("feedback", "enabled")
        t.findings.append(Finding(.telemetry, .ok, short: "Off", "Feedback upload: \(fb == false ? "off" : "only when you send /feedback")", evidence: fb == nil ? .vendorDefault : .setting, source: home.short(file)))
        t.findings.append(Finding(.telemetry, .unknown, short: "", "Model training choice", Self.training, evidence: .online, fix: "Check Data Controls in ChatGPT settings"))

        t.findings += mac.findings(clients: ["com.openai."], app: "ChatGPT", bundlePath: bundle)
        let plugins = c.children(of: "plugins").filter { c.bool("plugins", $0, "enabled") == true }.map { $0.components(separatedBy: "@")[0] }
        let control = plugins.filter { $0.contains("computer-use") || $0 == "record-and-replay" }
        let helper = procs.contains { $0.path.contains("Codex Computer Use.app") }
        if !control.isEmpty || helper {
            t.findings.append(Finding(.system, helper ? .high : .notice, short: helper ? "Computer use live" : "Computer use on", helper ? "The computer use helper is running now" : "Computer use is switched on",
                                      "This feature lets it see and operate apps on your Mac, within the macOS permissions you granted.\(control.isEmpty ? "" : " Plugins: \(list(control)).")", evidence: helper ? .observed : .setting, source: home.short(file), fix: "Turn off computer use in ChatGPT settings").tracked("computer-use", control, "computer use plugin"))
        }
        let others = plugins.filter { !control.contains($0) }
        if !others.isEmpty { t.findings.append(Finding(.connections, .notice, short: plural(others.count, "plugin"), "\(plural(others.count, "plugin")) switched on", list(others, max: 20), evidence: .setting, source: home.short(file)).tracked("plugins", others, "plugin")) }
        var servers: [String: Any] = [:]
        for n in c.children(of: "mcp_servers") {
            var s: [String: Any] = [:]
            if c.bool("mcp_servers", n, "enabled") == false { s["enabled"] = false }
            for k in ["env", "http_headers"] {
                s[k] = Dictionary(c.entries.filter { $0.path.count == 4 && $0.path[0] == "mcp_servers" && $0.path[1] == n && $0.path[2] == k }.map { ($0.path[3], Toml.unquote($0.value) as Any) }, uniquingKeysWith: { $1 })
            }
            servers[n] = s
        }
        t.findings += connectors(servers, file: file) + browser("com.openai", "ChatGPT")
        let st = Stored(home(".codex/sessions"))
        t.findings.append(Finding(.history, .notice, short: st.size, "\(st.size) of session history in plain text", "Includes your prompts and command output.", evidence: .onDisk, source: "~/.codex/sessions"))
        return t
    }

    // MARK: Editors

    func editor(id: String, name: String, vendor: String, dir: String, bundle: String?) -> (Tool, [String: Any], String) {
        let file = home("Library/Application Support/\(dir)/User/settings.json"), s = home.json(file) ?? [:]
        let live = bundle.map { running(inApp: $0) } ?? []
        var t = Tool(id: id, name: name, vendor: vendor, symbol: "chevron.left.forwardslash.chevron.right", appPath: bundle, version: version(bundle),
                     presence: bundle != nil ? .installed : home.exists(file) ? .leftover : .absent, running: !live.isEmpty)
        guard t.presence != .absent else { return (t, s, file) }
        let auto = s.dict("chat.tools.terminal.autoApprove") ?? [:]
        let on = auto.filter { ($0.value as? Bool) == true || ($0.value as? [String: Any])?.bool("approve") == true }.keys
        let risky = on.filter { ["rm", "sed", "curl", "wget", "bash", "sh", "zsh", "python", "python3", "node", "chmod", "sudo", "ssh", "kill"].contains($0) }.sorted()
        if s.bool("chat.tools.global.autoApprove") == true {
            t.findings.append(Finding(.approvals, .high, short: "Never asks", "Chat tools run without asking", evidence: .setting, source: home.short(file), fix: "Remove chat.tools.global.autoApprove"))
        } else if !on.isEmpty {
            t.findings.append(Finding(.approvals, risky.isEmpty ? .notice : .high, short: "Asks sometimes",
                                      "\(plural(on.count, "terminal command")) pre-approved for chat", risky.isEmpty ? "" : "Includes \(list(risky)), which can delete or change files.", evidence: .setting, source: home.short(file), fix: "Trim chat.tools.terminal.autoApprove in settings.json").tracked("terminal-rules", risky, "risky command that runs without asking"))
        } else {
            t.findings.append(Finding(.approvals, .ok, short: "Asks first", "No commands pre-approved for chat", evidence: .vendorDefault, source: home.short(file)))
        }
        let level = s.str("telemetry.telemetryLevel") ?? (s.bool("telemetry.enableTelemetry") == false ? "off" : nil)
        t.findings.append(Finding(.telemetry, level == "off" ? .ok : .notice, short: level == "off" ? "Off" : "On", "Editor telemetry: \(level ?? "all")", level == "off" ? "" : "Extensions may collect their own data on top.",
                                  evidence: level == nil ? .vendorDefault : .setting, source: home.short(file), fix: level == "off" ? nil : "Set \"telemetry.telemetryLevel\": \"off\"").tracked("editor-telemetry"))
        t.findings.append(Finding(.files, .ok, short: "Project only", "Chat works in the folder you have open", "Shell commands you approve aren't limited to it.", evidence: .vendorDefault))
        t.findings.append(environment(live, tool: name))
        return (t, s, file)
    }

    func cursor() -> Tool {
        var (t, _, _) = editor(id: "cursor", name: "Cursor", vendor: "Anysphere", dir: "Cursor", bundle: app("Cursor"))
        guard t.presence != .absent else { return t }
        let raw = Self.stateValue(home("Library/Application Support/Cursor/User/globalStorage/state.vscdb"), "cursorai/donotchange/newPrivacyMode2")
        let mode = raw.flatMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any] }?.str("privacyMode")
        let safe = mode.map { $0.contains("NO_TRAINING") || $0.contains("NO_STORAGE") }
        t.findings.append(Finding(.telemetry, safe == true ? .ok : safe == nil ? .unknown : .notice, short: "",
                                  safe == true ? "Privacy mode: on" : safe == nil ? "Privacy mode couldn't be read" : "Privacy mode: off", mode.map { "Last saved as \($0)." } ?? "", evidence: mode == nil ? .unreadable : .setting, source: "Cursor state database", fix: safe == true ? nil : "Cursor Settings > General > Privacy Mode").tracked("privacy-mode"))
        if t.presence == .installed { t.findings += mac.findings(clients: ["com.todesktop.230313mzl4w4u92"], app: "Cursor", bundlePath: t.appPath) }
        let mcp = home(".cursor/mcp.json")
        t.findings += connectors(home.json(mcp)?.dict("mcpServers") ?? [:], file: mcp)
        return t
    }

    func vscode() -> Tool {
        var (t, _, _) = editor(id: "vscode", name: "VS Code & Copilot", vendor: "Microsoft", dir: "Code", bundle: app("Visual Studio Code"))
        guard t.presence != .absent else { return t }
        if t.presence == .installed { t.findings += mac.findings(clients: ["com.microsoft.VSCode"], app: "VS Code", bundlePath: t.appPath) }
        let mcp = home("Library/Application Support/Code/User/mcp.json")
        t.findings += connectors(home.json(mcp)?.dict("servers") ?? [:], file: mcp)
        return t
    }

    static func stateValue(_ db: String, _ key: String) -> String? {
        var h: OpaquePointer?, st: OpaquePointer?
        defer { sqlite3_finalize(st); sqlite3_close(h) }
        guard sqlite3_open_v2(db, &h, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              sqlite3_prepare_v2(h, "SELECT value FROM ItemTable WHERE key = ?", -1, &st, nil) == SQLITE_OK else { return nil }
        sqlite3_bind_text(st, 1, key, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        return sqlite3_step(st) == SQLITE_ROW ? sqlite3_column_text(st, 0).map { String(cString: $0) } : nil
    }

    // MARK: Command-line tools

    func copilotCLI() -> Tool {
        let file = home(".copilot/config.json"), c = home.json(file) ?? [:], live = running(program: "copilot")
        var t = Tool(id: "copilot-cli", name: "Copilot CLI", vendor: "GitHub", symbol: "terminal",
                     presence: cli("copilot") != nil ? .installed : home.exists(file) ? .leftover : .absent, running: !live.isEmpty)
        guard t.presence != .absent else { return t }
        let open = live.contains { $0.flags.contains("--allow-all-tools") || $0.flags.contains("--allow-all") || $0.flags.contains("--yolo") }
        t.findings.append(Finding(.approvals, open ? .high : .ok, short: open ? "Never asks" : "Asks first", open ? "A running session has all tools allowed" : "Asks before using tools", evidence: open ? .observed : .vendorDefault))
        t.folders = (c.strs("trustedFolders") ?? c.strs("trusted_folders") ?? []).map { folder($0, .auto, .ask, "Folder you trusted") }
        t.findings.append(fileFinding(open ? (.auto, .auto) : (.ask, .ask), trusted: t.folders.filter(\.exists).count))
        t.findings.append(Finding(.telemetry, .notice, short: "On", "Usage telemetry: on", "It can only be turned off per run, not in settings.", evidence: .vendorDefault, source: "docs.github.com", fix: "Start it with --disable-client-telemetry"))
        t.findings.append(credentials(read: open ? .auto : .ask, why: open ? "A running session has all tools allowed." : "Paths outside the current folder prompt first."))
        t.findings.append(environment(live, tool: "Copilot CLI"))
        let mcp = home(".copilot/mcp-config.json")
        t.findings += connectors(home.json(mcp)?.dict("mcpServers") ?? [:], file: mcp)
        return t
    }

    func gemini() -> Tool {
        let file = home(".gemini/settings.json"), s = home.json(file) ?? [:], live = running(program: "gemini")
        var t = Tool(id: "gemini-cli", name: "Gemini CLI", vendor: "Google", symbol: "terminal",
                     presence: cli("gemini") != nil ? .installed : home.exists(file) ? .leftover : .absent, running: !live.isEmpty)
        guard t.presence != .absent else { return t }
        let configured = s.dict("general")?.str("defaultApprovalMode"), flag = "--approval-mode="
        let modes = live.map { p in
            p.flags.contains("--yolo") || p.flags.contains("-y") ? "yolo" : p.flags.last { $0.hasPrefix(flag) }.map { String($0.dropFirst(flag.count)) } ?? configured ?? "default"
        }
        let open = modes.contains("yolo"), mode = modes.contains("auto_edit") ? "auto_edit" : modes.first ?? configured
        t.findings.append(Finding(.approvals, open ? .high : mode == "auto_edit" ? .notice : .ok, short: open ? "Never asks" : mode == "auto_edit" ? "Asks sometimes" : "Asks first",
                                  open ? "A running session approves everything" : "Approval mode: \(mode ?? "default")", evidence: !live.isEmpty ? .observed : mode == nil ? .vendorDefault : .setting, source: live.isEmpty ? home.short(file) : "running process"))
        t.folders = ((home.json(home(".gemini/trustedFolders.json")) ?? [:]).filter { ($0.value as? String)?.hasPrefix("TRUST") == true }).keys.sorted().map { folder($0, .auto, .ask, "Folder you trusted") }
        t.folders += (s.dict("context")?.strs("includeDirectories") ?? []).map { folder($0, .auto, .ask, "Extra folder in settings") }
        t.findings.append(fileFinding(open ? (.auto, .auto) : (.ask, .ask), trusted: t.folders.filter(\.exists).count))
        let stats = s.dict("privacy")?.bool("usageStatisticsEnabled")
        t.findings.append(Finding(.telemetry, stats == false ? .ok : .notice, short: stats == false ? "Off" : "On", "Usage statistics: \(stats == false ? "off" : "on")", evidence: stats == nil ? .vendorDefault : .setting, source: home.short(file),
                                  fix: stats == false ? nil : "Set privacy.usageStatisticsEnabled to false in ~/.gemini/settings.json"))
        let otel = setting("GEMINI_TELEMETRY_ENABLED", env: nil, file: file, live).map { Switches.on($0.value) } ?? s.dict("telemetry")?.bool("enabled") ?? false
        t.findings.append(Finding(.telemetry, otel ? .notice : .ok, short: otel ? "On" : "Off", "OpenTelemetry export: \(otel ? "on" : "off")", evidence: otel ? .setting : .vendorDefault, source: home.short(file)).tracked("otel"))
        t.findings.append(credentials(read: open ? .auto : .ask, why: open ? "A running session approves everything." : "Shell commands prompt first."))
        t.findings.append(environment(live, tool: "Gemini CLI"))
        if s.dict("security")?.dict("environmentVariableRedaction")?.bool("enabled") != true {
            t.findings.append(Finding(.secrets, .notice, short: "", "Doesn't hide secret variables from commands", evidence: .vendorDefault, source: home.short(file), fix: "Turn on security.environmentVariableRedaction.enabled"))
        }
        t.findings += connectors(s.dict("mcpServers") ?? [:], file: file)
        return t
    }

    // MARK: Apps that launch agents

    func inherited(_ launchers: [Tool]) -> Finding {
        let found = launchers.filter { $0.presence == .installed }
        guard mac.readable else {
            return Finding(.system, .unknown, short: "Via launcher", "Uses the macOS permissions of the app that starts it",
                           "Possible launchers here: \(list(found.map(\.name))). Check what you allowed them in System Settings > Privacy & Security.", evidence: .unreadable).tracked("inherited")
        }
        let with = found.compactMap { t -> (String, Level)? in
            let g = t.findings(in: .system).filter { $0.level >= .notice }
            return g.isEmpty ? nil : ("\(t.name) (\(list(g.map(\.short), max: 8)))", g[0].level)
        }
        return Finding(.system, with.map(\.1).max() ?? .ok, short: with.isEmpty ? "None granted" : "Via launcher", "Uses the macOS permissions of the app that starts it",
                       with.isEmpty ? "None of your terminals or editors hold any." : "\(list(with.map(\.0))).", evidence: .macOS).tracked("inherited")
    }

    /// macOS charges a command-line agent's screen, mic and folder use to the app that launched it.
    func hosts() -> [Tool] {
        let known: [(String, String, String)] = [("T3 Code (Beta)", "com.t3tools.", "T3 Tools"), ("T3 Code", "com.t3tools.", "T3 Tools"), ("Ghostty", "com.mitchellh.ghostty", "Ghostty"),
                     ("iTerm", "com.googlecode.iterm2", "iTerm2"), ("Warp", "dev.warp.", "Warp"), ("Terminal", "com.apple.Terminal", "Apple")]
        return known.compactMap { name, client, vendor in
            let bundle = name == "Terminal" ? "/System/Applications/Utilities/Terminal.app" : app(name)
            guard let bundle, home.exists(bundle) else { return nil }
            let live = running(inApp: bundle)
            var t = Tool(id: "host-" + client, name: name, vendor: vendor, symbol: "apple.terminal", appPath: bundle, version: version(bundle), presence: .installed, running: !live.isEmpty)
            t.findings = mac.findings(clients: [client], app: name, bundlePath: bundle)
            t.findings.append(environment(live, tool: name))
            if name.hasPrefix("T3") {
                let v = setting("T3CODE_TELEMETRY_ENABLED", env: nil, file: "", live)
                let off = v.map { !Switches.on($0.value) } ?? false
                t.findings.append(off ? Finding(.telemetry, .ok, short: "Off", "Telemetry switched off in your shell", v?.source == "running process" ? "The running app has this setting." : "It only applies if the app picks up your shell profile.", evidence: .setting, source: v?.source)
                                      : Finding(.telemetry, .unknown, short: "Unknown", "Telemetry setting not found", evidence: .unreadable))
            }
            t.folderNote = "Command-line agents started from \(name) share the macOS permissions listed here."
            return t
        }
    }
}
