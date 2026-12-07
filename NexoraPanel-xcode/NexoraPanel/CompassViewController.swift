import UIKit
import CoreLocation

/// Shows a real, functional compass. When the user holds the device pointing
/// at ~50 ° (NE) for 1.5 s the hidden Nexora panel slides in.
final class CompassViewController: UIViewController, CLLocationManagerDelegate {

    // MARK: – Constants
    private let unlockHeading: Double = 50          // degrees
    private let unlockTolerance: Double = 15        // ± degrees (wider zone)
    private let unlockHoldDuration: TimeInterval = 1.0  // faster unlock

    // Triple-tap state
    private var tapCount = 0
    private var tapTimer: Timer?

    // MARK: – State
    private let lm = CLLocationManager()
    private var currentHeading: Double = 0
    private var holdStartTime: Date?
    private var unlocked = false
    private var heldLong = false

    // MARK: – UI
    private var compassView: CompassRingView!
    private var headingLabel: UILabel!
    private var cardinalLabel: UILabel!
    private var northLabel: UILabel!
    private var glowRing: UIView!

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        buildUI()
        startLocation()
    }

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }

    // MARK: – Build UI

    private func buildUI() {
        // Background gradient
        let grad = CAGradientLayer()
        grad.frame = view.bounds
        grad.colors = [UIColor(white: 0.06, alpha: 1).cgColor,
                        UIColor.black.cgColor]
        grad.locations = [0, 1]
        view.layer.insertSublayer(grad, at: 0)

        let cx = view.bounds.midX
        let cy = view.bounds.midY
        let r: CGFloat = min(view.bounds.width, view.bounds.height) * 0.38

        // Outer glow ring (pulses when in unlock zone)
        glowRing = UIView(frame: CGRect(x: cx - r - 12, y: cy - r - 12,
                                        width: (r + 12) * 2, height: (r + 12) * 2))
        glowRing.layer.cornerRadius = r + 12
        glowRing.layer.borderWidth = 2
        glowRing.layer.borderColor = UIColor(red: 1, green: 0.84, blue: 0, alpha: 0).cgColor
        glowRing.backgroundColor = .clear
        view.addSubview(glowRing)

        // Compass ring
        compassView = CompassRingView(frame: CGRect(x: cx - r, y: cy - r,
                                                     width: r * 2, height: r * 2))
        view.addSubview(compassView)

        // North indicator dot at top center
        northLabel = UILabel()
        northLabel.text = "▲"
        northLabel.textColor = UIColor(red: 1, green: 0.25, blue: 0.25, alpha: 1)
        northLabel.font = .systemFont(ofSize: 22, weight: .heavy)
        northLabel.sizeToFit()
        northLabel.center = CGPoint(x: cx, y: cy - r - 28)
        view.addSubview(northLabel)

        // Heading number
        headingLabel = UILabel()
        headingLabel.text = "0°"
        headingLabel.textColor = .white
        headingLabel.font = .monospacedDigitSystemFont(ofSize: 46, weight: .thin)
        headingLabel.textAlignment = .center
        headingLabel.frame = CGRect(x: cx - 80, y: cy - 30, width: 160, height: 60)
        view.addSubview(headingLabel)

        // Cardinal text
        cardinalLabel = UILabel()
        cardinalLabel.text = "N"
        cardinalLabel.textColor = UIColor(white: 0.5, alpha: 1)
        cardinalLabel.font = .systemFont(ofSize: 18, weight: .medium)
        cardinalLabel.textAlignment = .center
        cardinalLabel.frame = CGRect(x: cx - 60, y: cy + 30, width: 120, height: 24)
        view.addSubview(cardinalLabel)

        // "Compass" title at top
        let title = UILabel()
        let compassAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: UIColor(white: 0.6, alpha: 1),
            .kern: 4.0
        ]
        title.attributedText = NSAttributedString(string: "COMPASS", attributes: compassAttrs)
        title.textAlignment = .center
        title.frame = CGRect(x: 0, y: 60, width: view.bounds.width, height: 24)
        view.addSubview(title)

        // Triple-tap gesture recognizer (easy unlock for clients)
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        view.addGestureRecognizer(tap)
    }

    @objc private func handleTap() {
        guard !unlocked else { return }
        tapTimer?.invalidate()
        tapCount += 1
        if tapCount >= 3 {
            tapCount = 0
            triggerUnlock()
            return
        }
        tapTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { [weak self] _ in
            self?.tapCount = 0
        }
    }

    // MARK: – Location

    private func startLocation() {
        lm.delegate = self
        lm.desiredAccuracy = kCLLocationAccuracyBest
        if CLLocationManager.authorizationStatus() == .notDetermined {
            lm.requestWhenInUseAuthorization()
        } else {
            lm.startUpdatingHeading()
        }
    }

    func locationManager(_ manager: CLLocationManager,
                         didChangeAuthorization status: CLAuthorizationStatus) {
        if status == .authorizedWhenInUse || status == .authorizedAlways {
            manager.startUpdatingHeading()
        }
    }

    func locationManager(_ manager: CLLocationManager,
                         didUpdateHeading newHeading: CLHeading) {
        guard !unlocked else { return }

        let deg = newHeading.magneticHeading
        currentHeading = deg

        // Rotate compass ring (ring rotates opposite to heading so N always points up)
        let angle = CGFloat(-deg * .pi / 180)
        UIView.animate(withDuration: 0.1, delay: 0,
                       options: [.curveLinear, .beginFromCurrentState]) {
            self.compassView.transform = CGAffineTransform(rotationAngle: angle)
        }

        headingLabel.text = String(format: "%.0f°", deg)
        cardinalLabel.text = cardinalString(for: deg)

        // Check unlock zone
        let diff = abs(deg - unlockHeading)
        let inZone = diff < unlockTolerance || diff > 360 - unlockTolerance

        if inZone {
            if holdStartTime == nil { holdStartTime = Date() }
            let elapsed = Date().timeIntervalSince(holdStartTime!)

            // Pulse glow
            let progress = CGFloat(min(elapsed / unlockHoldDuration, 1.0))
            glowRing.layer.borderColor = UIColor(red: 1, green: 0.84, blue: 0,
                                                  alpha: progress * 0.8).cgColor

            if elapsed >= unlockHoldDuration && !heldLong {
                heldLong = true
                triggerUnlock()
            }
        } else {
            holdStartTime = nil
            heldLong = false
            glowRing.layer.borderColor = UIColor(red: 1, green: 0.84, blue: 0, alpha: 0).cgColor
        }
    }

    // MARK: – Unlock

    private func triggerUnlock() {
        unlocked = true
        lm.stopUpdatingHeading()

        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()

        // Flash white then slide out
        UIView.animate(withDuration: 0.12, animations: {
            self.view.alpha = 0
        }) { _ in
            let nexora = ViewController()
            nexora.modalPresentationStyle = .fullScreen
            nexora.modalTransitionStyle = .crossDissolve
            self.present(nexora, animated: true) {
                // Reset so if they come back compass works again
                self.view.alpha = 1
                self.unlocked = false
                self.holdStartTime = nil
                self.heldLong = false
                self.lm.startUpdatingHeading()
            }
        }
    }

    // MARK: – Helpers

    private func cardinalString(for deg: Double) -> String {
        let dirs = ["N","NNE","NE","ENE","E","ESE","SE","SSE",
                    "S","SSW","SW","WSW","W","WNW","NW","NNW"]
        let idx = Int((deg / 22.5).rounded()) % 16
        return dirs[idx]
    }
}

