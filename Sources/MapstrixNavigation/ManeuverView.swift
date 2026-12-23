#if canImport(UIKit)
import MapstrixCoreNavigation
import UIKit

/// Draws the turn arrow for a banner (Mapstrix's own vector drawing, same as the Android SDK): straight,
/// slight/normal/sharp turns, U-turns, roundabouts with the exit angle, and arrival. Like Mapbox's `ManeuverView`.
open class ManeuverView: UIView {
    public var primaryColor: UIColor = .white { didSet { setNeedsDisplay() } }

    public var visualInstruction: VisualInstruction? {
        didSet {
            set(type: visualInstruction?.maneuverType?.rawValue, modifier: visualInstruction?.maneuverDirection?.rawValue,
                degrees: visualInstruction?.finalHeading, drivingSide: visualInstruction?.drivingSide?.rawValue ?? drivingSide)
        }
    }

    private var type: String?
    private var modifier: String?
    private var degrees: Double?
    public var drivingSide = "left"

    public override init(frame: CGRect) { super.init(frame: frame); isOpaque = false; contentMode = .redraw }
    public required init?(coder: NSCoder) { super.init(coder: coder); isOpaque = false; contentMode = .redraw }

    /// Set the maneuver directly: `type` and `modifier` as in Directions banners.
    public func set(type: String?, modifier: String?, degrees: Double? = nil, drivingSide: String = "left") {
        self.type = type
        self.modifier = modifier
        self.degrees = degrees
        self.drivingSide = drivingSide
        accessibilityLabel = [type, modifier].compactMap { $0 }.joined(separator: " ")
        setNeedsDisplay()
    }

    /// Direction of travel after the maneuver, in degrees: 0 ahead, positive to the right.
    private func angle(for modifier: String?) -> Double {
        switch modifier {
        case "uturn": return 180
        case "sharp right": return 135
        case "right": return 90
        case "slight right": return 40
        case "sharp left": return -135
        case "left": return -90
        case "slight left": return -40
        default: return 0
        }
    }

