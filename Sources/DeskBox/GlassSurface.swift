import AppKit

/// Keep the foreground in AppKit's glass hierarchy so text and symbols adapt
/// together with the backdrop. Only the neutral backing changes with the slider.
final class GlassSurface: NSView {
    let glass = NSGlassEffectView()
    private var transparency = 100

    init(frame: CGRect, content: NSView) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerCurve = .continuous
        layer?.cornerRadius = 22
        glass.frame = bounds
        glass.autoresizingMask = [.width, .height]
        glass.style = .regular
        glass.cornerRadius = 22
        glass.contentView = content
        addSubview(glass)
    }

    required init?(coder: NSCoder) { fatalError() }

    func setTransparency(_ percent: Int) {
        transparency = max(0, min(100, percent))
        updateBacking()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBacking()
    }

    private func updateBacking() {
        let strength = 1 - CGFloat(transparency) / 100
        effectiveAppearance.performAsCurrentDrawingAppearance {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer?.backgroundColor =
                NSColor.windowBackgroundColor.withAlphaComponent(strength * strength).cgColor
            CATransaction.commit()
        }
    }
}
