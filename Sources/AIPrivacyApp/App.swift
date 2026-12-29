import PrivacyCore
import SwiftUI

enum Appearance: String, CaseIterable {
    case system, light, dark
    static let key = "appearance"
    static var saved: Appearance { UserDefaults.standard.string(forKey: key).flatMap(Appearance.init) ?? .system }
    /// Applies to every window and the menu bar panel. No override means the app follows the Mac.
    @MainActor func apply() {
        switch self {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

/// Opening the app again while it runs, as `./scan` does, shows the report with a fresh scan.
@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    var onReopen: (() -> Void)?
    var unsaved: (() -> Int)?
    func applicationDidFinishLaunching(_ note: Notification) { Appearance.saved.apply() }
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        onReopen?()
        return false
    }
    func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply {
        guard let n = unsaved?(), n > 0 else { return .terminateNow }
        let a = NSAlert()
        a.messageText = n == 1 ? "Quit without saving your changes to 1 file?" : "Quit without saving your changes to \(n) files?"
        a.informativeText = "Your unsaved edits will be lost."
        a.addButton(withTitle: "Cancel")
        a.addButton(withTitle: "Quit without saving").hasDestructiveAction = true
        NSApp.activate()
        return a.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
    }
}

struct PrivacyApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @StateObject private var store = Store()

    var body: some Scene {
        MenuBarExtra {
            MenuPanel().environmentObject(store)
        } label: {
            MenuBarIcon(delegate: delegate).environmentObject(store)
        }
        .menuBarExtraStyle(.window)

        Window("AI Privacy Checker", id: "report") {
            ReportWindow().environmentObject(store)
                .onAppear { NSApp.setActivationPolicy(.regular); NSApp.activate() }
                .onDisappear { NSApp.setActivationPolicy(.accessory) }
        }
        .defaultSize(width: 1080, height: 720)
        .commands { ZoomCommands() }
    }
}

/// Always on screen, so it also starts the watcher and opens the window for a clicked notification.
struct MenuBarIcon: View {
    let delegate: AppDelegate
    @EnvironmentObject var store: Store
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Image(systemName: store.unseen.isEmpty ? "eye" : "eye.trianglebadge.exclamationmark")
            .accessibilityLabel(store.unseen.isEmpty ? "AI Privacy Checker" : "AI Privacy Checker, new access found")
            .task {
                delegate.onReopen = { store.showReport(); store.scan() }
                delegate.unsaved = { store.drafts.values.filter(\.dirty).count }
                store.start()
                if CommandLine.arguments.contains("--report") { store.showReport() }
            }
            .onChange(of: store.openRequests) { openWindow(id: "report"); NSApp.activate() }
    }
}

extension Level {
    var color: Color {
        switch self { case .high: .red; case .notice: .orange; case .ok: .green; case .unknown: .secondary }
    }
    var symbol: String {
        switch self { case .high: "exclamationmark.triangle.fill"; case .notice: "circle.lefthalf.filled"; case .ok: "checkmark.circle"; case .unknown: "questionmark.circle" }
    }
    var label: String {
        switch self { case .high: "Wide open"; case .notice: "Worth knowing"; case .ok: "Limited"; case .unknown: "Can't tell" }
    }
}

extension Report {
    var headline: String {
        let open = installed.filter { $0.top(.files)?.level == .high }.map(\.name)
        switch open.count {
        case 0: return "No tool can change all your files without asking"
        case 1: return "\(open[0]) can change any of your files without asking"
        default: return "\(open.dropLast().joined(separator: ", ")) and \(open.last!) can change any of your files without asking"
        }
    }
}

struct ToolIcon: View {
    let tool: Tool
    var size: CGFloat = 22
    @Environment(\.zoom) private var zoom
    var body: some View {
        let size = size * zoom
        Group {
            if let p = tool.appPath {
                Image(nsImage: NSWorkspace.shared.icon(forFile: p)).resizable()
            } else {
                Image(systemName: tool.symbol).font(.system(size: size * 0.6)).foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct MenuPanel: View {
    @EnvironmentObject var store: Store
    @Environment(\.openWindow) private var openWindow

    private func open(_ id: String) {
        store.selection = id
        store.instructions = nil
        openWindow(id: "report")
        NSApp.activate()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let r = store.report {
                Text(r.headline).font(.headline).fixedSize(horizontal: false, vertical: true).padding(14)
                Divider()
                if !store.unseen.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("New access").font(.subheadline.weight(.semibold))
                            Spacer()
                            Button("Mark as seen") { store.markSeen() }.buttonStyle(.link).font(.caption)
                        }
                        ForEach(store.unseen.prefix(3)) { ChangeRow(change: $0) }
                        if store.unseen.count > 3 { Button("Show all \(store.unseen.count)") { open("changes") }.buttonStyle(.link).font(.caption) }
                    }
                    .padding(14)
                    Divider()
                } else if !store.alertsOn {
                    HStack {
                        Text("Get told when a tool gains access").font(.callout)
                        Spacer()
                        Button("Turn on") { store.setAlerts(true) }.controlSize(.small)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    Divider()
                }
                VStack(spacing: 0) {
                    ForEach(r.installed) { t in
                        Button { open(t.id) } label: { MenuRow(tool: t) }.buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 6)
            } else {
                HStack { ProgressView().controlSize(.small); Text("Checking your AI tools…") }.padding(14)
            }
            Divider()
            HStack {
                Button("Open full report") { open("overview") }.keyboardShortcut(.defaultAction)
                Spacer()
                Button("Rescan", systemImage: "arrow.clockwise") { store.scan() }.labelStyle(.iconOnly).disabled(store.scanning).help("Scan again")
                Button("Quit", systemImage: "power") { NSApp.terminate(nil) }.labelStyle(.iconOnly).help("Quit AI Privacy Checker")
            }
            .padding(12)
        }
        .frame(width: 360)
    }
}

struct MenuRow: View {
    let tool: Tool
    @State private var hover = false
    var body: some View {
        let open = Category.allCases.filter { tool.top($0)?.level == .high }
        HStack(spacing: 10) {
            ToolIcon(tool: tool)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(tool.name)
                    if tool.running { Circle().fill(.green).frame(width: 6, height: 6).help("Running now").accessibilityLabel("Running") }
                }
                Text(open.isEmpty ? "Nothing wide open" : "Wide open: " + open.map { $0.short.lowercased() }.joined(separator: ", "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Image(systemName: open.isEmpty ? "chevron.right" : Level.high.symbol).foregroundStyle(open.isEmpty ? Color.secondary : .red).font(.caption)
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .background(hover ? Color.primary.opacity(0.07) : .clear)
        .contentShape(Rectangle())
        .onHover { hover = $0 }
    }
}
