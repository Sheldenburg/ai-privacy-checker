import Foundation
import SQLite3

public struct MacGrant: Sendable, Equatable {
    public var service: String
    public var client: String
    public var auth: Int
    public var target: String?
    public var allowed: Bool { auth == 2 || auth == 3 }
}

/// Reads the grants shown in System Settings > Privacy & Security.
/// macOS keeps them in TCC.db, which only opens for a process with Full Disk Access.
public struct MacPermissions: Sendable {
    public var readable: Bool
    public var grants: [MacGrant]

    public init(readable: Bool, grants: [MacGrant]) { self.readable = readable; self.grants = grants }

    public static func load(_ home: Home) -> MacPermissions {
        let dbs = [home("Library/Application Support/com.apple.TCC/TCC.db"), "/Library/Application Support/com.apple.TCC/TCC.db"]
        let results = dbs.map(read)
        // Screen recording lives in the system database and folders in the user one, so both must open.
        return .init(readable: results.allSatisfy { $0 != nil }, grants: results.compactMap { $0 }.flatMap { $0 })
    }

    static func read(_ path: String) -> [MacGrant]? {
        var db: OpaquePointer?, st: OpaquePointer?
        defer { sqlite3_finalize(st); sqlite3_close(db) }
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              sqlite3_prepare_v2(db, "SELECT service, client, auth_value, indirect_object_identifier FROM access", -1, &st, nil) == SQLITE_OK
        else { return nil }
        var out: [MacGrant] = []
        while true {
            let rc = sqlite3_step(st)
            if rc == SQLITE_DONE { return out }
            guard rc == SQLITE_ROW else { return nil }
            func s(_ i: Int32) -> String? { sqlite3_column_text(st, i).map { String(cString: $0) } }
            out.append(.init(service: s(0) ?? "", client: s(1) ?? "", auth: Int(sqlite3_column_int(st, 2)), target: s(3)))
        }
    }

    static let names: [(service: String, name: String, level: Level)] = [
        ("kTCCServiceScreenCapture", "Record the screen", .high),
        ("kTCCServiceAccessibility", "Control the Mac (Accessibility)", .high),
        ("kTCCServiceSystemPolicyAllFiles", "Full Disk Access", .high),
        ("kTCCServiceListenEvent", "Monitor the keyboard", .high),
        ("kTCCServicePostEvent", "Send keystrokes and clicks", .high),
        ("kTCCServiceAudioCapture", "Record system audio", .high),
        ("kTCCServiceMicrophone", "Microphone", .notice),
        ("kTCCServiceCamera", "Camera", .notice),
        ("kTCCServiceSystemPolicyDesktopFolder", "Desktop folder", .notice),
        ("kTCCServiceSystemPolicyDocumentsFolder", "Documents folder", .notice),
        ("kTCCServiceSystemPolicyDownloadsFolder", "Downloads folder", .notice),
        ("kTCCServiceFileProviderDomain", "Cloud storage folders", .notice),
        ("kTCCServiceSystemPolicyRemovableVolumes", "External drives", .notice),
        ("kTCCServiceSystemPolicyNetworkVolumes", "Network drives", .notice),
        ("kTCCServiceSystemPolicyAppData", "Data from other apps", .notice),
        ("kTCCServiceSystemPolicyAppBundles", "Change other apps", .notice),
        ("kTCCServiceAppleEvents", "Automate other apps", .notice),
        ("kTCCServiceCalendar", "Calendar", .notice),
        ("kTCCServiceReminders", "Reminders", .notice),
        ("kTCCServiceAddressBook", "Contacts", .notice),
        ("kTCCServicePhotos", "Photos", .notice),
        ("kTCCServiceSpeechRecognition", "Speech recognition", .ok),
        ("kTCCServiceBluetoothAlways", "Bluetooth", .ok),
    ]

    /// Findings for every client whose bundle ID or path starts with one of `clients`.
    func findings(clients: [String], app: String, bundlePath: String?) -> [Finding] {
        guard readable else {
            let asks = bundlePath.map(Self.declared) ?? []
            return [Finding(.system, .unknown, short: "Can't tell yet", "\(app): macOS permissions not visible",
                asks.isEmpty ? "Give AI Privacy Checker Full Disk Access to see screen, mic and folder grants."
                             : "The app is built to request: \(list(asks, max: 12)). Whether you allowed them is hidden until AI Privacy Checker has Full Disk Access.",
                evidence: .unreadable, fix: "System Settings > Privacy & Security > Full Disk Access > add AI Privacy Checker")]
        }
        let mine = grants.filter { g in clients.contains { g.client.lowercased().hasPrefix($0.lowercased()) } }
        let out: [Finding] = Self.names.compactMap { s in
            let hits = mine.filter { $0.service == s.service && $0.allowed }
            guard !hits.isEmpty else { return nil }
            let targets = Set(hits.compactMap { $0.target }).subtracting(["UNUSED"]).sorted()
            return Finding(.system, s.level, short: s.name.components(separatedBy: " (")[0], "\(app): \(s.name)",
                           targets.isEmpty ? "Allowed for \(list(Set(hits.map(\.client)).sorted()))." : "Can control \(list(targets)).",
                           evidence: .macOS, source: "System Settings > Privacy & Security",
                           fix: "Turn it off in System Settings > Privacy & Security").tracked("mac:" + s.name, targets, "app it can control")
        }
        if out.isEmpty {
            return [Finding(.system, .ok, short: "None granted", "\(app): no macOS permissions granted", evidence: .macOS)]
        }
        return out
    }

    static func declared(_ bundlePath: String) -> [String] {
        let labels = ["NSScreenCaptureUsageDescription": "screen", "NSAudioCaptureUsageDescription": "system audio",
                      "NSMicrophoneUsageDescription": "microphone", "NSCameraUsageDescription": "camera",
                      "NSAppleEventsUsageDescription": "control of other apps", "NSDesktopFolderUsageDescription": "Desktop",
                      "NSDocumentsFolderUsageDescription": "Documents", "NSDownloadsFolderUsageDescription": "Downloads",
                      "NSCalendarsUsageDescription": "calendar", "NSRemindersUsageDescription": "reminders",
                      "NSContactsUsageDescription": "contacts", "NSPhotoLibraryUsageDescription": "photos",
                      "NSLocationUsageDescription": "location", "NSLocalNetworkUsageDescription": "local network"]
        let info = NSDictionary(contentsOfFile: bundlePath + "/Contents/Info.plist") as? [String: Any] ?? [:]
        return labels.filter { info[$0.key] != nil }.map(\.value).sorted()
    }
}
