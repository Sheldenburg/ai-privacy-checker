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

// Zooming sets real sizes instead of using scaleEffect. A scaled page no longer lines up with the screen's pixels,
// which makes text blurry on a screen that isn't Retina.

private struct ZoomKey: EnvironmentKey { static let defaultValue = 1.0 }
extension EnvironmentValues {
    var zoom: Double {
        get { self[ZoomKey.self] }
        set { self[ZoomKey.self] = newValue }
    }
}

private struct ZoomFont: ViewModifier {
    @Environment(\.zoom) private var zoom
    let style: Font.TextStyle
    let weight: Font.Weight?
    func body(content: Content) -> some View { content.font(font) }

    private var font: Font {
        guard zoom != 1 else { return weight.map { Font.system(style).weight($0) } ?? .system(style) }
        let native: NSFont.TextStyle = switch style {
        case .title: .title1
        case .title2: .title2
        case .title3: .title3
        case .headline: .headline
        case .subheadline: .subheadline
        case .callout: .callout
        case .caption: .caption1
        default: .body
        }
        return .system(size: NSFont.preferredFont(forTextStyle: native).pointSize * zoom, weight: weight ?? (style == .headline ? .bold : .regular))
    }
}

/// macOS draws controls in fixed sizes, so they move up one size when the text is much larger.
private struct ZoomControls: ViewModifier {
    @Environment(\.zoom) private var zoom
    let small: Bool
    func body(content: Content) -> some View {
        content.controlSize(zoom >= 1.25 ? (small ? .regular : .large) : (small ? .small : .regular))
            // At actual size, macOS picks the small label itself.
            .transformEnvironment(\.font) { if small, zoom != 1 { $0 = .system(size: NSFont.smallSystemFontSize * zoom) } }
    }
}

private struct ZoomFrame: ViewModifier {
    @Environment(\.zoom) private var zoom
    let width: CGFloat?, maxWidth: CGFloat?
    func body(content: Content) -> some View {
        content.frame(width: width.map { $0 * zoom }).frame(maxWidth: maxWidth.map { $0 * zoom }, alignment: .leading)
    }
}

private struct ZoomIndent: ViewModifier {
    @Environment(\.zoom) private var zoom
    let width: CGFloat
    func body(content: Content) -> some View { content.padding(.leading, width * zoom) }
}

extension View {
    /// Draws a page at this zoom. Inside it, use the modifiers below in place of `font`, `controlSize` and fixed widths.
    func zoomed(_ zoom: Double) -> some View { font(zoom == 1 ? nil : .system(size: 13 * zoom)).zoomControls().environment(\.zoom, zoom) }
    func zoomFont(_ style: Font.TextStyle, _ weight: Font.Weight? = nil) -> some View { modifier(ZoomFont(style: style, weight: weight)) }
    func zoomControls(small: Bool = false) -> some View { modifier(ZoomControls(small: small)) }
    func zoomFrame(width: CGFloat? = nil, maxWidth: CGFloat? = nil) -> some View { modifier(ZoomFrame(width: width, maxWidth: maxWidth)) }
    func zoomIndent(_ width: CGFloat) -> some View { modifier(ZoomIndent(width: width)) }
}
