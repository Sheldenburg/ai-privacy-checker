import PrivacyCore
import SwiftUI

struct ReportWindow: View {
    @EnvironmentObject var store: Store
    @AppStorage(Appearance.key) private var appearance = Appearance.system
    @AppStorage(Zoom.key) private var zoom = 1.0

    var body: some View {
        NavigationSplitView {
            List(selection: $store.selection) {
                Group {
                    Label("Overview", systemImage: "square.grid.2x2").tag("overview")
                    Label("Mac permissions", systemImage: "hand.raised").tag("permissions")
                    Label("New access", systemImage: "bell").badge(store.unseen.count).tag("changes")
                }
                .font(.system(size: 13 * zoom))
                if let r = store.report {
                    Section { ForEach(r.installed) { row($0) } } header: { header("On this Mac") }
                    let old = r.tools.filter { $0.presence == .leftover }
                    if !old.isEmpty { Section { ForEach(old) { row($0) } } header: { header("Settings left behind") } }
                }
            }
            .environment(\.defaultMinListRowHeight, 28 * zoom)
            .safeAreaInset(edge: .bottom) {
                Picker("Appearance", selection: $appearance) {
                    ForEach(Appearance.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().controlSize(.small)
                .padding(12)
                .help("Light or dark mode. System follows your Mac.")
                .onChange(of: appearance) { appearance.apply() }
            }
            .navigationSplitViewColumnWidth(min: 200 * max(zoom, 1), ideal: 220 * max(zoom, 1))
        } detail: {
            // The report stays underneath, so going back lands on the same row.
            ZStack {
                let page = store.instructions.flatMap { scope in store.report?.tools.first { $0.id == store.selection }.map { (tool: $0, scope: scope) } }
                let settings = store.settingsPage.flatMap { page in store.report?.tools.first { $0.id == "claude-code" }.map { (tool: $0, page: page) } }
                let covered = page != nil || settings != nil
                ScrollView {
                    Group {
                        if store.selection == "changes" {
                            Changes().onDisappear { store.markSeen() }
                        } else if let r = store.report {
                            if store.selection == "permissions" { MacPermissionsPage(report: r) }
                            else if let t = r.tools.first(where: { $0.id == store.selection }) { ToolDetail(tool: t, days: r.logDays) { store.selection = "permissions" }.id(t.id) }
                            else { Overview(report: r) { store.selection = $0 } }
                        } else {
                            ProgressView("Checking your AI tools…").frame(maxWidth: .infinity).padding(80)
                        }
                    }
                    .zoomed(zoom)
                }
                .opacity(covered ? 0 : 1).disabled(covered).accessibilityHidden(covered)
                if let settings {
                    ScrollView {
                        Group { if settings.page == .autoMode { AutoModePage(tool: settings.tool) } else { SandboxPage(tool: settings.tool) } }.zoomed(zoom)
                    }
                }
                if let page { InstructionsPage(tool: page.tool, scope: page.scope).zoomed(zoom).id(page.scope) }
            }
        }
        .toolbar {
            if (store.selection ?? "overview") != "overview" {
                ToolbarItem(placement: .navigation) {
                    let back = !store.included.isEmpty ? "Back to the file that includes this one" : store.instructions != nil || store.settingsPage != nil ? "Back to report" : "Back to overview"
                    Button(back, systemImage: "chevron.left") {
                        if !store.included.isEmpty { store.included.removeLast() } else if store.instructions != nil { store.instructions = nil } else if store.settingsPage != nil { store.settingsPage = nil } else { store.selection = "overview" }
                    }
                    .keyboardShortcut("[", modifiers: .command)
                    .help(back)
                }
            }
            ToolbarItemGroup {
                if store.scanning { ProgressView().controlSize(.small) }
                Button("Scan again", systemImage: "arrow.clockwise") { store.scan() }.disabled(store.scanning)
            }
        }
    }

    private func header(_ title: String) -> some View { Text(title).font(.system(size: 11 * zoom, weight: .semibold)) }

    private func row(_ t: Tool) -> some View {
        HStack(spacing: 8) {
            ToolIcon(tool: t, size: 18 * zoom)
            Text(t.name).font(.system(size: 13 * zoom))
            Spacer()
            if t.highCount > 0 { Text("\(t.highCount)").font(.system(size: 10 * zoom).monospacedDigit()).foregroundStyle(.red).accessibilityLabel("\(t.highCount) wide open") }
        }
        .tag(t.id)
    }
}

// MARK: Overview

struct Overview: View {
    let report: Report
    let select: (String) -> Void
    @State private var hovered: String?
    private let columns: [PrivacyCore.Category] = [.files, .approvals, .sandbox, .telemetry, .secrets, .connections]

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text(report.headline).zoomFont(.title2, .semibold).fixedSize(horizontal: false, vertical: true)
                Text("Based on settings, running apps and the last \(report.logDays) days of session logs. Scanned \(report.scannedAt.formatted(date: .omitted, time: .shortened)).")
                    .foregroundStyle(.secondary)
            }
            if !report.canReadMacPermissions { PermissionsBanner { select("permissions") } }
            // No gaps between cells, so a click anywhere along the row counts.
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    Text("Tool").padding(.leading, 8)
                    ForEach(columns, id: \.self) { Text($0.short) }
                    Text("")
                }
                .zoomFont(.caption, .medium).foregroundStyle(.secondary).padding(.bottom, 8)
                ForEach(report.installed) { t in
                    Divider()
                    GridRow {
                        RowCell(id: t.id, hovered: $hovered, select: select) {
                            HStack(spacing: 8) { ToolIcon(tool: t, size: 20); Text(t.name).fontWeight(.medium).multilineTextAlignment(.leading) }.padding(.leading, 8)
                        }
                        ForEach(columns, id: \.self) { c in
                            RowCell(id: t.id, hovered: $hovered, select: select) { Cell(finding: t.status(c)) }
                                .help(t.status(c).map { $0.detail.isEmpty ? $0.title : "\($0.title)\n\n\($0.detail)" } ?? "Doesn't apply to this app")
                        }
                        RowCell(id: t.id, hovered: $hovered, select: select, fills: false) {
                            Image(systemName: "chevron.right").zoomFont(.caption).foregroundStyle(.tertiary)
                        }
                        .accessibilityHidden(true)
                    }
                }
            }
            HStack(spacing: 16) {
                ForEach([Level.high, .notice, .ok, .unknown], id: \.self) { l in
                    Label { Text(l.label) } icon: { Image(systemName: l.symbol).foregroundStyle(l.color) }
                }
                Spacer()
                Text("Point at a status to see what it means.")
            }
            .zoomFont(.caption).foregroundStyle(.secondary)
            Text("Telemetry covers usage data only. Whether your chats train AI models is usually set in your online account. Open a tool to see where to check.")
                .zoomFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(24)
        .zoomFrame(maxWidth: 1100)
    }
}

