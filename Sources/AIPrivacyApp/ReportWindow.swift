import PrivacyCore
import SwiftUI

struct ReportWindow: View {
    @EnvironmentObject var store: Store

    var body: some View {
        NavigationSplitView {
            List(selection: $store.selection) {
                Label("Overview", systemImage: "square.grid.2x2").tag("overview")
                Label("New access", systemImage: "bell").badge(store.unseen.count).tag("changes")
                if let r = store.report {
                    Section("On this Mac") { ForEach(r.installed) { row($0) } }
                    let old = r.tools.filter { $0.presence == .leftover }
                    if !old.isEmpty { Section("Settings left behind") { ForEach(old) { row($0) } } }
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 220)
        } detail: {
            ScrollView {
                if store.selection == "changes" {
                    Changes().onDisappear { store.markSeen() }
                } else if let r = store.report {
                    if let t = r.tools.first(where: { $0.id == store.selection }) { ToolDetail(tool: t, days: r.logDays).id(t.id) }
                    else { Overview(report: r) { store.selection = $0 } }
                } else {
                    ProgressView("Checking your AI tools…").frame(maxWidth: .infinity).padding(80)
                }
            }
        }
        .toolbar {
            if (store.selection ?? "overview") != "overview" {
                ToolbarItem(placement: .navigation) {
                    Button("Back to overview", systemImage: "chevron.left") { store.selection = "overview" }
                        .keyboardShortcut("[", modifiers: .command)
                        .help("Back to overview")
                }
            }
            ToolbarItemGroup {
                if store.scanning { ProgressView().controlSize(.small) }
                Button("Scan again", systemImage: "arrow.clockwise") { store.scan() }.disabled(store.scanning)
            }
        }
    }

    private func row(_ t: Tool) -> some View {
        HStack(spacing: 8) {
            ToolIcon(tool: t, size: 18)
            Text(t.name)
            Spacer()
            if t.highCount > 0 { Text("\(t.highCount)").font(.caption.monospacedDigit()).foregroundStyle(.red).accessibilityLabel("\(t.highCount) wide open") }
        }
        .tag(t.id)
    }
}

// MARK: Overview

struct Overview: View {
    let report: Report
    let select: (String) -> Void
    private let columns: [PrivacyCore.Category] = [.files, .approvals, .telemetry, .system, .secrets, .connections]

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text(report.headline).font(.title2.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                Text("Based on settings, running apps and the last \(report.logDays) days of session logs. Scanned \(report.scannedAt.formatted(date: .omitted, time: .shortened)).")
                    .foregroundStyle(.secondary)
            }
            if !report.canReadMacPermissions { FullDiskBanner() }
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 0) {
                GridRow {
                    Text("Tool")
                    ForEach(columns, id: \.self) { Text($0.short) }
                }
                .font(.caption.weight(.medium)).foregroundStyle(.secondary).padding(.bottom, 8)
                ForEach(report.installed) { t in
                    Divider()
                    GridRow {
                        Button { select(t.id) } label: {
                            HStack(spacing: 8) { ToolIcon(tool: t, size: 20); Text(t.name).fontWeight(.medium).multilineTextAlignment(.leading) }
                        }
                        .buttonStyle(.plain)
                        ForEach(columns, id: \.self) { Cell(finding: t.top($0)) }
                    }
                    .padding(.vertical, 10)
                }
            }
            HStack(spacing: 16) {
                ForEach([Level.high, .notice, .ok, .unknown], id: \.self) { l in
                    Label { Text(l.label) } icon: { Image(systemName: l.symbol).foregroundStyle(l.color) }
                }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(maxWidth: 1100, alignment: .leading)
    }
}

struct Cell: View {
    let finding: Finding?
    var body: some View {
        if let f = finding {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Image(systemName: f.level.symbol).foregroundStyle(f.level.color).font(.caption)
                Text(f.short).font(.callout).foregroundStyle(f.level == .high ? .primary : .secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(f.title)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(f.category.short): \(f.title). \(f.level.label)")
        } else {
            Text("–").foregroundStyle(.tertiary).accessibilityLabel("Nothing found")
        }
    }
}

struct FullDiskBanner: View {
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "lock").font(.title3).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 4) {
                Text("Screen, mic and folder grants are hidden").fontWeight(.medium)
                Text("macOS only shows them to apps with Full Disk Access. It's a broad permission, so it's optional. This app never changes your tools' settings and has no network code.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Button("Open System Settings") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
            }
        }
        .padding(14)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: One tool

