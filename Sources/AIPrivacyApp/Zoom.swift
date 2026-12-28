import SwiftUI

/// How large the report window's content is drawn. The menu bar panel and toolbar keep their size.
enum Zoom {
    static let key = "zoom"
    static let steps = [0.75, 0.9, 1, 1.1, 1.25, 1.5]
    static func larger(_ z: Double) -> Double { steps.first { $0 > z + 0.001 } ?? steps.last! }
    static func smaller(_ z: Double) -> Double { steps.last { $0 < z - 0.001 } ?? steps[0] }
}

/// Zoom In, Zoom Out and Actual Size in the View menu.
struct ZoomCommands: Commands {
    @AppStorage(Zoom.key) private var zoom = 1.0
    var body: some Commands {
        CommandGroup(before: .toolbar) {
            Button("Actual Size") { zoom = 1 }.keyboardShortcut("0", modifiers: .command).disabled(zoom == 1)
            Button("Zoom In") { zoom = Zoom.larger(zoom) }.keyboardShortcut("+", modifiers: .command).disabled(zoom >= Zoom.steps.last!)
            Button("Zoom Out") { zoom = Zoom.smaller(zoom) }.keyboardShortcut("-", modifiers: .command).disabled(zoom <= Zoom.steps[0])
        }
    }
}

/// Lays the content out in a proportionally smaller or larger space, so text wraps to the window at any zoom.
private struct ZoomLayout: Layout {
    let zoom: Double
    func sizeThatFits(proposal p: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let s = subviews[0].sizeThatFits(inner(p))
        return CGSize(width: s.width * zoom, height: s.height * zoom)
    }
    func placeSubviews(in b: CGRect, proposal p: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: b.origin, proposal: inner(p))
    }
    private func inner(_ p: ProposedViewSize) -> ProposedViewSize { .init(width: p.width.map { $0 / zoom }, height: p.height.map { $0 / zoom }) }
}

extension View {
    func zoomed(_ zoom: Double) -> some View {
        ZoomLayout(zoom: zoom) { scaleEffect(zoom, anchor: .topLeading) }
    }
}
