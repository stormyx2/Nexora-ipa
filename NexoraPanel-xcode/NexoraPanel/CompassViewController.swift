import UIKit
import CoreLocation

/// Compass display. Hold heading near 50° for ~2 seconds to unlock the Nexora panel.
/// Triple-tap also works as a backup unlock method.
final class CompassViewController: UIViewController, CLLocationManagerDelegate {

    // MARK: – Hold-at-50 unlock state
    /// Number of consecutive valid readings inside the 50° ± 15° window needed to unlock.
    /// CLLocationManager fires heading at ~10 Hz → 20 samples ≈ 2.0 seconds.
    private let holdSamplesRequired = 20
    private var holdSampleCount = 0

    // MARK: – Triple-tap backup unlock
    private var tapCount = 0
    private var tapTimer: Timer?

    // MARK: – Shared state
    private let lm = CLLocationManager()
    private var unlocked = false

    // MARK: – UI
    private var compassView: CompassRingView!
    private var headingLabel: UILabel!
    private var cardinalLabel: UILabel!
    private var northLabel: UILabel!
    private var glowRing: UIView!

    // MARK: – Lifecycle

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
        let grad = CAGradientLayer()
        grad.frame = view.bounds
        grad.colors = [UIColor(white: 0.06, alpha: 1).cgColor, UIColor.black.cgColor]
        grad.locations = [0, 1]
        view.layer.insertSublayer(grad, at: 0)

        let cx = view.bounds.midX
        let cy = view.bounds.midY
        let r: CGFloat = min(view.bounds.width, view.bounds.height) * 0.38

        // Outer glow ring — pulses as heading approaches 50° and while holding
        glowRing = UIView(frame: CGRect(x: cx - r - 12, y: cy - r - 12,
                                        width: (r + 12) * 2, height: (r + 12) * 2))
        glowRing.layer.cornerRadius = r + 12
        glowRing.layer.borderWidth = 2
        glowRing.layer.borderColor = UIColor(red: 1, green: 0.84, blue: 0, alpha: 0).cgColor
        glowRing.backgroundColor = .clear
        glowRing.isUserInteractionEnabled = false
        view.addSubview(glowRing)

        compassView = CompassRingView(frame: CGRect(x: cx - r, y: cy - r,
                                                     width: r * 2, height: r * 2))
        compassView.isUserInteractionEnabled = false
        view.addSubview(compassView)

        northLabel = UILabel()
        northLabel.text = "▲"
        northLabel.textColor = UIColor(red: 1, green: 0.25, blue: 0.25, alpha: 1)
        northLabel.font = .systemFont(ofSize: 22, weight: .heavy)
        northLabel.sizeToFit()
        northLabel.center = CGPoint(x: cx, y: cy - r - 28)
        northLabel.isUserInteractionEnabled = false
        view.addSubview(northLabel)

        headingLabel = UILabel()
        headingLabel.text = "0°"
        headingLabel.textColor = .white
        headingLabel.font = .monospacedDigitSystemFont(ofSize: 46, weight: .thin)
        headingLabel.textAlignment = .center
        headingLabel.frame = CGRect(x: cx - 80, y: cy - 30, width: 160, height: 60)
        headingLabel.isUserInteractionEnabled = false
        view.addSubview(headingLabel)

        cardinalLabel = UILabel()
        cardinalLabel.text = "N"
        cardinalLabel.textColor = UIColor(white: 0.5, alpha: 1)
        cardinalLabel.font = .systemFont(ofSize: 18, weight: .medium)
        cardinalLabel.textAlignment = .center
        cardinalLabel.frame = CGRect(x: cx - 60, y: cy + 30, width: 120, height: 24)
        cardinalLabel.isUserInteractionEnabled = false
        view.addSubview(cardinalLabel)