    open override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let s = min(bounds.width, bounds.height)
        guard s > 0 else { return }
        ctx.translateBy(x: (bounds.width - s) / 2, y: (bounds.height - s) / 2)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.setLineWidth(s * 0.1)
        ctx.setStrokeColor(primaryColor.cgColor)
        ctx.setFillColor(primaryColor.cgColor)
        switch type {
        case "arrive": drawArrive(ctx, s)
        case "roundabout", "rotary", "roundabout turn", "exit roundabout", "exit rotary": drawRoundabout(ctx, s)
        default: modifier == "uturn" ? drawUturn(ctx, s) : drawTurn(ctx, s, angle(for: modifier))
        }
    }

    private func drawTurn(_ c: CGContext, _ s: CGFloat, _ angle: Double) {
        let jx = s * 0.5, jy = s * 0.55
        let rad = angle * .pi / 180
        let len = s * 0.32
        let ex = jx + CGFloat(sin(rad)) * len, ey = jy - CGFloat(cos(rad)) * len
        c.move(to: CGPoint(x: jx, y: s * 0.92)); c.addLine(to: CGPoint(x: jx, y: jy)); c.addLine(to: CGPoint(x: ex, y: ey))
        c.strokePath()
        arrowHead(c, ex, ey, angle, s)
    }

    private func drawUturn(_ c: CGContext, _ s: CGFloat) {
        // Turn towards the centre of the road: right in the UK (left-hand traffic), left elsewhere.
        let dir: CGFloat = drivingSide == "left" ? 1 : -1
        let x1 = s * (0.5 - 0.14 * dir), x2 = s * (0.5 + 0.14 * dir)
        let top = s * 0.25, r = s * 0.14
        c.move(to: CGPoint(x: x1, y: s * 0.9))
        c.addLine(to: CGPoint(x: x1, y: top + r))
        c.addArc(center: CGPoint(x: s * 0.5, y: top + r), radius: r, startAngle: dir > 0 ? .pi : 0, endAngle: dir > 0 ? 0 : .pi, clockwise: dir < 0)
        c.addLine(to: CGPoint(x: x2, y: s * 0.62))
        c.strokePath()
        arrowHead(c, x2, s * 0.66, 180, s)
    }

    private func drawRoundabout(_ c: CGContext, _ s: CGFloat) {
        let cx = s * 0.5, cy = s * 0.5, r = s * 0.17
        // The whole island faintly, then the path driven around it in full strength.
        c.saveGState()
        c.setAlpha(0.35)
        c.strokeEllipse(in: CGRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r))
        c.restoreGState()
        // UK roundabouts run clockwise (seen from above); `degrees` is how far round the exit is.
        let clockwise = drivingSide == "left"
        let turned = CGFloat(min(max(degrees ?? (180 + angle(for: modifier)), 10), 350))
        // Screen angles (y down): 0 = east, 90 = south; increasing angles run clockwise on screen.
        let sweep = (clockwise ? turned : -turned) * .pi / 180
        let start = CGFloat.pi / 2
        c.move(to: CGPoint(x: cx, y: s * 0.94))
        c.addLine(to: CGPoint(x: cx, y: cy + r))
        // In UIKit's flipped coordinates, `clockwise: false` draws clockwise on screen.
        c.addArc(center: CGPoint(x: cx, y: cy), radius: r, startAngle: start, endAngle: start + sweep, clockwise: !clockwise)
        let exit = Double(start + sweep)
        let bx = cx + CGFloat(cos(exit)) * r, by = cy + CGFloat(sin(exit)) * r
        let ex = cx + CGFloat(cos(exit)) * r * 1.75, ey = cy + CGFloat(sin(exit)) * r * 1.75
        c.addLine(to: CGPoint(x: ex, y: ey))
        c.strokePath()
        let heading = atan2(Double(ex - bx), Double(-(ey - by))) * 180 / .pi
        arrowHead(c, ex, ey, heading, s)
    }

    private func drawArrive(_ c: CGContext, _ s: CGFloat) {
        let cx = s * 0.5, cy = s * 0.4, r = s * 0.2
        let pin = UIBezierPath(ovalIn: CGRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r))
        let point = UIBezierPath()
        point.move(to: CGPoint(x: cx - r * 0.85, y: cy + r * 0.5))
        point.addLine(to: CGPoint(x: cx, y: s * 0.9))
        point.addLine(to: CGPoint(x: cx + r * 0.85, y: cy + r * 0.5))
        point.close()
        pin.append(point)
        // A dot in the head so it reads as a pin; even-odd fill leaves it empty.
        let hole = UIBezierPath(ovalIn: CGRect(x: cx - r * 0.38, y: cy - r * 0.38, width: r * 0.76, height: r * 0.76))
        c.addPath(pin.cgPath)
        c.fillPath()
        c.setBlendMode(.clear)
        c.addPath(hole.cgPath)
        c.fillPath()
        c.setBlendMode(.normal)
    }

    private func arrowHead(_ c: CGContext, _ x: CGFloat, _ y: CGFloat, _ angle: Double, _ s: CGFloat) {
        let size = s * 0.2
        let rad = angle * .pi / 180
        let dx = CGFloat(sin(rad)), dy = CGFloat(-cos(rad))
        // Tip sits ahead of the line end so the round cap doesn't poke out.
        let tx = x + dx * size * 0.6, ty = y + dy * size * 0.6
        c.move(to: CGPoint(x: tx, y: ty))
        c.addLine(to: CGPoint(x: tx - dx * size - dy * size * 0.7, y: ty - dy * size + dx * size * 0.7))
        c.addLine(to: CGPoint(x: tx - dx * size + dy * size * 0.7, y: ty - dy * size - dx * size * 0.7))
        c.closePath()
        c.fillPath()
    }
}

extension ManeuverView {
    /// The turn arrow as an image, for system displays (CarPlay).
    static func image(for banner: VisualInstructionBanner, size: CGFloat, color: UIColor = .white) -> UIImage {
        let v = ManeuverView(frame: CGRect(x: 0, y: 0, width: size, height: size))
        v.primaryColor = color
        v.drivingSide = banner.drivingSide.rawValue
        v.visualInstruction = banner.primaryInstruction
        return UIGraphicsImageRenderer(size: v.bounds.size).image { _ in v.draw(v.bounds) }
    }
}
#endif
