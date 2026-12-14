import AppKit

/// The ">>" menu bar icon, drawn in code as a template image so macOS tints it
/// for light and dark menu bars. When relaying is disabled the chevrons are
/// dimmed and crossed out.
enum MenuBarIcon {
    static let enabled = make(enabled: true)
    static let disabled = make(enabled: false)

    static func image(enabled: Bool) -> NSImage {
        enabled ? Self.enabled : Self.disabled
    }

    private static func make(enabled: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            let chevrons = NSBezierPath()
            for x in [CGFloat(3.5), 9.0] {
                chevrons.move(to: NSPoint(x: x, y: 14))
                chevrons.line(to: NSPoint(x: x + 5, y: 9))
                chevrons.line(to: NSPoint(x: x, y: 4))
            }
            chevrons.lineWidth = 2
            chevrons.lineCapStyle = .round
            chevrons.lineJoinStyle = .round

            NSColor.black.withAlphaComponent(enabled ? 1 : 0.45).setStroke()
            chevrons.stroke()

            if !enabled {
                let slash = NSBezierPath()
                slash.move(to: NSPoint(x: 2.5, y: 16))
                slash.line(to: NSPoint(x: 15.5, y: 2))
                slash.lineCapStyle = .round

                // Cut a gap around the slash so it reads clearly over the chevrons.
                NSGraphicsContext.current?.compositingOperation = .clear
                slash.lineWidth = 3.2
                slash.stroke()
                NSGraphicsContext.current?.compositingOperation = .sourceOver

                NSColor.black.setStroke()
                slash.lineWidth = 1.5
                slash.stroke()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = enabled ? "Relay enabled" : "Relay disabled"
        return image
    }
}
