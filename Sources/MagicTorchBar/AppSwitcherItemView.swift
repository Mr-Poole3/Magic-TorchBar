import AppKit
import QuartzCore

/// Touch Bar 应用切换栏单个应用图标视图：
/// 支持点击切换/隐藏、长按进入 iOS 风格抖动编辑态，并在右上角显示关闭（完全退出）按钮。
final class AppSwitcherItemView: NSView, NSGestureRecognizerDelegate {
    static let itemWidth: CGFloat = 34
    static let itemHeight: CGFloat = 30
    private static let iconSize = NSSize(width: 26, height: 26)
    private static let badgeSize: CGFloat = 13
    private static let closeHitRect = CGRect(x: 19, y: 15, width: 15, height: 15)

    private enum AnimationKey {
        static let rotation = "mtb.jiggle.rotation"
        static let bounceY = "mtb.jiggle.bounceY"
    }

    let pid: pid_t
    private let jiggleSeed: Int

    private let jiggleLayer = CALayer()
    private let iconLayer = CALayer()
    private let closeBadgeLayer = CALayer()
    private let closeCrossLayer = CAShapeLayer()

    private lazy var clickRecognizer: NSClickGestureRecognizer = {
        let recognizer = NSClickGestureRecognizer(target: self, action: #selector(handleClick(_:)))
        recognizer.numberOfClicksRequired = 1
        recognizer.allowedTouchTypes = [.direct]
        recognizer.delegate = self
        return recognizer
    }()

    private lazy var pressRecognizer: NSPressGestureRecognizer = {
        let recognizer = NSPressGestureRecognizer(target: self, action: #selector(handlePress(_:)))
        recognizer.minimumPressDuration = 0.45
        recognizer.allowableMovement = 8.0
        recognizer.numberOfTouchesRequired = 1
        recognizer.allowedTouchTypes = [.direct]
        recognizer.delegate = self
        return recognizer
    }()

    private(set) var isFocused = false
    private(set) var isEditMode = false
    private(set) var canQuit = true
    private var hasLoadedCustomIcon = false
    private var suppressTapForCurrentPress = false

    var onTap: ((pid_t) -> Void)?
    var onLongPress: ((pid_t) -> Void)?
    var onCloseTapped: ((pid_t) -> Void)?

    init(pid: pid_t, icon: NSImage?, canQuit: Bool, isFocused: Bool) {
        self.pid = pid
        self.jiggleSeed = abs(Int(pid))
        self.canQuit = canQuit
        self.isFocused = isFocused
        super.init(frame: NSRect(x: 0, y: 0, width: Self.itemWidth, height: Self.itemHeight))
        setupView(icon: icon)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupView(icon: NSImage?) {
        translatesAutoresizingMaskIntoConstraints = false
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.itemWidth),
            heightAnchor.constraint(equalToConstant: Self.itemHeight)
        ])

        allowedTouchTypes = [.direct]
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.masksToBounds = false

        jiggleLayer.bounds = CGRect(x: 0, y: 0, width: Self.itemWidth, height: Self.itemHeight)
        jiggleLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        jiggleLayer.position = CGPoint(x: Self.itemWidth / 2, y: Self.itemHeight / 2)
        jiggleLayer.masksToBounds = false

        iconLayer.bounds = CGRect(origin: .zero, size: Self.iconSize)
        iconLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        iconLayer.position = CGPoint(x: Self.itemWidth / 2, y: Self.itemHeight / 2)
        iconLayer.contentsGravity = .resizeAspect
        iconLayer.contentsScale = 2.0
        setIconContents(icon)

        setupCloseBadgeLayer()

        jiggleLayer.addSublayer(iconLayer)
        jiggleLayer.addSublayer(closeBadgeLayer)
        layer?.addSublayer(jiggleLayer)

        addGestureRecognizer(clickRecognizer)
        addGestureRecognizer(pressRecognizer)

        applyAppearance()
    }

