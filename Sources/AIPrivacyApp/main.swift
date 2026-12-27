import AppKit

// `--snapshot <folder>` draws each screen to a PNG and exits, to check the layout without opening windows.
if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count {
    MainActor.assumeIsolated { Snapshot.run(to: CommandLine.arguments[i + 1]) }
} else {
    PrivacyApp.main()
}
