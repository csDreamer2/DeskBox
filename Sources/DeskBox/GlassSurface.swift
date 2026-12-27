import AppKit

/// Native refraction with a separately adjustable backing and a fine specular edge.
/// The title and file grid stay outside this layer so opacity never changes hit testing.
final class GlassSurface: NSView {
    private let glass = NSGlassEffectView()
    private let finish = NSView()
    private let sheen = CAGradientLayer()
    private let rim = CAGradientLayer()
    private let outline = CAShapeLayer()
    private let radius: CGFloat = 20

    override init(frame: CGRect) {
        super.init(frame: frame)
        glass.style = .clear
        glass.cornerRadius = radius
        glass.frame = bounds
        glass.autoresizingMask = [.width, .height]
        finish.wantsLayer = true
        finish.layer?.cornerRadius = radius
        finish.layer?.cornerCurve = .continuous
        finish.layer?.masksToBounds = true
        glass.contentView = finish
        addSubview(glass)
        for gradient in [sheen, rim] {
            gradient.startPoint = CGPoint(x: 0, y: 1)
            gradient.endPoint = CGPoint(x: 0.82, y: 0)
            finish.layer?.addSublayer(gradient)
        }
        sheen.colors = [
            NSColor.white.withAlphaComponent(0.17).cgColor, NSColor.clear.cgColor,
            NSColor.systemBlue.withAlphaComponent(0.055).cgColor,
        ]
        sheen.locations = [0, 0.48, 1]
        rim.colors = [0.78, 0.12, 0.04, 0.52].map { NSColor.white.withAlphaComponent($0).cgColor }
        rim.locations = [0, 0.36, 0.65, 1]
        outline.fillColor = nil
        outline.strokeColor = NSColor.white.cgColor
        outline.lineWidth = 1.25
        rim.mask = outline
    }

    required init?(coder: NSCoder) { fatalError() }

    func setTransparency(_ percent: Int) {
        let fraction = CGFloat(max(0, min(100, percent))) / 100
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        finish.layer?.backgroundColor =
            NSColor(srgbRed: 0.085, green: 0.125, blue: 0.19, alpha: 1 - fraction).cgColor
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sheen.frame = bounds
        rim.frame = bounds
        outline.frame = bounds
        outline.path = CGPath(
            roundedRect: bounds.insetBy(dx: 0.7, dy: 0.7),
            cornerWidth: radius, cornerHeight: radius, transform: nil)
        CATransaction.commit()
    }
}
