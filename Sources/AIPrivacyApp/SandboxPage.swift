import PrivacyCore
import SwiftUI

extension SandboxSettings.Key {
    var title: String {
        switch self {
        case .enabled: "Use the sandbox"
        case .autoAllow: "Run sandboxed commands without asking"
        case .unsandboxed: "Allow retries outside the sandbox"
        case .required: "Don't start without the sandbox"
        case .allowWrite: "Folders commands can also change"
        case .denyWrite: "Never change"
        case .denyRead: "Never read"
        case .allowRead: "Read anyway"
        case .strictDomains: "Block every other website"
        case .allowedDomains: "Allowed websites"
        case .deniedDomains: "Blocked websites"
        case .hideCredentials: "Hide common sign-in files"
        case .hiddenVariables: "Hidden environment variables"
        case .excluded: "Commands that run outside the sandbox"
        case .localServers: "Allow local servers"
        case .newRepositories: "Allow new Git repositories"
        case .appleEvents: "Allow controlling other apps"
        case .sockets: "Allowed Unix sockets"
        case .allSockets: "Allow every Unix socket"
        case .machServices: "Allowed macOS services"
        case .trustService: "Allow the macOS certificate service"
        case .filesOpen: "Remove all file limits"
        }
    }
    var meaning: String {
        switch self {
        case .enabled: "Limits which files Claude Code's shell commands can change and which websites they can reach."
        case .autoAllow: "Skips most approval prompts for commands inside the sandbox. This doesn't apply in auto mode."
        case .unsandboxed: "When the sandbox blocks a command, Claude can ask to run it again without limits. Auto mode can approve that without asking you."
        case .required: "If the sandbox can't run, Claude Code stops instead of running commands without limits."
        case .allowWrite: "Commands can already change the project folder and a temp folder. Leave out folders that hold programs or shell startup files."
        case .denyWrite: "Files and folders commands can't change, even inside the project."
        case .denyRead: "Files and folders commands can't open. Claude's own Read tool still can."
        case .allowRead: "Exceptions to “Never read” and to the sign-in files hidden below."
        case .strictDomains: "Commands reach only the allowed websites. When off, your permission mode decides about the others."
        case .allowedDomains: "Commands can connect to these without asking, and can send them anything they can read. Use *.example.com for subdomains."
        case .deniedDomains: "Always blocked, even if also allowed above."
        case .hideCredentials: "Commands can't read places such as ~/.ssh and ~/.aws. Sign-ins for npm, GitHub and Docker stay readable."
        case .hiddenVariables: "Removed before a command starts, so it can't see their values. Enter only the names."
        case .excluded: "These have no sandbox limits. End with * to cover any arguments."
        case .localServers: "Commands can start a server on this Mac and connect to any that's running. Dev servers need this, but other devices may be able to reach them."
        case .newRepositories: "Commands can clone or create a repository in a new folder inside the project."
        case .appleEvents: "Commands can open apps and send them instructions, and those apps run without limits."
        case .sockets: "Some give broad access. The Docker socket, for example, lets commands control Docker."
        case .allSockets: "Includes the Docker socket, which can give control of this Mac."
        case .machServices: "Tools such as the iOS Simulator and Playwright need theirs listed."
        case .trustService: "Needed by tools such as gh and terraform behind a company proxy. It could be used to send data out."
        case .filesOpen: "Commands can read and change anything you can. Only websites stay limited."
        }
    }
    var example: String {
        switch self {
        case .allowWrite: "~/.cache/my-tool"
        case .denyWrite: "/usr/local/bin"
        case .denyRead: "~/.npmrc"
        case .allowRead: "~/.aws/config"
        case .allowedDomains: "*.npmjs.org"
        case .deniedDomains: "uploads.github.com"
        case .hiddenVariables: "GITHUB_TOKEN"
        case .excluded: "docker compose *"
        case .sockets: "~/.ssh-agent.sock"
        case .machServices: "com.apple.CoreSimulator.*"
        default: ""
        }
    }
}

