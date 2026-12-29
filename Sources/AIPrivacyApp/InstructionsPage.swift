import PrivacyCore
import SwiftUI

/// An edit that isn't saved yet. The store keeps it, so leaving the page doesn't lose it.
struct Draft {
    var text: String
    /// What the file held when it was opened. Nil when there was no file.
    var original: String?
    var dirty: Bool { Data(text.utf8) != Data((original ?? "").utf8) }
}

enum InstructionScope: Hashable {
    case global
    /// A trusted folder, as shown in the report.
    case project(String)
}

/// Shows and edits the instructions one tool reads: CLAUDE.md, AGENTS.md and so on.
struct InstructionsPage: View {
    @EnvironmentObject var store: Store
    @Environment(\.zoom) private var zoom
    let tool: Tool
    let scope: InstructionScope
    @State private var files: [InstructionFile] = []
    @State private var selected: String?
    @State private var problem: String?
    @State private var conflict = false
    @State private var saved = false
    @State private var auditing = false
    @State private var copied = false

    private var agent: String { tool.id == "openai" ? "Codex" : tool.name }
    /// The file on screen: one of this tool's own, or one that it includes.
    private var current: String? { store.included.last ?? selected }
    private var file: InstructionFile? { store.included.last.map(store.instructionFile) ?? files.first { $0.path == selected } }
    private var draft: Draft? { current.flatMap { store.drafts[$0] } }
    /// The name of the file that includes the one on screen.
    private var parent: String? { store.included.isEmpty ? nil : (store.included.dropLast().last ?? selected).map(name) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                ToolIcon(tool: tool, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(parent.map { "Included in \($0)" } ?? (scope == .global ? "Instructions for all projects" : "Instructions for this project")).zoomFont(.title2, .semibold)
                    Text(intro)
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let file {
                HStack(spacing: 12) {
                    if files.count > 1, parent == nil {
                        Picker("File", selection: .init(get: { selected }, set: { if let p = $0 { try? store.loadDraft(p) }; selected = $0 })) {
                            ForEach(files) { f in Text(label(f)).tag(Optional(f.path)) }
                        }
                        .labelsHidden().fixedSize().accessibilityLabel("File")
                    } else {
                        Text(store.short(file.path)).zoomFont(.callout).monospaced().lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(file.path)
                    }
                    Spacer(minLength: 0)
                    includeButton(store.includes(in: draft?.text ?? "", at: file.path, tool))
                    if file.exists { Button("Show in Finder") { store.reveal(file.path) } }
                }
                if let n = file.note { Text(n).zoomFont(.callout).foregroundStyle(.secondary) }
                if tool.id == "claude-code", file.exists { audit(file) }
                if draft != nil {
                    PlainEditor(text: .init(get: { store.drafts[file.path]?.text ?? "" }, set: { store.drafts[file.path]?.text = $0; saved = false }))
                        .id(file.path)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
                        .frame(minHeight: 200)
                } else {
                    VStack(spacing: 10) {
                        Text(problem ?? "The text of this file hasn't loaded.").foregroundStyle(.secondary)
                        Button("Try again") { load() }
                    }
                    .frame(maxWidth: .infinity, minHeight: 200, maxHeight: .infinity)
                }
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    status(file).zoomFont(.callout).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 12)
                    if conflict {
                        Button("Load the new version") { load(fresh: true) }.help("Your unsaved changes will be lost.")
                    } else {
                        Button("Discard changes") { load(fresh: true) }.disabled(draft?.dirty != true)
                    }
                    Button("Save") { save(file) }.keyboardShortcut("s", modifiers: .command).disabled(draft?.dirty != true)
                }
            }
        }
        .padding(24)
        // Without a minimum, the text is measured one letter wide and its height becomes the window's minimum.
        .frame(minWidth: 480, maxWidth: 860 * zoom, maxHeight: .infinity, alignment: .topLeading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { refresh(); load() }
        .onChange(of: current) { copied = false; load() }
    }

    private func audit(_ f: InstructionFile) -> some View {
        let lines = Audit.lines(draft?.text ?? ""), long = lines > Audit.suggestedLines, unsaved = draft?.dirty == true
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: long ? Level.notice.symbol : "text.magnifyingglass").foregroundStyle(long ? Level.notice.color : .secondary).accessibilityHidden(true)
            Text(long ? "\(lines.formatted()) lines. Anthropic suggests under \(Audit.suggestedLines), because Claude follows long files less closely."
                      : "Claude can check this file for outdated or conflicting instructions.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
            if let command = store.auditCommand(f.path, scope) {
                Button(copied ? "Command copied" : "Audit with Claude…") { copied = false; auditing = true }
                    .disabled(unsaved).help(unsaved ? "Save or discard your changes first" : "Runs /doctor prompt-audit in Terminal")
                    .confirmationDialog("Audit \(name(f.path)) with Claude?", isPresented: $auditing) {
                        Button("Open Terminal") {
                            do { try store.runInTerminal(command); problem = nil } catch { problem = "Couldn't open Terminal. Use Copy command instead." }
                        }
                        Button("Copy command") {
                            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(command, forType: .string); copied = true
                        }
                    } message: {
                        Text("Claude Code will run /doctor prompt-audit on this file. That sends the file to Anthropic and uses your Claude plan. It suggests edits and asks before changing anything.\n\nNeeds Claude Code 2.1.283 or later.")
                    }
            }
        }
        .zoomFont(.callout)
    }

    private func name(_ path: String) -> String { (path as NSString).lastPathComponent }

    @ViewBuilder private func includeButton(_ paths: [String]) -> some View {
        if paths.count == 1 {
            Button("Open \(name(paths[0]))") { store.openIncluded(paths[0]) }
                .help("This file includes \(store.short(paths[0])), so \(agent) reads it too")
        } else if !paths.isEmpty {
            Menu("Open included file") {
                ForEach(paths, id: \.self) { p in Button(store.short(p)) { store.openIncluded(p) } }
            }
            .fixedSize().help("\(agent) reads these files too")
        }
    }

    private var intro: String {
        if let parent, let current { return "\(parent) has an @ line for \(name(current)), so \(agent) reads both. Other tools may use this file too." }
        return switch scope {
        case .global: "\(agent) reads this in every project, on top of \(tool.vendor)'s built-in system prompt, which isn't shown here."
        case .project(let folder): "\(agent) reads this only when it works in \(folder), on top of your instructions for all projects."
        }
    }

    private func label(_ f: InstructionFile) -> String {
        store.short(f.path) + (store.drafts[f.path]?.dirty == true ? " (edited)" : "")
    }

    @ViewBuilder private func status(_ f: InstructionFile) -> some View {
        if let problem, draft != nil { Text(problem).foregroundStyle(.red) }
        else if saved { Text("Saved. New sessions will use it.").foregroundStyle(.secondary) }
        else if draft?.dirty == true { Text("Not saved yet").foregroundStyle(.secondary) }
        else if !f.exists { Text("This file doesn't exist yet. Write something and save to create it.").foregroundStyle(.secondary) }
    }

    private func refresh() {
        files = store.instructionFiles(tool, scope)
        if !files.contains(where: { $0.path == selected }) { selected = files.first?.path }
    }

    /// Reads the file, keeping an unsaved edit unless `fresh`.
    private func load(fresh: Bool = false) {
        problem = nil; conflict = false; saved = false
        guard let path = current else { return }
        do { try store.loadDraft(path, fresh: fresh) } catch { problem = error.localizedDescription }
        if fresh { refresh() }
    }

    private func save(_ f: InstructionFile) {
        guard let d = store.drafts[f.path] else { return }
        do {
            try Instructions.save(d.text, to: f.path, replacing: d.original)
            store.drafts[f.path]?.original = d.text
            problem = nil; conflict = false; saved = true
            refresh()
        } catch {
            problem = error.localizedDescription; saved = false
            if case Instructions.Problem.changed = error { conflict = true }
        }
    }
}