/// One cell of a clickable table row. It fills its space, so the cells join up into a single target and highlight.
struct RowCell<Content: View>: View {
    let id: String
    @Binding var hovered: String?
    let select: (String) -> Void
    var fills = true
    @ViewBuilder let content: Content

    var body: some View {
        Button { select(id) } label: {
            content
                .padding(.vertical, 10).padding(.trailing, fills ? 14 : 8)
                .frame(maxWidth: fills ? .infinity : nil, maxHeight: .infinity, alignment: .leading)
                .background(hovered == id ? Color.primary.opacity(0.06) : .clear)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hovered = id } else if hovered == id { hovered = nil }
        }
    }
}

struct Cell: View {
    let finding: Finding?
    var body: some View {
        if let f = finding {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Image(systemName: f.level.symbol).foregroundStyle(f.level.color).zoomFont(.caption)
                Text(f.short).zoomFont(.callout).foregroundStyle(f.level == .high ? .primary : .secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(f.category.short): \(f.title). \(f.level.label)")
        } else {
            Text("–").foregroundStyle(.tertiary).accessibilityLabel("Doesn't apply to this app")
        }
    }
}

struct PermissionsBanner: View {
    let open: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "hand.raised").zoomFont(.title3).foregroundStyle(.secondary).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Check screen, mic and folder permissions yourself").fontWeight(.medium)
                Text("Only System Settings shows what you allowed. We'll take you to each page and tell you which AI tools to look for.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Button("Check permissions", action: open)
        }
        .padding(14)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: Mac permissions

struct MacPermissionsPage: View {
    let report: Report

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Mac permissions").zoomFont(.title2, .semibold)
                Text("Open each page and look for the tools listed. If one is switched on and you don't need it, switch it off there.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(MacPane.all) { p in
                    let apps = p.candidates(report.tools)
                    if !apps.isEmpty { Divider(); PaneRow(pane: p, apps: apps) }
                }
            }
            Text("Command-line tools often use the permissions of the app you start them from, so check your terminal too. They can also have their own entry, usually in lower case with a plain icon, such as “claude” or “codex”. A tool listed here could ask for the permission. It doesn't mean you allowed it.")
                .zoomFont(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(24)
        .zoomFrame(maxWidth: 860)
    }
}

