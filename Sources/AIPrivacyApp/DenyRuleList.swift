import PrivacyCore
import SwiftUI

extension DenyRules.Kind {
    var title: String {
        switch self { case .command: "Command"; case .file: "File or folder"; case .website: "Website"; case .other: "Other" }
    }
    var example: String {
        switch self { case .command: "git reset --hard"; case .file: "~/.ssh/ or .env"; case .website: "example.com"; case .other: "mcp__github__delete_repo" }
    }
    var hint: String {
        switch self {
        case .command: "Use * for any text. This matches the command as written, so the same command written another way can get through."
        case .file: "Stops Claude's file tools from reading or changing it. Some shell commands still can."
        case .website: "Stops Claude's web fetch tool. Shell commands can still reach the site. For subdomains, add *.example.com too."
        case .other: "Write the rule as Claude Code expects it. A tool's name by itself blocks the whole tool."
        }
    }
    var problem: String {
        switch self {
        case .command: "Add one command at a time, without ; | or &. Claude Code checks each part of a joined command by itself."
        case .file: "Enter one path."
        case .website: "Enter a site, such as example.com."
        case .other: "Start with a tool's name, such as WebSearch or Bash(rm -rf *)."
        }
    }
}

/// Deny rules: exact patterns Claude Code blocks before auto mode sees the action.
struct DenyRuleList: View {
    @EnvironmentObject var store: Store
    let rules: [String]
    @State private var adding = false
    /// The rule being edited, as it was.
    @State private var editing: String?
    @State private var kind = DenyRules.Kind.command
    @State private var text = ""
    @FocusState private var typing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Deny rules").zoomFont(.headline)
                Text("Commands, files and sites that are always blocked, in every mode. Auto mode never sees them, and asking Claude doesn't get past them.")
                    .zoomFont(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(rules.enumerated()), id: \.offset) { _, rule in
                Divider()
                if editing == rule {
                    editor(save: "Save") { new in store.setDenyRules(rules.map { $0 == rule ? new : $0 }) }
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(rule).zoomFont(.callout).monospaced().textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 12)
                        Button("Edit") { adding = false; kind = .other; text = rule; editing = rule }.accessibilityLabel("Edit deny rule: \(rule)")
                        Button("Remove") { store.setDenyRules(rules.filter { $0 != rule }) }.accessibilityLabel("Remove deny rule: \(rule)")
                    }
                    .zoomControls(small: true)
                }
            }
            if adding {
                Divider()
                Picker("Block a", selection: $kind) { ForEach(DenyRules.Kind.allCases, id: \.self) { Text($0.title).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden().fixedSize().accessibilityLabel("What to block")
                editor(save: "Add") { store.setDenyRules(rules + [$0]) }
            } else {
                Button("Add deny rule") { editing = nil; kind = .command; text = ""; adding = true }.zoomControls(small: true)
            }
        }
    }

    private func editor(save: String, _ action: @escaping (String) -> Bool) -> some View {
        let rule = DenyRules.rule(kind, text), taken = rule.map { $0 != editing && rules.contains($0) } ?? false
        let empty = text.allSatisfy(\.isWhitespace)
        return VStack(alignment: .leading, spacing: 8) {
            TextField("Deny rule", text: $text, prompt: Text("For example: \(kind.example)")).labelsHidden().textFieldStyle(.roundedBorder)
                .zoomFont(.body).monospaced().autocorrectionDisabled().accessibilityLabel("Deny rule").focused($typing).onAppear { typing = true }
            Group {
                if let rule { Text("Saves as \(Text(rule).monospaced())").textSelection(.enabled) }
                else if !empty { Text(kind.problem).foregroundStyle(.red) }
                Text(kind.hint).foregroundStyle(.secondary)
            }
            .zoomFont(.callout).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button(save) { if let rule, action(rule) { adding = false; editing = nil } }.disabled(rule == nil || taken)
                Button("Cancel") { adding = false; editing = nil }
                if taken { Text("This rule is already in the list.").zoomFont(.callout).foregroundStyle(.secondary) }
            }
            .zoomControls(small: true)
        }
    }
}
