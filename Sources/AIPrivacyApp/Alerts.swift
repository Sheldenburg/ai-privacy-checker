import AppKit
import PrivacyCore
import ServiceManagement
import SwiftUI
import UserNotifications

@MainActor final class Store: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let interval: TimeInterval = 600

    @Published var report: Report?
    @Published var scanning = false
    @Published var selection: String? = "overview" { didSet { if selection != oldValue { instructions = nil; settingsPage = nil } } }
    enum SettingsPage { case autoMode, sandbox }
    /// The second page of Claude Code, for one part of its settings.
    @Published var settingsPage: SettingsPage?
    /// The second page of the selected tool, for its CLAUDE.md or similar.
    @Published var instructions: InstructionScope? { didSet { included = [] } }
    /// Files opened from that page because it includes them, such as AGENTS.md. The last one is showing.
    @Published var included: [String] = []
    /// Edits by file path.
    @Published var drafts: [String: Draft] = [:]
    @Published private(set) var watch: AccessWatch
    @Published private(set) var seenUntil: Date
    @Published private(set) var alertsOn = false
    @Published var problem: String?
    /// Goes up when the window should open, because only a view can open it.
    @Published var openRequests = 0

    private let home: Home, file: URL
    private var timer: Timer?

    init(home: Home = Home()) {
        self.home = home
        file = URL(fileURLWithPath: home("Library/Application Support/AI Privacy Checker/known-access.json"))
        watch = .load(file)
        seenUntil = UserDefaults.standard.object(forKey: "seenUntil") as? Date ?? .distantPast
        super.init()
    }

    var unseen: [AccessChange] { watch.history.filter { $0.date > seenUntil } }

    func markSeen() {
        guard let latest = watch.history.first?.date, latest > seenUntil else { return }
        seenUntil = latest
        UserDefaults.standard.set(latest, forKey: "seenUntil")
    }

    /// Starts watching. Notifications need a real app bundle, so snapshots never call this.
    func start() {
        guard timer == nil else { return }
        UNUserNotificationCenter.current().delegate = self
        Task { await refreshAlerts() }
        let t = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.scan() } }
        t.tolerance = 60
        RunLoop.main.add(t, forMode: .common)
        timer = t
        scan()
    }

    func showReport(_ page: String = "overview") {
        selection = page
        instructions = nil
        openRequests += 1
    }

    func scan() {
        guard !scanning else { return }
        scanning = true
        let home = home
        Task {
            let r = await Task.detached(priority: .utility) { Scanner(home: home).run() }.value
            apply(r)
            scanning = false
        }
    }

    func apply(_ r: Report) {
        report = r
        var w = watch
        let changes = w.update(with: r)
        watch = w
        do { try w.save(file); problem = nil } catch { problem = "Couldn't save the list of known access: \(error.localizedDescription)" }
        notify(changes.filter(\.urgent))
    }

    // MARK: Trusted folders

    /// Folders that stopped being trusted since the app opened, newest first. Each group was one click, so it has one undo.
    @Published private(set) var untrusted: [[String]] = []
    @Published private(set) var trustProblem: String?

    /// `paths` are as shown in the report, with ~ for the home folder.
    func stopTrusting(_ paths: [String]) { changeTrust(paths, false) }
    func undo(_ paths: [String]) { changeTrust(paths, true) }

    /// Checks again that each folder is gone, because one may have come back since the scan.
    func removeMissing(_ paths: [String]) { stopTrusting(paths.filter { !home.exists(home.expand($0)) }) }

    private func changeTrust(_ paths: [String], _ trusted: Bool) {
        guard !paths.isEmpty else { return }
        let home = home
        Task {
            do {
                try await Task.detached { try TrustFile(home).set(paths.map(home.expand), trusted: trusted) }.value
                trustProblem = nil
                untrusted.removeAll { $0 == paths }
                if !trusted { untrusted.insert(paths, at: 0) }
                scan()
            } catch { trustProblem = error.localizedDescription }
        }
    }

    func short(_ path: String) -> String { home.short(path) }
    func instructionFiles(_ tool: Tool, _ scope: InstructionScope) -> [InstructionFile] {
        switch scope {
        case .global: Instructions.global(for: tool.id, home: home)
        case .project(let folder): Instructions.project(folder, for: tool.id, home: home)
        }
    }
    /// Text is loaded before the page changes, so a page never appears without it.
    func openInstructions(_ scope: InstructionScope, _ tool: Tool) {
        if let f = instructionFiles(tool, scope).first { try? loadDraft(f.path) }
        instructions = scope
    }
    func openIncluded(_ path: String) {
        try? loadDraft(path)
        included.append(path)
    }
    /// Reads a file, keeping an unsaved edit unless `fresh`. The page shows the error if this fails.
    func loadDraft(_ path: String, fresh: Bool = false) throws {
        guard fresh || drafts[path]?.dirty != true else { return }
        do {
            let text = try Instructions.read(path)
            drafts[path] = Draft(text: text ?? "", original: text)
        } catch { drafts[path] = nil; throw error }
    }
    func instructionFile(_ path: String) -> InstructionFile { Instructions.file(path, home: home) }
    /// Leaves out files already open on the way here, which can include each other.
    func includes(in text: String, at path: String, _ tool: Tool) -> [String] {
        Instructions.included(in: text, at: path, for: tool.id, home: home).filter { !included.contains($0) }
    }
    func projectFileName(_ folder: String, _ tool: Tool) -> String? {
        var h = home; h.fullDisk = report?.canReadMacPermissions ?? false
        return Instructions.projectFileName(folder, for: tool.id, home: h)
    }

    /// The audit runs where the instructions apply: the project, or the home folder for the ones that cover every project.
    func auditCommand(_ path: String, _ scope: InstructionScope) -> String? {
        switch scope {
        case .global: Audit.command(for: path, in: home.path)
        case .project(let folder): Audit.command(for: path, in: home.expand(folder))
        }
    }
    /// Opens the command in the app that handles .command files, which is Terminal unless someone changed it.
    func runInTerminal(_ command: String) throws {
        let script = FileManager.default.temporaryDirectory.appendingPathComponent("claude-audit-\(UUID().uuidString).command")
        guard FileManager.default.createFile(atPath: script.path, contents: Data(Audit.script(command).utf8), attributes: [.posixPermissions: 0o700]) else { throw CocoaError(.fileWriteUnknown) }
        guard NSWorkspace.shared.open(script) else { try? FileManager.default.removeItem(at: script); throw CocoaError(.fileNoSuchFile) }
    }

    func reveal(_ path: String) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: home.expand(path))]) }
    func open(_ path: String) {
        let file = URL(fileURLWithPath: home.expand(path)), ws = NSWorkspace.shared
        if ws.urlForApplication(toOpen: file) != nil, ws.open(file) { return }
        ws.open([file], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"), configuration: NSWorkspace.OpenConfiguration())
    }

    /// VS Code's own command-line tool, which can open a file at a line. Nil when VS Code isn't installed.
    static let vsCode: URL? = ["com.microsoft.VSCode", "com.microsoft.VSCodeInsiders"].lazy
        .compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)?.appendingPathComponent("Contents/Resources/app/bin/code") }
        .first { FileManager.default.isExecutableFile(atPath: $0.path) }

    /// Opens a settings file in VS Code, at the line for `folder` or where the folder list starts.
    func showInVSCode(_ path: String, folder: String? = nil) {
        openInVSCode(path, line: SettingsLine.find(home.expand(path), folder: folder.map(home.expand)))
    }
    private func openInVSCode(_ path: String, line: Int?) {
        guard let tool = Self.vsCode else { return }
        let file = home.expand(path), line = line ?? 1
        let p = Process()
        p.executableURL = tool
        p.arguments = ["--goto", "\(file):\(line)"]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        do { try p.run(); trustProblem = nil } catch { trustProblem = "Couldn't open VS Code: \(error.localizedDescription)" }
    }

    // MARK: Auto mode

    /// No list means the deny rules.
    struct RuleChange { var list: AutoModeRules.List?, before: [String]?, after: [String]? }
    @Published private(set) var autoRules: AutoModeRules?
    /// Nil when the file can't be read. Empty when it has none.
    @Published private(set) var denyRules: [String]?
    /// The list as the file has it, which may be missing.
    private var denyOnDisk: [String]?
    @Published private(set) var builtInRules: AutoModeRules?
    @Published private(set) var loadingBuiltIn = false
    @Published private(set) var autoProblem: String?
    @Published private(set) var ignoredAutoMode: [String] = []
    /// Newest last.
    @Published private(set) var ruleChanges: [RuleChange] = []

    private var trustedProjects: (folders: [String], home: Home) {
        var h = home; h.fullDisk = report?.canReadMacPermissions ?? false
        return (report?.tools.first { $0.id == "claude-code" }?.folders.filter { $0.exists && $0.basis == Scanner.trusted }.map(\.path) ?? [], h)
    }
    func loadAutoRules() {
        do { autoRules = try AutoModeRules.load(home); autoProblem = nil } catch { autoRules = nil; autoProblem = error.localizedDescription }
        do { denyOnDisk = try DenyRules.load(home); denyRules = denyOnDisk ?? [] } catch { denyRules = nil; autoProblem = error.localizedDescription }
        let (folders, h) = trustedProjects
        ignoredAutoMode = AutoModeRules.ignored(in: folders, home: h)
    }
    @discardableResult func setRules(_ list: AutoModeRules.List, _ after: [String]?) -> Bool {
        change(list, from: autoRules?.lists[list], to: after)
    }
    @discardableResult func setDenyRules(_ after: [String]) -> Bool { change(nil, from: denyOnDisk, to: after.isEmpty ? nil : after) }
    private func change(_ list: AutoModeRules.List?, from before: [String]?, to after: [String]?) -> Bool {
        guard before != after else { return true }
        guard write(list, after, replacing: before) else { return false }
        ruleChanges.append(.init(list: list, before: before, after: after))
        return true
    }
    func undoRuleChange() {
        guard let c = ruleChanges.last else { return }
        // If the rules changed elsewhere, going back would throw that away.
        if write(c.list, c.before, replacing: c.after) { ruleChanges.removeLast() } else { ruleChanges = [] }
    }
    private func write(_ list: AutoModeRules.List?, _ new: [String]?, replacing old: [String]?) -> Bool {
        do {
            if let list { try AutoModeRules.save(list, new, replacing: old, home: home) } else { try DenyRules.save(new, replacing: old, home: home) }
            loadAutoRules(); scan()
            return true
        } catch { loadAutoRules(); autoProblem = error.localizedDescription; return false }
    }
    func loadBuiltInRules() {
        guard builtInRules == nil, !loadingBuiltIn else { return }
        loadingBuiltIn = true
        let home = home
        Task {
            builtInRules = await Task.detached { AutoModeRules.builtIn(home) }.value
            loadingBuiltIn = false
        }
    }
    func showClaudeSettingInVSCode(_ paths: [String]...) { openInVSCode(ClaudeSettings.file, line: SettingsLine.claudeSetting(paths, in: home.expand(ClaudeSettings.file))) }
    var hasClaudeSettings: Bool { home.exists(home.expand(ClaudeSettings.file)) }

    // MARK: Sandbox

    struct SandboxChange { var key: SandboxSettings.Key, before: SandboxSettings.Value?, after: SandboxSettings.Value? }
    @Published private(set) var sandbox: SandboxSettings?
    @Published private(set) var sandboxProblem: String?
    @Published private(set) var sandboxOverrides: [SandboxSettings.Override] = []
    /// Newest last.
    @Published private(set) var sandboxChanges: [SandboxChange] = []

    func loadSandbox() {
        do { sandbox = try SandboxSettings.load(home); sandboxProblem = nil } catch { sandbox = nil; sandboxProblem = error.localizedDescription }
        let (folders, h) = trustedProjects
        sandboxOverrides = SandboxSettings.overrides(in: folders, home: h)
    }
    @discardableResult func setSandbox(_ key: SandboxSettings.Key, _ after: SandboxSettings.Value?) -> Bool {
        let before = sandbox?.values[key]
        guard before != after else { return true }
        guard write(key, after, replacing: before) else { return false }
        sandboxChanges.append(.init(key: key, before: before, after: after))
        return true
    }
    func undoSandboxChange() {
        guard let c = sandboxChanges.last else { return }
        // If the setting changed elsewhere, going back would throw that away.
        if write(c.key, c.before, replacing: c.after) { sandboxChanges.removeLast() } else { sandboxChanges = [] }
    }
    private func write(_ key: SandboxSettings.Key, _ new: SandboxSettings.Value?, replacing old: SandboxSettings.Value?) -> Bool {
        do {
            try SandboxSettings.save(key, new, replacing: old, home: home)
            loadSandbox(); scan()
            return true
        } catch { loadSandbox(); sandboxProblem = error.localizedDescription; return false }
    }

    // MARK: Notifications

    func refreshAlerts() async {
        let s = await UNUserNotificationCenter.current().notificationSettings()
        alertsOn = s.authorizationStatus == .authorized && !UserDefaults.standard.bool(forKey: "alertsMuted")
    }

    func setAlerts(_ on: Bool) {
        UserDefaults.standard.set(!on, forKey: "alertsMuted")
        Task {
            if on {
                let ok = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
                if !ok, let u = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                    problem = "Notifications are blocked for this app. Allow them in System Settings, then turn this on again."
                    NSWorkspace.shared.open(u)
                }
            }
            await refreshAlerts()
        }
    }

    private func notify(_ changes: [AccessChange]) {
        guard alertsOn, !changes.isEmpty else { return }
        for (tool, list) in Dictionary(grouping: changes, by: \.tool) {
            let c = UNMutableNotificationContent()
            c.title = "\(tool) has new access"
            c.body = list.prefix(3).map(\.text).joined(separator: "\n") + (list.count > 3 ? "\nand \(list.count - 3) more" : "")
            c.sound = list.contains { $0.level == .high } ? .default : nil
            UNUserNotificationCenter.current().add(.init(identifier: UUID().uuidString, content: c, trigger: nil))
        }
    }

    nonisolated func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse) async {
        await MainActor.run { showReport("changes") }
    }
    nonisolated func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .list, .sound] }

    // MARK: Open at login

    var opensAtLogin: Bool { SMAppService.mainApp.status == .enabled }
    func setLogin(_ on: Bool) {
        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }; problem = nil }
        catch { problem = "Couldn't change Open at login: \(error.localizedDescription)" }
        objectWillChange.send()
    }
}