struct PaneRow: View {
    let pane: MacPane
    let apps: [Tool]
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: pane.symbol).zoomFont(.title3).foregroundStyle(.secondary).zoomFrame(width: 26).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(pane.title).fontWeight(.medium)
                Text(pane.meaning).zoomFont(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .top, spacing: 6) {
                    HStack(spacing: 3) { ForEach(apps) { ToolIcon(tool: $0, size: 18) } }
                    Text("Look for \(apps.map { $0.id == "claude-code" ? "Claude Code (listed as “claude”)" : $0.name }.formatted(.list(type: .or)))").zoomFont(.callout).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 3)
            }
            Spacer(minLength: 16)
            Button("Open") { NSWorkspace.shared.open(pane.url) }.accessibilityLabel("Open \(pane.title) in System Settings")
        }
        .padding(.vertical, 12)
    }
}

// MARK: One tool

struct ToolDetail: View {
    @EnvironmentObject var store: Store
    let tool: Tool
    let days: Int
    var checkPermissions: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            HStack(spacing: 14) {
                ToolIcon(tool: tool, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(tool.name).zoomFont(.title2, .semibold)
                    Text([tool.vendor, tool.version.map { "Version \($0)" }, tool.presence == .leftover ? "Not installed, settings left behind" : tool.running ? "Running now" : "Not running"]
                        .compactMap { $0 }.joined(separator: " · ")).foregroundStyle(.secondary)
                }
                if let name = Instructions.fileName(for: tool.id) {
                    Spacer(minLength: 12)
                    Button("Check \(name.lowercased())") { store.openInstructions(.global, tool) }
                        .help("Read and edit the instructions this tool follows in every project")
                }
            }
            ForEach(Category.allCases, id: \.self) { c in
                let items = tool.findings(in: c)
                if !items.isEmpty || (c == .files && !tool.folders.isEmpty) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(c.title).zoomFont(.headline)
                        ForEach(items) { FindingRow(finding: $0) }
                        if c == .system && items.contains(where: { $0.evidence == .unreadable }) {
                            Button("Check permissions", action: checkPermissions).zoomIndent(28)
                        }
                        if c == .approvals && tool.id == "claude-code" {
                            Button("Auto mode rules") { store.settingsPage = .autoMode }.zoomIndent(28)
                                .help("See and change what auto mode blocks and allows")
                        }
                        if c == .sandbox && tool.id == "claude-code" {
                            Button("Sandbox settings") { store.settingsPage = .sandbox }.zoomIndent(28)
                                .help("Turn the sandbox on or off and choose what commands can reach")
                        }
                        if c == .files { Folders(tool: tool, days: days) }
                    }
                }
            }
        }
        .padding(24)
        .zoomFrame(maxWidth: 860)
        .textSelection(.enabled)
    }
}

