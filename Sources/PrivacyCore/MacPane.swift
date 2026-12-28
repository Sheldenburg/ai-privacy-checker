import Foundation

/// A page in System Settings > Privacy & Security worth checking for AI tools.
public struct MacPane: Identifiable, Sendable {
    public var id: String
    public var title: String
    public var meaning: String
    public var symbol: String
    /// Info.plist keys an app must have before macOS lets it ask. Empty when any app can ask.
    var keys: [String] = []

    public var url: URL { URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?" + id)! }

    public static let all: [MacPane] = [
        .init(id: "Privacy_ScreenCapture", title: "Screen & System Audio Recording", meaning: "See everything on your screen and hear what your Mac plays.", symbol: "rectangle.dashed.badge.record"),
        .init(id: "Privacy_Accessibility", title: "Accessibility", meaning: "Click, type and control other apps for you.", symbol: "accessibility"),
        .init(id: "Privacy_AllFiles", title: "Full Disk Access", meaning: "Read almost everything, including Mail and Messages. Few tools need this.", symbol: "internaldrive"),
        .init(id: "Privacy_FilesAndFolders", title: "Files & Folders", meaning: "Open Desktop, Documents, Downloads, cloud folders and external drives.", symbol: "folder"),
        .init(id: "Privacy_Automation", title: "Automation", meaning: "Send commands to specific apps, such as Mail or your browser.", symbol: "gearshape.2", keys: ["NSAppleEventsUsageDescription"]),
        .init(id: "Privacy_ListenEvent", title: "Input Monitoring", meaning: "See what you type in any app.", symbol: "keyboard"),
        .init(id: "Privacy_Microphone", title: "Microphone", meaning: "Listen through your microphone.", symbol: "mic", keys: ["NSMicrophoneUsageDescription"]),
        .init(id: "Privacy_Camera", title: "Camera", meaning: "See through your camera.", symbol: "camera", keys: ["NSCameraUsageDescription"]),
        .init(id: "Privacy_Calendars", title: "Calendars", meaning: "Read or change your events.", symbol: "calendar", keys: ["NSCalendarsUsageDescription", "NSCalendarsFullAccessUsageDescription"]),
        .init(id: "Privacy_Contacts", title: "Contacts", meaning: "Read your contacts.", symbol: "person.crop.circle", keys: ["NSContactsUsageDescription"]),
        .init(id: "Privacy_Photos", title: "Photos", meaning: "Open your photo library.", symbol: "photo", keys: ["NSPhotoLibraryUsageDescription"]),
    ]

    /// The installed AI tools that could appear on this page.
    public func candidates(_ tools: [Tool]) -> [Tool] {
        tools.filter { t in
            guard t.presence == .installed else { return false }
            // Claude Code is a command-line tool with its own identity, so macOS can list it separately as "claude".
            if t.id == "claude-code" { return keys.isEmpty || !Set(keys).isDisjoint(with: ["NSAppleEventsUsageDescription", "NSMicrophoneUsageDescription"]) }
            guard let p = t.appPath else { return false }
            if keys.isEmpty { return true }
            let info = NSDictionary(contentsOfFile: p + "/Contents/Info.plist") as? [String: Any] ?? [:]
            return keys.contains { info[$0] != nil }
        }
    }
}