struct Changes: View {
    @EnvironmentObject var store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 4) {
                Text("New access").font(.title2.weight(.semibold))
                Text("Checked every 10 minutes while this app is open. Losing access isn't listed.").foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Notify me when a tool gains access", isOn: .init(get: { store.alertsOn }, set: store.setAlerts))
                Toggle("Open at login", isOn: .init(get: { store.opensAtLogin }, set: store.setLogin))
                if let p = store.problem { Text(p).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            }
            if store.watch.history.isEmpty {
                Text("Nothing new yet. What your tools can reach today is the starting point.").foregroundStyle(.secondary)
            } else {
                let days = Dictionary(grouping: store.watch.history) { Calendar.current.startOfDay(for: $0.date) }
                ForEach(days.keys.sorted(by: >), id: \.self) { d in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(d.formatted(date: .complete, time: .omitted)).font(.headline)
                        ForEach(days[d]!) { ChangeRow(change: $0) }
                    }
                }
            }
        }
        .padding(24)
        .frame(maxWidth: 860, alignment: .leading)
        .textSelection(.enabled)
    }
}

struct ChangeRow: View {
    let change: AccessChange
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: change.level.symbol).foregroundStyle(change.level.color).frame(width: 18).accessibilityLabel(change.level.label)
            VStack(alignment: .leading, spacing: 2) {
                Text(change.tool)
                Text(change.text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 16)
            Text(change.date.formatted(date: .omitted, time: .shortened)).font(.caption).foregroundStyle(.secondary)
        }
    }
}