struct FindingRow: View {
    let finding: Finding
    @State private var copied = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: finding.level.symbol).foregroundStyle(finding.level.color).zoomFrame(width: 18).accessibilityLabel(finding.level.label)
            VStack(alignment: .leading, spacing: 3) {
                Text(finding.title)
                if !finding.detail.isEmpty { Text(finding.detail).zoomFont(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                if finding.link == nil, let fix = finding.fix {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("What to do: \(fix)").zoomFont(.callout).fixedSize(horizontal: false, vertical: true)
                        Button(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") {
                            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(fix, forType: .string); copied = true
                        }
                        .labelStyle(.iconOnly).buttonStyle(.borderless).zoomFont(.caption).help("Copy these steps")
                    }
                }
            }
            Spacer(minLength: 16)
            if let link = finding.link {
                Button("Check your setting", systemImage: "arrow.up.right.square") { NSWorkspace.shared.open(link) }
                    .zoomControls(small: true).fixedSize().help(link.absoluteString)
            } else if finding.evidence != .online {
                Text(finding.evidence.label).zoomFont(.caption).foregroundStyle(.secondary).help(finding.source ?? finding.evidence.label)
            }
        }
    }
}

struct Folders: View {
    @EnvironmentObject var store: Store
    let tool: Tool
    let days: Int
    @State private var showAll = false
    @State private var showGone = false
    @State private var confirming = false

    private var editable: Bool { tool.id == "claude-code" }

