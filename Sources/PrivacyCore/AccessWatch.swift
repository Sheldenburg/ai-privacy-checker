import Foundation

/// One new piece of access, worded for the user.
public struct AccessChange: Codable, Identifiable, Sendable, Equatable {
    public var id = UUID()
    public var date: Date
    public var toolID: String
    public var tool: String
    public var text: String
    public var level: Level
    /// Worth a notification. Quieter changes are only listed in the app.
    public var urgent: Bool
}

/// Remembers what every tool could already reach, so only growth is reported.
public struct AccessWatch: Codable, Sendable {
    /// Raise this when checks are added or start finding more, so an update of this app isn't mistaken for new access.
    static let currentVersion = 3

    struct Entry: Codable, Sendable {
        var lastSeen: Date
        var misses = 0
        var evidence: Evidence
    }
    struct Fact {
        var id: String, toolID: String, tool: String, group: String, text: String, item: String?
        var level: Level, evidence: Evidence, urgent: Bool
    }

    var version = AccessWatch.currentVersion
    var known: [String: Entry]?
    var macReadable = false
    public private(set) var history: [AccessChange] = []

    public init() {}

    /// Compares a scan with what is known, updates it, and returns what is new.
    public mutating func update(with report: Report) -> [AccessChange] {
        let now = report.scannedAt, facts = Self.facts(report)
        let old = version == Self.currentVersion ? known : nil
        var next: [String: Entry] = [:]
        for (id, e) in old ?? [:] {
            var e = e
            if e.evidence == .macOS && !report.canReadMacPermissions { next[id] = e; continue }
            e.misses += 1
            // Logs and running apps come and go, so what they showed is remembered for a month.
            // Settings are forgotten after two scans: one miss can be a file caught mid-save.
            if [.observed, .running].contains(e.evidence) ? now.timeIntervalSince(e.lastSeen) < 30 * 86400 : e.misses < 2 { next[id] = e }
        }
        for f in facts { next[f.id] = Entry(lastSeen: now, evidence: f.evidence) }
        defer { known = next; macReadable = report.canReadMacPermissions; version = Self.currentVersion }

        guard let old else { return [] }
        let new = facts.filter { old[$0.id] == nil && !($0.evidence == .macOS && !macReadable) }
        let changes = Self.describe(new, date: now)
        history = Array((changes + history).prefix(200))
        return changes
    }

    static func facts(_ r: Report) -> [Fact] {
        r.installed.flatMap { t -> [Fact] in
            func fact(_ group: String, _ suffix: String, _ text: String, item: String? = nil, _ level: Level, _ e: Evidence, urgent: Bool) -> Fact {
                Fact(id: "\(t.id)|\(group)|\(suffix)", toolID: t.id, tool: t.name, group: group, text: text, item: item, level: level, evidence: e, urgent: urgent)
            }
            // Terminal comes with every Mac, so finding it is never news.
            var out = t.id == "host-com.apple.Terminal" ? [] : [fact("installed", "", "Installed on this Mac", .notice, .setting, urgent: true)]
            for f in t.findings where f.level >= .notice && f.category != .history && f.key != "inherited" {
                let title = f.evidence == .macOS ? "Now allowed in macOS: " + f.key.replacingOccurrences(of: "mac:", with: "") : f.title
                // A high finding also counts as notice, so dropping from high to notice is never news.
                out.append(fact(f.key, "notice", title, .notice, f.evidence, urgent: f.category == .system))
                if f.level == .high { out.append(fact(f.key, "high", title, .high, f.evidence, urgent: true)) }
                for i in f.items {
                    out.append(fact(f.key, "item:" + i, f.noun ?? "item", item: i, f.level, f.evidence, urgent: [.connections, .secrets, .system].contains(f.category) || f.key == "terminal-rules"))
                }
            }
            // A folder inside one that is already trusted adds nothing, which covers most worktrees.
            let paths = t.folders.map(\.path)
            for f in t.folders where f.path != Scanner.everything && f.exists && !paths.contains(where: { f.path.hasPrefix($0 + "/") }) {
                out.append(fact("folders", "item:" + f.path, "trusted folder", item: f.path, .notice, .setting, urgent: false))
            }
            return out
        }
    }

    static func describe(_ new: [Fact], date: Date) -> [AccessChange] {
        var out: [AccessChange] = [], order: [String] = []
        var groups: [String: [Fact]] = [:]
        let installed = Set(new.filter { $0.group == "installed" }.map(\.toolID))
        for f in new {
            if installed.contains(f.toolID) && f.group != "installed" { continue }
            let k = f.toolID + "|" + f.group
            if groups[k] == nil { order.append(k) }
            groups[k, default: []].append(f)
        }
        for k in order {
            let g = groups[k]!, items = g.filter { $0.item != nil }, states = g.filter { $0.item == nil }
            func add(_ text: String, _ from: [Fact]) {
                out.append(.init(date: date, toolID: g[0].toolID, tool: g[0].tool, text: text, level: from.map(\.level).max()!, urgent: from.contains(where: \.urgent)))
            }
            if let top = states.max(by: { $0.level < $1.level }) {
                add(top.text + (items.isEmpty ? "" : ": " + list(items.compactMap(\.item), max: 4)), g)
            } else {
                let more = items.count == 1 ? "" : " (\(items.count))"
                add("New \(items[0].text)\(more): \(list(items.compactMap(\.item), max: 4))", items)
            }
        }
        return out
    }

    // MARK: Storage

    public static func load(_ url: URL) -> AccessWatch {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(AccessWatch.self, from: $0) } ?? AccessWatch()
    }
    public func save(_ url: URL) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
