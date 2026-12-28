import Foundation
import PrivacyCore

let args = CommandLine.arguments.dropFirst()
if args.contains("--help") || args.contains("-h") {
    print("""
    ./scan                 open the results in a window
    ./scan --text          print what each AI tool on this Mac can access
    ./scan --text <tool>   print one tool in full, for example: ./scan --text claude-code
    ./scan --json          print the full report as JSON

    Read-only. Makes no network connections and never prints secret values.
    """)
    exit(0)
}
let report = Scanner().run()
if args.contains("--json") {
    let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]; e.dateEncodingStrategy = .iso8601
    print(String(decoding: try e.encode(report), as: UTF8.self))
    exit(0)
}
let mark: [Level: String] = [.high: "!!", .notice: " !", .unknown: " ?", .ok: "ok"]
let wanted = args.first { !$0.hasPrefix("-") }
if let wanted, !report.tools.contains(where: { $0.id == wanted }) {
    print("No tool called \(wanted). Found: \(report.tools.map(\.id).joined(separator: ", "))"); exit(1)
}
for t in report.tools where wanted == nil || t.id == wanted {
    print("\n\(t.name)  [\(t.id)]\(t.presence == .leftover ? "  not installed, settings left behind" : t.running ? "  running" : "")")
    for c in Category.allCases {
        let f = t.findings(in: c)
        for x in wanted == nil ? Array(f.prefix(1)) : f {
            print("  \(mark[x.level]!) \(c.short.padding(toLength: 13, withPad: " ", startingAt: 0)) \(x.title)")
            if wanted != nil {
                if !x.detail.isEmpty { print("       \(x.detail)") }
                print("       [\(x.evidence.label)\(x.source.map { ": " + $0 } ?? "")]\(x.fix.map { "  Fix: " + $0 } ?? "")")
            }
        }
    }
    if wanted != nil {
        for f in t.folders { print("  read: \(f.read.label), write: \(f.write.label)  \(f.path)\(f.exists ? "" : " (gone)")") }
    }
}
if !report.canReadMacPermissions { print("\nCheck screen, mic and folder permissions in System Settings > Privacy & Security, or run ./scan and open Mac permissions.") }