    private func setIconContents(_ icon: NSImage?) {
        hasLoadedCustomIcon = (icon != nil)
        let resolved = icon ?? NSImage(systemSymbolName: "app.fill", accessibilityDescription: nil)
        iconLayer.contents = resolved?.layerContents(forContentsScale: 2.0)
    }

    private func setupCloseBadgeLayer() {
        let size = Self.badgeSize
        closeBadgeLayer.bounds = CGRect(x: 0, y: 0, width: size, height: size)
        closeBadgeLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        closeBadgeLayer.position = CGPoint(x: Self.itemWidth - 7.5, y: Self.itemHeight - 7.5)
        closeBadgeLayer.cornerRadius = size / 2
        closeBadgeLayer.backgroundColor = NSColor(srgbRed: 0.94, green: 0.25, blue: 0.23, alpha: 1.0).cgColor
        closeBadgeLayer.borderWidth = 0.85
        closeBadgeLayer.borderColor = NSColor.white.withAlphaComponent(0.92).cgColor
        closeBadgeLayer.shadowColor = NSColor.black.cgColor
        closeBadgeLayer.shadowOpacity = 0.45
        closeBadgeLayer.shadowRadius = 1.5
        closeBadgeLayer.shadowOffset = CGSize(width: 0, height: -0.5)
        closeBadgeLayer.contentsScale = 2.0
        closeBadgeLayer.isHidden = true
        closeBadgeLayer.opacity = 0

        let inset: CGFloat = 3.8
        let path = CGMutablePath()
        path.move(to: CGPoint(x: inset, y: inset))
        path.addLine(to: CGPoint(x: size - inset, y: size - inset))
        path.move(to: CGPoint(x: inset, y: size - inset))
        path.addLine(to: CGPoint(x: size - inset, y: inset))

        closeCrossLayer.frame = closeBadgeLayer.bounds
        closeCrossLayer.path = path
        closeCrossLayer.strokeColor = NSColor.white.cgColor
        closeCrossLayer.fillColor = nil
        closeCrossLayer.lineWidth = 1.55
        closeCrossLayer.lineCap = .round
        closeCrossLayer.contentsScale = 2.0

        closeBadgeLayer.addSublayer(closeCrossLayer)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        jiggleLayer.bounds = bounds
        jiggleLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            syncJiggleAnimationIfNeeded()
        }
    }

    func update(icon: NSImage?, canQuit: Bool, isFocused: Bool) {
        self.canQuit = canQuit
        self.isFocused = isFocused
        if let icon, !hasLoadedCustomIcon {
            setIconContents(icon)
        }
        applyAppearance()
        updateCloseBadgeVisibility(animated: false)
    }

    func setFocused(_ focused: Bool) {
        guard isFocused != focused else { return }
        isFocused = focused
        applyAppearance()
    }

    func setEditMode(_ enabled: Bool, animated: Bool) {
        let changed = isEditMode != enabled
        isEditMode = enabled

        if !enabled {
            pressRecognizer.isEnabled = true
            suppressTapForCurrentPress = false
        } else if pressRecognizer.state == .possible {
            pressRecognizer.isEnabled = false
        }

        if changed {
            applyAppearance()
            updateCloseBadgeVisibility(animated: animated)
        }

        if enabled {
            syncJiggleAnimationIfNeeded()
        } else {
            stopJiggleAnimation()
        }
    }

    func syncJiggleAnimationIfNeeded() {
        guard isEditMode else { return }
        if jiggleLayer.animation(forKey: AnimationKey.rotation) == nil {
            startJiggleAnimation()
        }
    }

    // MARK: - Appearance & Animations

    private func applyAppearance() {
        guard let rootLayer = layer else { return }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rootLayer.cornerRadius = 7
        alphaValue = (isEditMode || isFocused) ? 1.0 : 0.50

        if isFocused {
            rootLayer.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(isEditMode ? 0.22 : 0.32).cgColor
            rootLayer.borderWidth = isEditMode ? 1.0 : 1.5
            rootLayer.borderColor = NSColor.controlAccentColor.withAlphaComponent(isEditMode ? 0.75 : 1.0).cgColor
        } else {
            rootLayer.backgroundColor = NSColor.clear.cgColor
            rootLayer.borderWidth = 0.0
            rootLayer.borderColor = nil
        }

        CATransaction.commit()
    }

    private func updateCloseBadgeVisibility(animated: Bool) {
        let shouldShow = isEditMode && canQuit
        closeBadgeLayer.removeAllAnimations()

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        closeBadgeLayer.isHidden = !shouldShow
        closeBadgeLayer.opacity = shouldShow ? 1 : 0
        CATransaction.commit()

        if shouldShow && animated {
            let pop = CABasicAnimation(keyPath: "transform.scale")
            pop.fromValue = 0.2
            pop.toValue = 1.0
            pop.duration = 0.16
            pop.timingFunction = CAMediaTimingFunction(name: .easeOut)
            closeBadgeLayer.add(pop, forKey: "badgePop")
        }
    }

    private func startJiggleAnimation() {
        let sign: Double = (jiggleSeed % 2 == 0) ? 1.0 : -1.0
        let ySign: Double = (jiggleSeed % 3 == 0) ? -1.0 : 1.0

        jiggleLayer.add(
            makeJiggleAnimation(
                keyPath: "transform.rotation.z",
                amplitude: 0.062 * sign,
                duration: 0.125 + Double(jiggleSeed % 5) * 0.006,
                phaseSalt: 37
            ),
            forKey: AnimationKey.rotation
        )
        jiggleLayer.add(
            makeJiggleAnimation(
                keyPath: "transform.translation.y",
                amplitude: 0.75 * ySign,
                duration: 0.145 + Double((jiggleSeed + 2) % 5) * 0.007,
                phaseSalt: 53
            ),
            forKey: AnimationKey.bounceY
        )
    }

    private func makeJiggleAnimation(
        keyPath: String,
        amplitude: Double,
        duration: CFTimeInterval,
        phaseSalt: Int
    ) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = -amplitude
        animation.toValue = amplitude
        animation.duration = duration
        animation.autoreverses = true
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        animation.timeOffset = Double((jiggleSeed * phaseSalt) % 100) / 100.0 * duration * 2.0
        return animation
    }

    private func stopJiggleAnimation() {
        jiggleLayer.removeAnimation(forKey: AnimationKey.rotation)
        jiggleLayer.removeAnimation(forKey: AnimationKey.bounceY)
    }

    // MARK: - Gestures

    func gestureRecognizerShouldBegin(_ gestureRecognizer: NSGestureRecognizer) -> Bool {
        if gestureRecognizer === pressRecognizer {
            return !isEditMode
        }
        if gestureRecognizer === clickRecognizer {
            return !suppressTapForCurrentPress
        }
        return true
    }

    @objc private func handlePress(_ recognizer: NSPressGestureRecognizer) {
        switch recognizer.state {
        case .began:
            guard !isEditMode else { return }
            suppressTapForCurrentPress = true
            clickRecognizer.isEnabled = false
            clickRecognizer.isEnabled = true
            onLongPress?(pid)

        case .ended, .cancelled, .failed:
            pressRecognizer.isEnabled = !isEditMode
            DispatchQueue.main.async { [weak self] in
                self?.suppressTapForCurrentPress = false
            }

        default:
            break
        }
    }

    @objc private func handleClick(_ recognizer: NSClickGestureRecognizer) {
        guard recognizer.state == .ended, !suppressTapForCurrentPress else { return }

        if isEditMode && canQuit && Self.closeHitRect.contains(recognizer.location(in: self)) {
            onCloseTapped?(pid)
        } else {
            onTap?(pid)
        }
    }
}