/// Shows and edits Claude Code's shell sandbox for every project.
struct SandboxPage: View {
    @EnvironmentObject var store: Store
    let tool: Tool
    private static let sections: [(title: String, note: String?, keys: [SandboxSettings.Key])] = [
        ("Sandbox", nil, [.enabled, .autoAllow, .unsandboxed, .required]),
        ("Files", nil, [.allowWrite, .denyWrite, .denyRead, .allowRead]),
        ("Websites", nil, [.strictDomains, .allowedDomains, .deniedDomains]),
        ("Passwords and keys", nil, [.hideCredentials, .hiddenVariables]),
        ("Risky settings", "Each of these makes the sandbox weaker, some more than others. Use them only when a tool you need doesn't work.",
         [.excluded, .localServers, .newRepositories, .appleEvents, .sockets, .allSockets, .machServices, .trustService, .filesOpen]),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 40) {
            HStack(spacing: 14) {
                ToolIcon(tool: tool, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sandbox settings").font(.title.weight(.semibold))
                    Text("The sandbox limits what Claude Code's shell commands can reach. It doesn't cover Claude's own file tools, hooks or MCP servers.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                if let s = store.sandbox {
                    if !s.isOn(.enabled) { notice("The sandbox is off, so the other settings here do nothing yet.") }
                    ForEach(store.sandboxOverrides.filter { $0.on != s.isOn(.enabled) }, id: \.file) { o in
                        notice("\(o.file) turns the sandbox \(o.on ? "on" : "off") for that project.")
                    }
                    if !s.others.isEmpty { notice("Also set in the file, but not shown here: \(s.others.formatted(.list(type: .and)))") }
                }
                if let p = store.sandboxProblem { Text(p).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
                if let c = store.sandboxChanges.last {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle").foregroundStyle(.green).accessibilityHidden(true)
                        Text("Saved “\(c.key.title)”. Restart Claude Code sessions that are already running.")
                        Button("Undo") { store.undoSandboxChange() }.buttonStyle(.link)
                    }
                }
                fileBox
            }
            .font(.callout)
            if let s = store.sandbox {
                ForEach(Self.sections, id: \.title) { section in
                    VStack(alignment: .leading, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(section.title).font(.title2.weight(.semibold))
                            if let n = section.note { Text(n).font(.callout).foregroundStyle(.secondary) }
                        }
                        ForEach(section.keys, id: \.self) { k in
                            Divider()
                            if s.unreadable.contains(k) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(k.title).fontWeight(.medium)
                                    Text("Set in a way this page can't edit. Open the file to change it.").font(.callout).foregroundStyle(.secondary)
                                }
                            } else if k.entry != nil {
                                SandboxList(key: k, saved: s.list(k))
                            } else {
                                SandboxSwitch(key: k, on: s.isOn(k))
                            }
                        }
                    }
                }
            }
        }
        .padding(24)
        .frame(maxWidth: 860, alignment: .leading)
        .frame(maxWidth: .infinity)
        .onAppear { store.loadSandbox() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in store.loadSandbox() }
    }

    private func notice(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: Level.notice.symbol).foregroundStyle(Level.notice.color).accessibilityLabel("Worth knowing")
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var fileBox: some View {
        HStack(spacing: 12) {
            Text("Saved in \(Text(ClaudeSettings.file).font(.callout.monospaced())) for every project")
            Spacer(minLength: 12)
            if store.hasClaudeSettings {
                HStack(spacing: 12) {
                    Button("Show in Finder") { store.reveal(ClaudeSettings.file) }
                    if Store.vsCode != nil { Button("Show in VS Code") { store.showClaudeSettingInVSCode(["sandbox"]) } }
                }
                .fixedSize()
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}

struct SandboxLabel: View {
    let key: SandboxSettings.Key
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(key.title).fontWeight(.medium)
            Text(key.meaning).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .help("sandbox.\(key.rawValue)")
    }
}

struct SandboxSwitch: View {
    @EnvironmentObject var store: Store
    let key: SandboxSettings.Key
    let on: Bool

    var body: some View {
        HStack(spacing: 16) {
            SandboxLabel(key: key).accessibilityHidden(true)
            Spacer(minLength: 16)
            Toggle(key.title, isOn: .init(get: { on }, set: { store.setSandbox(key, .flag($0)) }))
                .toggleStyle(.switch).labelsHidden().accessibilityHint(key.meaning)
        }
    }
}

/// One input field for each entry. An edit is saved with Return or Save.
struct SandboxList: View {
    @EnvironmentObject var store: Store
    let key: SandboxSettings.Key
    let saved: [String]

    private struct Row: Identifiable {
        let id = UUID()
        /// Nil for a field that was just added.
        var saved: String?
        var text: String
        var cleaned: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    }
    @State private var rows: [Row]
    @FocusState private var focus: UUID?

    init(key: SandboxSettings.Key, saved: [String]) {
        self.key = key; self.saved = saved
        _rows = State(initialValue: saved.map { Row(saved: $0, text: $0) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SandboxLabel(key: key)
            ForEach($rows) { $row in
                let wrong = problem(row), edited = row.saved != row.text
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        TextField(key.title, text: $row.text, prompt: Text("For example: \(key.example)")).labelsHidden()
                            .textFieldStyle(.roundedBorder).font(.callout.monospaced()).autocorrectionDisabled()
                            .focused($focus, equals: row.id).onSubmit { save(row) }
                        if edited {
                            Button("Save") { save(row) }.disabled(row.cleaned.isEmpty || wrong != nil)
                            Button("Cancel") { cancel(row) }
                        } else {
                            Button("Remove", systemImage: "minus.circle") { remove(row) }.labelStyle(.iconOnly).buttonStyle(.borderless)
                                .help("Remove \(row.text)").accessibilityLabel("Remove \(row.text)")
                        }
                    }
                    if edited, let wrong { Text(wrong).font(.callout).foregroundStyle(.red) }
                }
                .controlSize(.small)
            }
            Button("Add", systemImage: "plus") {
                // Goes back to an empty field that's already there.
                if let empty = rows.first(where: { $0.saved == nil && $0.cleaned.isEmpty }) { focus = empty.id; return }
                let new = Row(saved: nil, text: "")
                rows.append(new)
                Task { focus = new.id }
            }
            .controlSize(.small).accessibilityLabel("Add to \(key.title)")
        }
        // The file changed some other way, such as Undo. Fields that aren't saved yet stay.
        .onChange(of: saved) {
            guard rows.compactMap(\.saved) != saved else { return }
            rows = saved.map { Row(saved: $0, text: $0) } + rows.filter { $0.saved == nil }
        }
    }

    private func problem(_ row: Row) -> String? {
        let s = row.cleaned
        guard !s.isEmpty else { return nil }
        return rows.contains { $0.id != row.id && $0.saved == s } ? "This is already in the list" : key.problem(with: s)
    }
    private func save(_ row: Row) {
        guard let i = rows.firstIndex(where: { $0.id == row.id }), !row.cleaned.isEmpty, problem(row) == nil else { return }
        var new = rows
        new[i].saved = row.cleaned; new[i].text = row.cleaned
        apply(new)
    }
    private func cancel(_ row: Row) {
        guard let i = rows.firstIndex(where: { $0.id == row.id }) else { return }
        if let s = row.saved { rows[i].text = s } else { rows.remove(at: i) }
    }
    private func remove(_ row: Row) { apply(rows.filter { $0.id != row.id }) }
    private func apply(_ new: [Row]) {
        let all = new.compactMap(\.saved)
        if store.setSandbox(key, all.isEmpty ? nil : .list(all)) { rows = new }
    }
}
