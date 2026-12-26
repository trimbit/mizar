import AppKit
import SwiftUI

/// The app icon at a given body size, without the transparent margin of the icon template.
struct MizarMark: View {
    let size: CGFloat

    var body: some View {
        Image(nsImage: NSApp.applicationIconImage)
            .resizable()
            .interpolation(.high)
            .frame(width: size * 1024 / 824, height: size * 1024 / 824)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// Menu bar glyphs: two stars whose light is dark, lit or joined, depending on the core state.
enum StatusGlyph {
    private static let outlines = [
        "stop.circle": StatusGlyphPaths.stopped,
        "hourglass": StatusGlyphPaths.starting,
        "sparkle": StatusGlyphPaths.ready,
        "person.badge.plus": StatusGlyphPaths.pairing,
        "play.tv.fill": StatusGlyphPaths.streaming,
        "exclamationmark.triangle": StatusGlyphPaths.attention,
    ]

    /// Template image for the value of `EngineLifecycleState.menuSymbol`.
    static func image(for symbolName: String) -> NSImage? {
        guard let outline = outlines[symbolName], let path = Path(outline)?.cgPath else {
            return NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)
        }
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.addPath(path)
            context.fillPath(using: .evenOdd)
            return true
        }
        image.isTemplate = true
        return image
    }
}
