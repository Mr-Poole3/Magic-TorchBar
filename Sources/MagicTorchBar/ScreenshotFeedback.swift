import AppKit

enum ScreenshotFeedback {
    private static var activeWindows: [NSWindow] = []
    private static var activeSound: NSSound?

    @MainActor
    static func showSuccess(on screen: NSScreen?) {
        playShutterSound()
        showFlashAndBadge(on: screen ?? NSScreen.main ?? NSScreen.screens.first)
    }

    @MainActor
    private static func playShutterSound() {
        let candidates = [
            "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif",
            "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Shutter.aif"
        ]
        for path in candidates where FileManager.default.fileExists(atPath: path) {
            if let sound = NSSound(contentsOfFile: path, byReference: true) {
                activeSound = sound
                sound.play()
                return
            }
        }
        NSSound.beep()
    }

    @MainActor
    private static func showFlashAndBadge(on screen: NSScreen?) {
        guard let screen else { return }

        let flashWindow = NSWindow(
            contentRect: screen.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        flashWindow.isOpaque = false
        flashWindow.backgroundColor = .clear
        flashWindow.level = .screenSaver
        flashWindow.ignoresMouseEvents = true
        flashWindow.hasShadow = false
        flashWindow.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let rootView = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        rootView.wantsLayer = true

        // 1. 全屏相机闪光层
        let flashLayer = CALayer()
        flashLayer.frame = rootView.bounds
        flashLayer.backgroundColor = NSColor.white.cgColor
        flashLayer.opacity = 0.48
        rootView.layer?.addSublayer(flashLayer)

        // 2. 顶部居中轻提示胶囊
        let badgeWidth: CGFloat = 190
        let badgeHeight: CGFloat = 44
        let badgeView = NSVisualEffectView(
            frame: NSRect(
                x: (rootView.bounds.width - badgeWidth) / 2,
                y: rootView.bounds.height - 110,
                width: badgeWidth,
                height: badgeHeight
            )
        )
        badgeView.material = .hudWindow
        badgeView.state = .active
        badgeView.wantsLayer = true
        badgeView.layer?.cornerRadius = 22
        badgeView.layer?.masksToBounds = true
        badgeView.alphaValue = 1.0

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false

        let iconView = NSImageView()
        iconView.image = NSImage(systemSymbolName: "camera.shutter.button.fill", accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)
        iconView.contentTintColor = .systemGreen

        let label = NSTextField(labelWithString: "已全屏截图并复制")
        label.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        label.textColor = .labelColor

        stack.addArrangedSubview(iconView)
        stack.addArrangedSubview(label)
        badgeView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: badgeView.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: badgeView.centerYAnchor)
        ])

        rootView.addSubview(badgeView)
        flashWindow.contentView = rootView
        flashWindow.orderFrontRegardless()
        activeWindows.append(flashWindow)

        // 闪光快速消退（0.25s）
        let flashAnim = CABasicAnimation(keyPath: "opacity")
        flashAnim.fromValue = 0.48
        flashAnim.toValue = 0.0
        flashAnim.duration = 0.26
        flashAnim.timingFunction = CAMediaTimingFunction(name: .easeOut)
        flashLayer.opacity = 0.0
        flashLayer.add(flashAnim, forKey: "shutterFlash")

        // 胶囊延迟淡出并销毁窗口
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.25
                badgeView.animator().alphaValue = 0.0
            }, completionHandler: {
                flashWindow.orderOut(nil)
                activeWindows.removeAll { $0 === flashWindow }
            })
        }
    }
}