    var body: some View {
        let live = tool.folders.filter(\.exists), gone = tool.folders.filter { !$0.exists }
        VStack(alignment: .leading, spacing: 10) {
            if let f = tool.folderFile { FolderFile(path: f, editable: editable) }
            if editable { TrustStatus(tool: tool) } else if let p = store.trustProblem { Text(p).zoomFont(.callout).foregroundStyle(.red) }
            if !live.isEmpty {
                table(showAll ? live : Array(live.prefix(8)))
                if live.count > 8 { Button(showAll ? "Show fewer" : "Show \(live.count - 8) more") { showAll.toggle() }.buttonStyle(.link) }
            }
            if !gone.isEmpty {
                Text("\(gone.count) more trusted folder\(gone.count == 1 ? " no longer exists" : "s no longer exist"). A new folder at the same path would be trusted straight away.").zoomFont(.callout).foregroundStyle(.secondary)
                if editable {
                    HStack(spacing: 14) {
                        Button(showGone ? "Hide missing folders" : "Show missing folders") { showGone.toggle() }.buttonStyle(.link)
                        Button("Remove all missing…") { showGone = true; confirming = true }.zoomControls(small: true)
                            .confirmationDialog("Remove \(gone.count) missing folder\(gone.count == 1 ? "" : "s") from the trusted list?", isPresented: $confirming) {
                                Button("Remove all missing") { store.removeMissing(gone.map(\.path)) }
                            } message: {
                                Text("They're already gone from this Mac, so nothing is deleted. Claude Code will ask before trusting a new folder at any of these paths."
                                    + (gone.contains { $0.path.hasPrefix("/Volumes/") } ? " Some are on a drive that may just be disconnected." : ""))
                            }
                    }
                    if showGone { table(gone) }
                }
            }
            if let n = tool.folderNote { Text(n).zoomFont(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            if !tool.recentUse.isEmpty {
                let counts = tool.id == "claude-code"
                Text(counts ? "Files it opened in the last \(days) days" : "Folders it worked in during the last \(days) days").zoomFont(.subheadline, .medium).padding(.top, 6)
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 5) {
                    ForEach(tool.recentUse) { u in
                        GridRow {
                            Text(u.path).lineLimit(1).truncationMode(.middle).help(u.path).frame(maxWidth: .infinity, alignment: .leading)
                            Text(counts ? "\(u.reads) read" : "\(u.reads) turn\(u.reads == 1 ? "" : "s")").monospacedDigit().foregroundStyle(.secondary)
                            if counts { Text("\(u.writes) changed").monospacedDigit().foregroundStyle(.secondary) }
                        }
                    }
                }
                .zoomFont(.callout)
                if counts { Text("Counts its file tools only. Files touched by shell commands aren't included.").zoomFont(.caption).foregroundStyle(.secondary) }
            }
        }
        .zoomIndent(28)
    }

    private var hasActions: Bool { editable || (tool.folderFile != nil && Store.vsCode != nil) || Instructions.fileName(for: tool.id) != nil }

    private func actions(_ f: FolderAccess) -> some View {
        HStack(spacing: 8) {
            if f.exists, let name = store.projectFileName(f.path, tool) {
                Button(name.lowercased()) { store.openInstructions(.project(f.path), tool) }
                    .zoomControls(small: true)
                    .help("Read and edit this project's instructions")
                    .accessibilityLabel("Check \(name) in \(f.path)")
            }
            if let file = tool.folderFile, Store.vsCode != nil {
                Button("Show line in VS Code", systemImage: "chevron.left.forwardslash.chevron.right") { store.showInVSCode(file, folder: f.path) }
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
                    .help("Show this folder's line in VS Code")
                    .accessibilityLabel("Show the line for \(f.path) in VS Code")
            }
            if editable {
                Button("Stop trusting") { store.stopTrusting([f.path]) }
                    .zoomControls(small: true).disabled(store.untrusted.joined().contains(f.path))
                    .help("Only changes Claude Code's setting. The folder isn't deleted.")
                    .accessibilityLabel("Stop trusting \(f.path)")
            }
        }
        .fixedSize()
        .gridColumnAlignment(.trailing)
    }

    private func table(_ rows: [FolderAccess]) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 7) {
            GridRow {
                Text("Folder"); Text("Read"); Text("Write"); Text("Why")
                if hasActions { Text("") }
            }
            .zoomFont(.caption, .medium).foregroundStyle(.secondary)
            Divider()
            ForEach(rows) { f in
                GridRow {
                    Text(f.path).lineLimit(1).truncationMode(.middle).help(f.path).frame(maxWidth: .infinity, alignment: .leading)
                    access(f.read); access(f.write)
                    Text(f.basis).foregroundStyle(.secondary).lineLimit(1)
                    if hasActions {
                        if f.basis == Scanner.trusted { actions(f) } else { Text("") }
                    }
                }
            }
        }
        .zoomFont(.callout)
    }

    private func access(_ a: Access) -> some View {
        Text(a.label).foregroundStyle(a == .auto ? .red : a == .ask || a == .blocked ? .green : .secondary).fixedSize()
    }
}

/// Where the trusted folders are stored, with ways to get to the file.
struct FolderFile: View {
    @EnvironmentObject var store: Store
    let path: String
    let editable: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Trusted folders are saved in \(Text(path).monospaced())")
                Text("It's a hidden file. If you can't see it in Finder, press ⌘⇧. to show hidden files. It can contain account details and keys, so don't share it.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 8) {
                HStack(spacing: 12) {
                    Button("Show in Finder") { store.reveal(path) }
                    Button("Open file") { store.open(path) }
                }
                if Store.vsCode != nil {
                    Button("Show in VS Code") { store.showInVSCode(path) }.help("Open the file where the trusted folders start")
                }
            }
            .fixedSize()
        }
        .zoomFont(.callout)
        .padding(12)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// What "Stop trusting" does, and a way back after it.
