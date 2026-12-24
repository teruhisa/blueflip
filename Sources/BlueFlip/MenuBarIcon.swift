import AppKit

/// Renders the 01B-1 "Joined Heavy Chevron" Split-Kerf Rune menu bar icon as a crisp
/// vector template image that adapts automatically to macOS Light and Dark menu bars.
enum MenuBarIcon {
    private static let connectedImage = makeImage(isConnected: true)
    private static let idleImage = makeImage(isConnected: false)

    static func image(isConnected: Bool) -> NSImage {
        isConnected ? connectedImage : idleImage
    }

    private static func makeImage(isConnected: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: true) { _ in
            // Bold left chevron (>): thick & solid when connected, thin & dimmed when idle.
            let chevron = NSBezierPath()
            chevron.move(to: NSPoint(x: 2.6, y: 4.8))
            chevron.line(to: NSPoint(x: 6.8, y: 9.0))
            chevron.line(to: NSPoint(x: 2.6, y: 13.2))
            chevron.lineWidth = isConnected ? 2.5 : 1.25
            chevron.lineCapStyle = .round
            chevron.lineJoinStyle = .round
            NSColor.black.withAlphaComponent(isConnected ? 1.0 : 0.35).setStroke()
            chevron.stroke()

            // Precision right bindrune separated by a vertical kerf.
            let rune = NSBezierPath()
            rune.move(to: NSPoint(x: 10.4, y: 2.5))
            rune.line(to: NSPoint(x: 10.4, y: 15.5))
            rune.line(to: NSPoint(x: 14.6, y: 12.0))
            rune.line(to: NSPoint(x: 10.4, y: 9.0))
            rune.line(to: NSPoint(x: 14.6, y: 6.0))
            rune.close()
            rune.lineWidth = 1.45
            rune.lineCapStyle = .round
            rune.lineJoinStyle = .round
            NSColor.black.withAlphaComponent(isConnected ? 1.0 : 0.85).setStroke()
            rune.stroke()

            return true
        }
        image.isTemplate = true
        return image
    }
}
