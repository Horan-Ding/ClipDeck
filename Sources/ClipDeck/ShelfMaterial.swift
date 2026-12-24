import AppKit

@MainActor enum ShelfMaterial {
    static func makeSurface(containing content: NSView, strength: Double) -> NSView {
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .clear
            glass.cornerRadius = ShelfLayout.cornerRadius
            glass.contentView = content
            update(glass, strength: strength)
            return glass
        }
        let effect = NSVisualEffectView()
        effect.material = .sidebar
        effect.blendingMode = .behindWindow
        // Direct paste gives keyboard focus back while the shelf is still visible.
        effect.state = .active
        effect.maskImage = roundedMask
        effect.wantsLayer = true
        effect.layer?.cornerRadius = ShelfLayout.cornerRadius
        effect.layer?.masksToBounds = true

        let tint = ShelfTintView(frame: effect.bounds)
        tint.autoresizingMask = [.width, .height]
        effect.addSubview(tint)
        content.frame = effect.bounds
        content.autoresizingMask = [.width, .height]
        effect.addSubview(content)
        update(effect, strength: strength)
        return effect
    }

    static func update(_ surface: NSView, strength: Double) {
        let density = min(1, max(0, strength))
        if #available(macOS 26.0, *), let glass = surface as? NSGlassEffectView {
            let tintAlpha = density * 0.65 + 0.30 * density * density * density
            glass.tintColor = NSColor.windowBackgroundColor.withAlphaComponent(tintAlpha)
            return
        }
        // The tint sits above the blur. Keep at least half of the blurred backdrop
        // visible at maximum density.
        let tintAlpha = density * 0.35 + 0.15 * density * density * density
        let tint = surface.subviews.first { $0 is ShelfTintView } as? ShelfTintView
        tint?.tintAlpha = tintAlpha
    }

    private static let roundedMask: NSImage = {
        let radius = ShelfLayout.cornerRadius
        let length = radius * 2 + 1
        let image = NSImage(size: NSSize(width: length, height: length), flipped: false) { rect in
            NSColor.white.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }()
}

final class ShelfTintView: NSView {
    var tintAlpha: CGFloat = 0 {
        didSet { needsDisplay = true }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.withAlphaComponent(tintAlpha).setFill()
        dirtyRect.fill()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