struct TrustStatus: View {
    @EnvironmentObject var store: Store
    let tool: Tool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("**Stop trusting doesn't delete anything.** Your folder and files stay where they are.").fixedSize(horizontal: false, vertical: true)
            Text(note).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let p = store.trustProblem { Text(p).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            ForEach(store.untrusted, id: \.self) { paths in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "checkmark.circle").foregroundStyle(.green).accessibilityHidden(true)
                    Text(done(paths)).lineLimit(2).truncationMode(.middle)
                    Button("Undo") { store.undo(paths) }.buttonStyle(.link)
                }
            }
        }
        .zoomFont(.callout)
    }

    private var note: String {
        let bypassed = tool.folders.first { $0.path == Scanner.everything }?.write == .auto
        return "It only changes Claude Code's setting, so Claude Code asks before it trusts that folder again."
            + (bypassed ? " It doesn't limit access while approvals are bypassed, as they are now." : "")
            + (tool.running ? " Claude Code is running and may put a folder back, so quit it first." : "")
    }
    private func done(_ paths: [String]) -> String {
        guard paths.count == 1 else { return "Removed \(paths.count) missing folders from the trusted list." }
        return "Stopped trusting \(paths[0])." + (parent(of: paths[0]).map { " It's still trusted through \($0)." } ?? "")
    }
    private func parent(of path: String) -> String? {
        tool.folders.first { $0.basis == Scanner.trusted && path.hasPrefix($0.path + "/") }?.path
    }
}

// MARK: Snapshots

@MainActor enum Snapshot {
    static func run(to dir: String) {
        _ = NSApplication.shared
        // A throwaway home keeps the sample changes out of the real list.
        let store = Store(home: Home(dir + "/home")), r = Scanner().run()
        var before = r
        for i in before.tools.indices where before.tools[i].id == "openai" { before.tools[i].findings.removeAll { ["connectors", "computer-use"].contains($0.key) } }
        for i in before.tools.indices where before.tools[i].id == "vscode" { before.tools[i].findings.removeAll { $0.category == .approvals } }
        store.apply(before); store.apply(r)
        for (scheme, look) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            save(MenuPanel().environmentObject(store), 360, look, "\(dir)/menu-\(scheme).png")
            save(Overview(report: r) { _ in }, 860, look, "\(dir)/overview-\(scheme).png")
            save(MacPermissionsPage(report: r), 860, look, "\(dir)/permissions-\(scheme).png")
            save(Changes().environmentObject(store), 860, look, "\(dir)/changes-\(scheme).png")
            for t in r.tools where scheme == "light" || t.id == "openai" { save(ToolDetail(tool: t, days: r.logDays).environmentObject(store), 860, look, "\(dir)/\(t.id)-\(scheme).png") }
            if let t = r.tools.first(where: { $0.id == "claude-code" }) { save(AutoModePage(tool: t).environmentObject(store), 860, look, "\(dir)/auto-mode-\(scheme).png") }
            if let t = r.tools.first(where: { $0.id == "claude-code" }) { save(SandboxPage(tool: t).environmentObject(store), 860, look, "\(dir)/sandbox-\(scheme).png") }
            // Real folders, so the page shows what this Mac has. It only reads them.
            let real = Store(); real.report = r
            for t in r.tools where Instructions.fileName(for: t.id) != nil { save(InstructionsPage(tool: t, scope: .global).frame(height: 600).environmentObject(real), 860, look, "\(dir)/\(t.id)-instructions-\(scheme).png") }
            if let t = r.tools.first(where: { $0.id == "claude-code" }), let f = t.folders.first(where: { $0.exists && $0.basis == Scanner.trusted && real.projectFileName($0.path, t) != nil }) {
                save(InstructionsPage(tool: t, scope: .project(f.path)).frame(height: 600).environmentObject(real), 860, look, "\(dir)/claude-code-project-\(scheme).png")
                save(Folders(tool: t, days: r.logDays).environmentObject(real), 860, look, "\(dir)/folders-\(scheme).png")
            }
        }
    }
    static func save(_ v: some View, _ width: CGFloat, _ look: NSAppearance.Name, _ path: String) {
        let host = NSHostingView(rootView: v.frame(width: width).fixedSize(horizontal: false, vertical: true).background(Color(nsColor: .windowBackgroundColor)))
        let w = NSWindow(contentRect: .init(x: 0, y: 0, width: width, height: 100), styleMask: .borderless, backing: .buffered, defer: false)
        w.appearance = NSAppearance(named: look); w.contentView = host
        w.setContentSize(host.fittingSize); host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: .now + 0.2)
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