/// A plain text editor. SwiftUI's own can turn quotes and dashes into typographic ones, which breaks commands and code.
struct PlainEditor: NSViewRepresentable {
    @Binding var text: String

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView(), v = scroll.documentView as! NSTextView
        v.isRichText = false; v.allowsUndo = true; v.usesFindBar = true
        v.isAutomaticQuoteSubstitutionEnabled = false; v.isAutomaticDashSubstitutionEnabled = false
        v.isAutomaticTextReplacementEnabled = false; v.isAutomaticSpellingCorrectionEnabled = false
        v.font = font(context)
        v.textContainerInset = NSSize(width: 8, height: 10)
        v.setAccessibilityLabel("Instructions")
        v.string = text
        v.delegate = context.coordinator
        context.coordinator.followUndo(in: v)
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.text = $text
        let v = scroll.documentView as! NSTextView
        if v.string != text { v.string = text; v.undoManager?.removeAllActions() }
        if v.font != font(context) { v.font = font(context) }
    }
    private func font(_ context: Context) -> NSFont { .monospacedSystemFont(ofSize: 12 * context.environment.zoom, weight: .regular) }
    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        private let undo = UndoManager()
        private weak var view: NSTextView?
        init(text: Binding<String>) { self.text = text }
        func textDidChange(_ n: Notification) { if let v = n.object as? NSTextView { text.wrappedValue = v.string } }
        /// Undo and redo change the view without calling textDidChange.
        func followUndo(in view: NSTextView) {
            for name in [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
                NotificationCenter.default.addObserver(self, selector: #selector(undone), name: name, object: undo)
            }
            self.view = view
        }
        @objc private func undone() { if let view { text.wrappedValue = view.string } }
        /// Its own history, so undo can't reach into another file.
        func undoManager(for view: NSTextView) -> UndoManager? { undo }
    }
}
