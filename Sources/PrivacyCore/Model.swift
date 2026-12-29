import Foundation

public enum Level: Int, Codable, Comparable, Sendable {
    case ok, unknown, notice, high
    public static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
}

public enum Category: String, Codable, CaseIterable, Sendable {
    case files, approvals, sandbox, telemetry, system, secrets, connections, history

    public var title: String {
        switch self {
        case .files: "Files and folders"
        case .approvals: "Asks before acting"
        case .sandbox: "Limits on commands (sandbox)"
        case .telemetry: "Data sent to the vendor"
        case .system: "Screen, mic and Mac control"
        case .secrets: "Secrets and environment"
        case .connections: "Connected services"
        case .history: "Kept on this Mac"
        }
    }
    public var short: String {
        switch self {
        case .files: "Files"
        case .approvals: "Approvals"
        case .sandbox: "Sandbox"
        case .telemetry: "Telemetry"
        case .system: "Screen & Mac"
        case .secrets: "Secrets"
        case .connections: "Connections"
        case .history: "History"
        }
    }
}

/// Where a statement comes from. Every finding carries one, so a vendor default is never
/// mistaken for something that was seen on this Mac.
public enum Evidence: String, Codable, Sendable {
    case setting, observed, running, onDisk, vendorDefault, macOS, online, unreadable
    public var label: String {
        switch self {
        case .setting: "Settings file"
        case .observed: "Seen in use"
        case .running: "Checked in running sessions"
        case .onDisk: "Found on this Mac"
        case .vendorDefault: "Vendor default"
        case .macOS: "macOS permission"
        case .online: "Saved online"
        case .unreadable: "Can't be read"
        }
    }
}

public struct Finding: Codable, Identifiable, Sendable {
    public var id: String { "\(category.rawValue)|\(title)" }
    public var category: Category
    public var level: Level
    /// Two or three words for the overview grid. Empty means it only shows on the tool's own page.
    public var short: String
    public var title: String
    public var detail: String
    public var evidence: Evidence
    public var source: String?
    public var fix: String?
    /// A page where the user can check or change this. Shown as a button instead of the fix.
    public var link: URL?
    /// Stable name for comparing scans, for titles that contain counts or states.
    public var key: String
    /// The individual things behind a count, so an addition can be named.
    public var items: [String] = []
    public var noun: String?

    func linked(_ url: String) -> Finding { var f = self; f.link = URL(string: url); return f }
    func tracked(_ key: String, _ items: [String] = [], _ noun: String? = nil) -> Finding {
        var f = self; f.key = key; f.items = items; f.noun = noun; return f
    }

    public init(_ category: Category, _ level: Level, short: String, _ title: String, _ detail: String = "",
                evidence: Evidence, source: String? = nil, fix: String? = nil) {
        self.category = category; self.level = level; self.short = short; self.title = title
        self.detail = detail; self.evidence = evidence; self.source = source; self.fix = fix; self.key = title
    }
}

public enum Access: String, Codable, Sendable {
    case auto, reviewed, ask, blocked, unknown
    public var label: String {
        switch self {
        case .auto: "Without asking"
        case .reviewed: "AI-reviewed"
        case .ask: "Asks first"
        case .blocked: "Blocked"
        case .unknown: "Unknown"
        }
    }
}

public struct FolderAccess: Codable, Identifiable, Sendable {
    public var id: String { path + basis }
    public var path: String
    public var read: Access
    public var write: Access
    public var basis: String
    public var exists: Bool
}

public enum Presence: String, Codable, Sendable {
    case installed, leftover, absent
}

public struct FolderUse: Codable, Identifiable, Sendable {
    public var id: String { path }
    public var path: String
    public var reads: Int
    public var writes: Int
}

public struct Tool: Codable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var vendor: String
    public var symbol: String
    public var appPath: String?
    public var version: String?
    public var presence: Presence
    public var running: Bool
    public var folders: [FolderAccess] = []
    public var folderNote: String?
    /// The settings file that holds the trusted folders.
    public var folderFile: String?
    public var recentUse: [FolderUse] = []
    public var findings: [Finding] = []

    public func findings(in c: Category) -> [Finding] {
        findings.filter { $0.category == c }.sorted { $0.level > $1.level }
    }
    public func top(_ c: Category) -> Finding? { findings(in: c).first }
    /// What the overview grid shows.
    public func status(_ c: Category) -> Finding? { findings(in: c).first { !$0.short.isEmpty } }
    public var highCount: Int { presence == .installed ? findings.filter { $0.level == .high }.count : 0 }
}

public struct Report: Codable, Sendable {
    public var scannedAt: Date
    public var logDays: Int
    public var canReadMacPermissions: Bool
    public var tools: [Tool]
    public var installed: [Tool] { tools.filter { $0.presence == .installed } }
}