// MARK: – CompassRingView

/// Draws the compass rose: tick marks and cardinal labels.
final class CompassRingView: UIView {

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
    }
    required init?(coder: NSCoder) { super.init(coder: coder) }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let cx = rect.midX, cy = rect.midY
        let r = min(rect.width, rect.height) / 2 - 4

        // Outer ring
        ctx.setStrokeColor(UIColor(white: 0.55, alpha: 1).cgColor)
        ctx.setLineWidth(1.5)
        ctx.addArc(center: CGPoint(x: cx, y: cy), radius: r,
                   startAngle: 0, endAngle: .pi * 2, clockwise: false)
        ctx.strokePath()

        // Inner ring
        ctx.setStrokeColor(UIColor(white: 0.25, alpha: 1).cgColor)
        ctx.addArc(center: CGPoint(x: cx, y: cy), radius: r * 0.6,
                   startAngle: 0, endAngle: .pi * 2, clockwise: false)
        ctx.strokePath()

        // Tick marks every 5°
        for i in 0..<72 {
            let angle = CGFloat(i) * .pi * 2 / 72 - .pi / 2
            let isMajor = i % 9 == 0   // every 45°
            let isMed   = i % 3 == 0   // every 15°
            let inR = isMajor ? r * 0.72 : (isMed ? r * 0.80 : r * 0.86)
            let outR = r * 0.97
            let lw: CGFloat = isMajor ? 2.5 : (isMed ? 1.5 : 0.8)
            let col = isMajor ? UIColor(white: 1.0, alpha: 1) :
                      isMed   ? UIColor(white: 0.70, alpha: 1) :
                                 UIColor(white: 0.40, alpha: 1)
            ctx.setStrokeColor(col.cgColor)
            ctx.setLineWidth(lw)
            ctx.move(to: CGPoint(x: cx + inR * cos(angle), y: cy + inR * sin(angle)))
            ctx.addLine(to: CGPoint(x: cx + outR * cos(angle), y: cy + outR * sin(angle)))
            ctx.strokePath()
        }

        // Cardinal letters
        let cardinals: [(String, Double, UIColor)] = [
            ("N", 0,   UIColor(red: 1, green: 0.25, blue: 0.25, alpha: 1)),
            ("E", 90,  UIColor(white: 0.85, alpha: 1)),
            ("S", 180, UIColor(white: 0.85, alpha: 1)),
            ("W", 270, UIColor(white: 0.85, alpha: 1)),
        ]
        for (letter, deg, color) in cardinals {
            let angle = CGFloat((deg - 90) * .pi / 180)
            let labelR = r * 0.56
            let pt = CGPoint(x: cx + labelR * cos(angle), y: cy + labelR * sin(angle))
            let attr: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 16, weight: .heavy),
                .foregroundColor: color
            ]
            let str = NSAttributedString(string: letter, attributes: attr)
            let size = str.size()
            str.draw(at: CGPoint(x: pt.x - size.width / 2, y: pt.y - size.height / 2))
        }

        // Needle — red for North, white for South
        let needleW: CGFloat = 5
        ctx.saveGState()
        ctx.translateBy(x: cx, y: cy)

        // North half (red, pointing up = angle -π/2)
        ctx.setFillColor(UIColor(red: 1, green: 0.22, blue: 0.22, alpha: 1).cgColor)
        let northPath = CGMutablePath()
        northPath.move(to: CGPoint(x: 0, y: -(r * 0.52)))
        northPath.addLine(to: CGPoint(x: -needleW / 2, y: 0))
        northPath.addLine(to: CGPoint(x: needleW / 2, y: 0))
        northPath.closeSubpath()
        ctx.addPath(northPath)
        ctx.fillPath()

        // South half (white)
        ctx.setFillColor(UIColor(white: 0.9, alpha: 1).cgColor)
        let southPath = CGMutablePath()
        southPath.move(to: CGPoint(x: 0, y: r * 0.52))
        southPath.addLine(to: CGPoint(x: -needleW / 2, y: 0))
        southPath.addLine(to: CGPoint(x: needleW / 2, y: 0))
        southPath.closeSubpath()
        ctx.addPath(southPath)
        ctx.fillPath()

        // Center dot
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.addArc(center: .zero, radius: 5, startAngle: 0, endAngle: .pi * 2, clockwise: false)
        ctx.fillPath()
        ctx.restoreGState()
    }
}
