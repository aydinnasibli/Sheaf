import AppKit

/// The pointer over the pages while a highlighter is picked: a see-through
/// dot of its color with a darker rim, like the tip of a marker. It points
/// from its middle, marked with a small dot.
enum PenCursor {
    /// Across, in points: about a line of text at a comfortable size.
    static let diameter: CGFloat = 20

    private static var cursors: [HighlightKind: NSCursor] = [:]

    static func cursor(for kind: HighlightKind) -> NSCursor {
        if let made = cursors[kind] { return made }
        let cursor = NSCursor(image: image(for: kind), hotSpot: NSPoint(x: diameter / 2, y: diameter / 2))
        cursors[kind] = cursor
        return cursor
    }

    static func isPenCursor(_ cursor: NSCursor) -> Bool {
        cursors.values.contains { $0 === cursor }
    }

    /// Drawn when shown, so it's sharp on any screen.
    static func image(for kind: HighlightKind) -> NSImage {
        NSImage(size: NSSize(width: diameter, height: diameter), flipped: false) { rect in
            let color = kind.pageColor
            let rim = Theme.edge(of: color)
            // A thin light ring outside the rim, so the dot shows on dark
            // pages and on a highlight of its own color too.
            let halo = NSBezierPath(ovalIn: rect.insetBy(dx: 0.75, dy: 0.75))
            halo.lineWidth = 1.5
            NSColor.white.withAlphaComponent(0.9).setStroke()
            halo.stroke()

            let dot = NSBezierPath(ovalIn: rect.insetBy(dx: 2, dy: 2))
            color.withAlphaComponent(0.55).setFill()
            dot.fill()
            dot.lineWidth = 1.5
            rim.setStroke()
            dot.stroke()

            rim.setFill()
            NSBezierPath(ovalIn: NSRect(x: rect.midX - 1.25, y: rect.midY - 1.25, width: 2.5, height: 2.5)).fill()
            return true
        }
    }
}