struct ToolDetail: View {
    let tool: Tool
    let days: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            HStack(spacing: 14) {
                ToolIcon(tool: tool, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(tool.name).font(.title2.weight(.semibold))
                    Text([tool.vendor, tool.version.map { "Version \($0)" }, tool.presence == .leftover ? "Not installed, settings left behind" : tool.running ? "Running now" : "Not running"]
                        .compactMap { $0 }.joined(separator: " · ")).foregroundStyle(.secondary)
                }
            }
            ForEach(Category.allCases, id: \.self) { c in
                let items = tool.findings(in: c)
                if !items.isEmpty || (c == .files && !tool.folders.isEmpty) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(c.title).font(.headline)
                        ForEach(items) { FindingRow(finding: $0) }
                        if c == .files { Folders(tool: tool, days: days) }
                    }
                }
            }
        }
        .padding(24)
        .frame(maxWidth: 860, alignment: .leading)
        .textSelection(.enabled)
    }
}

struct FindingRow: View {
    let finding: Finding
    @State private var copied = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: finding.level.symbol).foregroundStyle(finding.level.color).frame(width: 18).accessibilityLabel(finding.level.label)
            VStack(alignment: .leading, spacing: 3) {
                Text(finding.title)
                if !finding.detail.isEmpty { Text(finding.detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                if let fix = finding.fix {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("What to do: \(fix)").font(.callout).fixedSize(horizontal: false, vertical: true)
                        Button(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") {
                            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(fix, forType: .string); copied = true
                        }
                        .labelStyle(.iconOnly).buttonStyle(.borderless).font(.caption).help("Copy these steps")
                    }
                }
            }
            Spacer(minLength: 16)
            Text(finding.evidence.label).font(.caption).foregroundStyle(.secondary).help(finding.source ?? finding.evidence.label)
        }
    }
}

struct Folders: View {
    let tool: Tool
    let days: Int
    @State private var showAll = false

    var body: some View {
        let live = tool.folders.filter(\.exists), gone = tool.folders.count - live.count
        let shown = showAll ? live : Array(live.prefix(8))
        VStack(alignment: .leading, spacing: 10) {
            if !live.isEmpty {
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 7) {
                    GridRow { Text("Folder"); Text("Read"); Text("Write"); Text("Why") }.font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    Divider()
                    ForEach(shown) { f in
                        GridRow {
                            Text(f.path).lineLimit(1).truncationMode(.middle).help(f.path).frame(maxWidth: .infinity, alignment: .leading)
                            access(f.read); access(f.write)
                            Text(f.basis).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                .font(.callout)
                if live.count > 8 { Button(showAll ? "Show fewer" : "Show \(live.count - 8) more") { showAll.toggle() }.buttonStyle(.link) }
            }
            if gone > 0 {
                Text("\(gone) more trusted folder\(gone == 1 ? " no longer exists" : "s no longer exist"). A new folder at the same path would be trusted straight away.").font(.callout).foregroundStyle(.secondary)
            }
            if let n = tool.folderNote { Text(n).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            if !tool.recentUse.isEmpty {
                let counts = tool.id == "claude-code"
                Text(counts ? "Files it opened in the last \(days) days" : "Folders it worked in during the last \(days) days").font(.subheadline.weight(.medium)).padding(.top, 6)
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 5) {
                    ForEach(tool.recentUse) { u in
                        GridRow {
                            Text(u.path).lineLimit(1).truncationMode(.middle).help(u.path).frame(maxWidth: .infinity, alignment: .leading)
                            Text(counts ? "\(u.reads) read" : "\(u.reads) turn\(u.reads == 1 ? "" : "s")").monospacedDigit().foregroundStyle(.secondary)
                            if counts { Text("\(u.writes) changed").monospacedDigit().foregroundStyle(.secondary) }
                        }
                    }
                }
                .font(.callout)
                if counts { Text("Counts its file tools only. Files touched by shell commands aren't included.").font(.caption).foregroundStyle(.secondary) }
            }
        }
        .padding(.leading, 28)
    }

    private func access(_ a: Access) -> some View {
        Text(a.label).foregroundStyle(a == .auto ? .red : a == .ask || a == .blocked ? .green : .secondary).fixedSize()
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
            save(Changes().environmentObject(store), 860, look, "\(dir)/changes-\(scheme).png")
            for t in r.tools where scheme == "light" || t.id == "openai" { save(ToolDetail(tool: t, days: r.logDays), 860, look, "\(dir)/\(t.id)-\(scheme).png") }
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
