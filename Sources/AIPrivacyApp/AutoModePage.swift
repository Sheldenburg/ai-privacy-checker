import PrivacyCore
import SwiftUI

extension AutoModeRules.List {
    var title: String {
        switch self { case .environment: "Your environment"; case .allow: "Allowed"; case .softDeny: "Blocked unless you ask"; case .hardDeny: "Always blocked" }
    }
    var meaning: String {
        switch self {
        case .environment: "Places Claude Code may treat as yours, such as your repos, cloud storage and domains. Anything else counts as outside."
        case .allow: "Exceptions to “Blocked unless you ask”. Each one makes auto mode less strict."
        case .softDeny: "Blocked, unless you clearly ask for that exact action or an exception allows it."
        case .hardDeny: "Blocked even if you ask. Claude Code judges what counts, so use a deny rule to block an exact command."
        }
    }
    var example: String {
        switch self {
        case .environment: "Source control: github.com/acme and all repos under it"
        case .allow: "Deploying to staging is allowed"
        case .softDeny: "Never run database migrations outside the migrations tool"
        case .hardDeny: "Never send code to third-party APIs"
        }
    }
}

/// Shows and edits the rules someone added for Claude Code's auto mode.
struct AutoModePage: View {
    @EnvironmentObject var store: Store
    let tool: Tool
    private var bypassed: Bool { tool.findings.contains { $0.key == "approval-mode" && $0.level == .high } }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 14) {
                ToolIcon(tool: tool, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Auto mode rules").zoomFont(.title2, .semibold)
                    Text("In auto mode, Claude Code checks each action and decides whether to run it. Deny rules block an action before that check. The other rules adjust the check, and you write them in plain English.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                if bypassed {
                    warning("**Claude Code is in bypass mode, where only deny rules work.** The other rules on this page do nothing. Switch to auto mode in the app that starts it.")
                }
                ForEach(store.ignoredAutoMode, id: \.self) { p in
                    warning("Claude Code ignores the auto mode rules in \(p). Add them here instead.")
                }
                if let p = store.autoProblem { Text(p).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
                if let c = store.ruleChanges.last {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle").foregroundStyle(.green).accessibilityHidden(true)
                        Text(c.list.map { "Saved your change to “\($0.title)”. New sessions will use it." } ?? "Saved your deny rules. Running and new sessions will use them.")
                        Button("Undo") { store.undoRuleChange() }.buttonStyle(.link)
                    }
                }
                fileBox
            }
            .zoomFont(.callout)
            if let deny = store.denyRules { DenyRuleList(rules: deny) }
            if let rules = store.autoRules {
                ForEach(AutoModeRules.List.allCases, id: \.self) { RuleList(list: $0, rules: rules) }
            }
        }
        .padding(24)
        .zoomFrame(maxWidth: 860)
        .frame(maxWidth: .infinity)
        .onAppear { store.loadAutoRules() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in store.loadAutoRules() }
    }

    private func warning(_ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: Level.notice.symbol).foregroundStyle(Level.notice.color).accessibilityLabel("Worth knowing")
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var fileBox: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Saved in \(Text(AutoModeRules.file).monospaced()) for every project")
                Text("Claude can read and repeat these rules, so don't put passwords or keys in them.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            if store.hasClaudeSettings {
                HStack(spacing: 12) {
                    Button("Show in Finder") { store.reveal(AutoModeRules.file) }
                    if Store.vsCode != nil { Button("Show in VS Code") { store.showClaudeSettingInVSCode(["autoMode"], ["permissions", "deny"]) } }
                }
                .fixedSize()
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// One of the four lists: your rules first, then the built-in ones on request.
struct RuleList: View {
    @EnvironmentObject var store: Store
    let list: AutoModeRules.List
    let rules: AutoModeRules
    @State private var showBuiltIn = false
    @State private var adding = false
    /// The rule being edited, as it was.
    @State private var editing: String?
    @State private var text = ""
    @FocusState private var typing: Bool

    private var own: [String] { rules.own(list) }
    private var off: Bool { rules.builtInsOff(list) }
    private var cleaned: String { text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(list.title).zoomFont(.headline)
                Text(list.meaning).zoomFont(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if off {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    let strict = list == .allow
                    Image(systemName: strict ? Level.notice.symbol : Level.high.symbol).foregroundStyle(strict ? Level.notice.color : Level.high.color).accessibilityHidden(true)
                    Text(strict ? "Claude Code's built-in exceptions are off, so it blocks more than usual." : "Claude Code's built-in rules are off for this list. Only yours apply.")
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 12)
                    Button("Bring back built-in rules") { store.setRules(list, [AutoModeRules.defaults] + (rules.lists[list] ?? [])) }
                }
                .zoomFont(.callout)
            }
            ForEach(Array(own.enumerated()), id: \.offset) { _, rule in
                Divider()
                if editing == rule {
                    editor(save: "Save") { replace(rule, with: cleaned) }
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(rule).zoomFont(.body).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 12)
                        Button("Edit") { adding = false; text = rule; editing = rule }.accessibilityLabel("Edit rule: \(rule)")
                        Button("Remove") { replace(rule, with: nil) }.accessibilityLabel("Remove rule: \(rule)")
                    }
                    .zoomControls(small: true)
                }
            }
            if adding {
                Divider()
                editor(save: "Add") { store.setRules(list, (rules.lists[list] ?? [AutoModeRules.defaults]) + [cleaned]) }
            }
            HStack(spacing: 14) {
                if !adding { Button("Add rule") { editing = nil; text = ""; adding = true }.zoomControls(small: true).accessibilityLabel("Add rule to \(list.title)") }
                if !off {
                    Button(showBuiltIn ? "Hide built-in rules" : "Show built-in rules") { showBuiltIn.toggle(); if showBuiltIn { store.loadBuiltInRules() } }
                        .buttonStyle(.link).accessibilityLabel("\(showBuiltIn ? "Hide" : "Show") built-in rules for \(list.title)")
                }
            }
            if showBuiltIn, !off { builtIn }
        }
    }

    /// Keeps the rest of the list, `$defaults` included, in place.
    private func replace(_ rule: String, with new: String?) -> Bool {
        guard var all = rules.lists[list], let i = all.firstIndex(of: rule) else { return false }
        if let new { all[i] = new } else { all.remove(at: i) }
        // With only the built-in rules left, the list isn't needed.
        return store.setRules(list, all == [AutoModeRules.defaults] ? nil : all)
    }

    private func editor(save: String, _ action: @escaping () -> Bool) -> some View {
        let taken = cleaned != editing && own.contains(cleaned)
        return VStack(alignment: .leading, spacing: 8) {
            TextField("Rule", text: $text, prompt: Text("For example: \(list.example)"), axis: .vertical).labelsHidden().textFieldStyle(.roundedBorder).lineLimit(1...6)
                .accessibilityLabel("Rule").focused($typing).onAppear { typing = true }
            HStack(spacing: 10) {
                Button(save) { if action() { adding = false; editing = nil } }.disabled(cleaned.isEmpty || cleaned == AutoModeRules.defaults || taken)
                Button("Cancel") { adding = false; editing = nil }
                if taken { Text("This rule is already in the list.").zoomFont(.callout).foregroundStyle(.secondary) }
            }
            .zoomControls(small: true)
        }
    }

    @ViewBuilder private var builtIn: some View {
        if let all = store.builtInRules?.lists[list] {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(all.enumerated()), id: \.offset) { _, rule in
                    Text(rule.replacingOccurrences(of: "**", with: "")).lineLimit(3).help(rule).fixedSize(horizontal: false, vertical: true)
                }
            }
            .zoomFont(.callout).foregroundStyle(.secondary).textSelection(.enabled)
        } else if store.loadingBuiltIn {
            HStack(spacing: 8) { ProgressView().zoomControls(small: true); Text("Asking Claude Code for its built-in rules…") }.zoomFont(.callout).foregroundStyle(.secondary)
        } else {
            Text("Couldn't get them from Claude Code. You can see them by running claude auto-mode defaults in Terminal.").zoomFont(.callout).foregroundStyle(.secondary)
        }
    }
}