        let title = UILabel()
        let compassAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: UIColor(white: 0.6, alpha: 1),
            .kern: 4.0
        ]
        title.attributedText = NSAttributedString(string: "COMPASS", attributes: compassAttrs)
        title.textAlignment = .center
        title.frame = CGRect(x: 0, y: 60, width: view.bounds.width, height: 24)
        title.isUserInteractionEnabled = false
        view.addSubview(title)

        // Triple-tap backup gesture
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        tap.numberOfTapsRequired = 1
        tap.cancelsTouchesInView = false
        view.addGestureRecognizer(tap)
    }

    // MARK: – Triple-tap backup

    @objc private func handleTap() {
        guard !unlocked else { return }
        tapTimer?.invalidate()
        tapCount += 1
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if tapCount >= 3 {
            tapCount = 0
            holdSampleCount = 0
            setGlowAlpha(0)
            triggerUnlock()
            return
        }
        tapTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: false) { [weak self] _ in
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

        // -1 means sensor unavailable — skip entirely, do NOT reset hold counter
        let deg = newHeading.magneticHeading
        guard deg >= 0 else { return }

        // Rotate ring and update labels
        let angle = CGFloat(-deg * .pi / 180)
        UIView.animate(withDuration: 0.1, delay: 0,
                       options: [.curveLinear, .beginFromCurrentState]) {
            self.compassView.transform = CGAffineTransform(rotationAngle: angle)
        }
        headingLabel.text = String(format: "%.0f°", deg)
        cardinalLabel.text = cardinalString(for: deg)

        // Hold-at-50 unlock: accumulate consecutive in-window samples
        let inWindow = deg >= 35 && deg <= 65
        if inWindow {
            holdSampleCount += 1
            // Show glow proportional to how close to unlock (0.0 → 1.0)
            let progress = CGFloat(holdSampleCount) / CGFloat(holdSamplesRequired)
            let clamped = min(progress, 1.0)
            setGlowAlpha(clamped * 0.9)

            if holdSampleCount >= holdSamplesRequired {
                holdSampleCount = 0
                setGlowAlpha(0)
                triggerUnlock()
            }
        } else {
            // Out of window — decay counter by 1 per bad sample instead of full reset.
            // This tolerates a brief sensor blip without killing the hold progress.
            if holdSampleCount > 0 {
                holdSampleCount = max(0, holdSampleCount - 2)
                let progress = CGFloat(holdSampleCount) / CGFloat(holdSamplesRequired)
                setGlowAlpha(min(progress, 1.0) * 0.9)
            }
        }
    }

    // MARK: – Glow ring

    private func setGlowAlpha(_ alpha: CGFloat) {
        glowRing.layer.borderColor = UIColor(red: 1, green: 0.84, blue: 0, alpha: alpha).cgColor
    }

    // MARK: – Unlock

    private func triggerUnlock() {
        unlocked = true
        lm.stopUpdatingHeading()
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        setGlowAlpha(0.9)

        UIView.animate(withDuration: 0.12, animations: {
            self.view.alpha = 0
        }) { _ in
            let nexora = ViewController()
            nexora.modalPresentationStyle = .fullScreen
            nexora.modalTransitionStyle = .crossDissolve
            self.present(nexora, animated: true) {
                self.view.alpha = 1
                self.unlocked = false
                self.holdSampleCount = 0
                self.tapCount = 0
                self.setGlowAlpha(0)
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

final class CompassRingView: UIView {

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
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
            let isMajor = i % 9 == 0
            let isMed   = i % 3 == 0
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

        // Needle
        let needleW: CGFloat = 5
        ctx.saveGState()
        ctx.translateBy(x: cx, y: cy)

        ctx.setFillColor(UIColor(red: 1, green: 0.22, blue: 0.22, alpha: 1).cgColor)
        let northPath = CGMutablePath()
        northPath.move(to: CGPoint(x: 0, y: -(r * 0.52)))
        northPath.addLine(to: CGPoint(x: -needleW / 2, y: 0))
        northPath.addLine(to: CGPoint(x: needleW / 2, y: 0))
        northPath.closeSubpath()
        ctx.addPath(northPath)
        ctx.fillPath()

        ctx.setFillColor(UIColor(white: 0.9, alpha: 1).cgColor)
        let southPath = CGMutablePath()
        southPath.move(to: CGPoint(x: 0, y: r * 0.52))
        southPath.addLine(to: CGPoint(x: -needleW / 2, y: 0))
        southPath.addLine(to: CGPoint(x: needleW / 2, y: 0))
        southPath.closeSubpath()
        ctx.addPath(southPath)
        ctx.fillPath()

        ctx.setFillColor(UIColor.white.cgColor)
        ctx.addArc(center: .zero, radius: 5, startAngle: 0, endAngle: .pi * 2, clockwise: false)
        ctx.fillPath()
        ctx.restoreGState()
    }
}
