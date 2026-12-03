import AppKit
import CTouchBarBridge

private extension NSTouchBarItem.Identifier {
    static let appSwitcher = NSTouchBarItem.Identifier("com.magictorchbar.appSwitcher")
    static let museButton = NSTouchBarItem.Identifier("com.magictorchbar.muse")
    static let museIconOnly = NSTouchBarItem.Identifier("com.magictorchbar.museIconOnly")
    static let screenshotButton = NSTouchBarItem.Identifier("com.magictorchbar.screenshot")
    static let customButton = NSTouchBarItem.Identifier("com.magictorchbar.custom")
    static let expandStrip = NSTouchBarItem.Identifier("com.magictorchbar.expandStrip")
    static let overlayClose = NSTouchBarItem.Identifier("com.magictorchbar.overlayClose")
    static let brightness = NSTouchBarItem.Identifier("com.magictorchbar.brightness")
    static let brightnessDown = NSTouchBarItem.Identifier("com.magictorchbar.brightnessDown")
    static let brightnessUp = NSTouchBarItem.Identifier("com.magictorchbar.brightnessUp")
    static let brightnessSlider = NSTouchBarItem.Identifier("com.magictorchbar.brightnessSlider")
    static let volume = NSTouchBarItem.Identifier("com.magictorchbar.volume")
    static let volumeDown = NSTouchBarItem.Identifier("com.magictorchbar.volumeDown")
    static let volumeUp = NSTouchBarItem.Identifier("com.magictorchbar.volumeUp")
    static let volumeSlider = NSTouchBarItem.Identifier("com.magictorchbar.volumeSlider")
    static let mute = NSTouchBarItem.Identifier("com.magictorchbar.mute")
    static let missionControl = NSTouchBarItem.Identifier("com.magictorchbar.missionControl")
    static let mediaPrev = NSTouchBarItem.Identifier("com.magictorchbar.mediaPrev")
    static let mediaPlayPause = NSTouchBarItem.Identifier("com.magictorchbar.mediaPlayPause")
    static let mediaNext = NSTouchBarItem.Identifier("com.magictorchbar.mediaNext")
    static let siri = NSTouchBarItem.Identifier("com.magictorchbar.siri")
}

private enum TouchBarMode {
    case main
    case brightnessSlider
    case volumeSlider
    case expandedStrip
}

final class TouchBarController: NSObject, NSTouchBarDelegate {
    private let service = SystemControlService.shared
    private var touchBar: NSTouchBar?

    private weak var appSwitcherStack: NSStackView?
    private weak var appSwitcherScrollView: NSScrollView?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var lastRenderedPIDs: [pid_t] = []
    private var lastFocusedPID: pid_t?
    private var appButtonsByPID: [pid_t: NSButton] = [:]
    private var syncTimer: Timer?
    private var mode: TouchBarMode = .main
    private var overlayAutoCloseWorkItem: DispatchWorkItem?

    private weak var customButton: NSButton?
    private weak var muteButton: NSButton?
    private weak var brightnessSliderItem: NSSliderTouchBarItem?
    private weak var volumeSliderItem: NSSliderTouchBarItem?

    private(set) var isPresented = false
    var currentAction: CustomButtonAction = .muse {
        didSet {
            updateCustomButtonAppearance()
        }
    }

    override init() {
        super.init()
        setupWorkspaceObservers()
    }

    deinit {
        overlayAutoCloseWorkItem?.cancel()
        syncTimer?.invalidate()
        let nc = NSWorkspace.shared.notificationCenter
        workspaceObservers.forEach { nc.removeObserver($0) }
    }

    func applyConfig(_ config: TouchBarConfig) {
        let hasActiveItems = config.isAppSwitcherEnabled
            || config.isMuseEnabled
            || config.isScreenshotEnabled
            || config.isFullTakeoverEnabled
        guard config.isTouchBarEnabled && hasActiveItems else {
            dismiss()
            return
        }

        if isPresented {
            dismiss()
        }
        present(with: config)
    }

    func present() {
        applyConfig(TouchBarConfig.shared)
    }

    private func present(with config: TouchBarConfig) {
        mode = .main
        let bar = buildTouchBar(with: config)
        touchBar = bar
        let placement = config.isFullTakeoverEnabled ? 1 : 0
        MTB_SetSystemModalShowsCloseBox(false)
        MTB_PresentSystemModalTouchBarWithPlacement(bar, placement, nil)
        MTB_SetSystemModalShowsCloseBox(false)
        isPresented = true
        syncSystemStates()
        startSyncTimerIfNeeded()
    }

    func dismiss() {
        overlayAutoCloseWorkItem?.cancel()
        overlayAutoCloseWorkItem = nil
        mode = .main
        stopSyncTimer()
        lastRenderedPIDs.removeAll()
        lastFocusedPID = nil
        appButtonsByPID.removeAll()
        guard isPresented, let bar = touchBar else { return }
        MTB_DismissSystemModalTouchBar(bar)
        isPresented = false
    }

    func toggle() {
        TouchBarConfig.shared.isTouchBarEnabled.toggle()
    }

    func syncSystemStates() {
        let muted = service.isMuted()
        muteButton?.image = NSImage(
            systemSymbolName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
            accessibilityDescription: "静音"
        )
        muteButton?.bezelColor = muted ? .systemRed : nil

        brightnessSliderItem?.slider.floatValue = service.getBrightness()
        volumeSliderItem?.slider.floatValue = service.getVolume()
    }

    private func setupWorkspaceObservers() {
        let nc = NSWorkspace.shared.notificationCenter
        let immediateNames: [NSNotification.Name] = [
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.didHideApplicationNotification,
            NSWorkspace.didUnhideApplicationNotification
        ]
        for name in immediateNames {
            let observer = nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.refreshAppSwitcher()
            }
            workspaceObservers.append(observer)
        }

        let activateObserver = nc.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            self?.refreshAppSwitcher(preferredFrontmostPID: app?.processIdentifier)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                self?.refreshAppSwitcher()
            }
        }
        workspaceObservers.append(activateObserver)

        let delayedSyncNames: [NSNotification.Name] = [
            NSWorkspace.didDeactivateApplicationNotification,
            NSWorkspace.activeSpaceDidChangeNotification
        ]
        for name in delayedSyncNames {
            let observer = nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.refreshAppSwitcher()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    self?.refreshAppSwitcher()
                }
            }
            workspaceObservers.append(observer)
        }
    }

    private func startSyncTimerIfNeeded() {
        stopSyncTimer()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self, self.isPresented else { return }
            if TouchBarConfig.shared.isAppSwitcherEnabled, self.mode == .main {
                self.refreshAppSwitcherIfNeeded()
            }
            if TouchBarConfig.shared.isFullTakeoverEnabled {
                self.syncSystemStates()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        syncTimer = timer
    }

    private func stopSyncTimer() {
        syncTimer?.invalidate()
        syncTimer = nil
    }

    private func buildTouchBar(with config: TouchBarConfig) -> NSTouchBar {
        let bar = NSTouchBar()
        bar.delegate = self
        bar.defaultItemIdentifiers = identifiers(for: config, mode: mode)
        return bar
    }

    private func identifiers(for config: TouchBarConfig, mode: TouchBarMode) -> [NSTouchBarItem.Identifier] {
        switch mode {
        case .main:
            var ids: [NSTouchBarItem.Identifier] = []
            if config.isAppSwitcherEnabled {
                ids.append(.appSwitcher)
            }
            ids.append(.flexibleSpace)
            if config.isFullTakeoverEnabled {
                if config.isScreenshotEnabled {
                    ids.append(.screenshotButton)
                }
                ids.append(contentsOf: [
                    .expandStrip,
                    .brightness,
                    .volume,
                    .mute,
                    config.isMuseEnabled ? .museIconOnly : .siri
                ])
            } else {
                if config.isMuseEnabled {
                    ids.append(.museButton)
                }
                if config.isScreenshotEnabled {
                    ids.append(.screenshotButton)
                }
            }
            return ids

        case .brightnessSlider:
            return [.overlayClose, .brightnessDown, .brightnessSlider, .brightnessUp]

        case .volumeSlider:
            return [.overlayClose, .mute, .volumeSlider, .volumeUp]

        case .expandedStrip:
            return [
                .overlayClose,
                .brightnessDown,
                .brightnessUp,
                .missionControl,
                .flexibleSpace,
                .mediaPrev,
                .mediaPlayPause,
                .mediaNext,
                .flexibleSpace,
                .mute,
                .volumeDown,
                .volumeUp,
                config.isMuseEnabled ? .museIconOnly : .siri
            ]
        }
    }

    private func switchMode(_ newMode: TouchBarMode, autoCloseAfter seconds: TimeInterval? = nil) {
        overlayAutoCloseWorkItem?.cancel()
        overlayAutoCloseWorkItem = nil

        mode = newMode
        touchBar?.defaultItemIdentifiers = identifiers(for: TouchBarConfig.shared, mode: newMode)
        syncSystemStates()

        if newMode == .main {
            lastRenderedPIDs.removeAll()
            refreshAppSwitcher()
        }

        if let seconds {
            scheduleAutoClose(after: seconds)
        }
    }

    private func scheduleAutoClose(after seconds: TimeInterval) {
        overlayAutoCloseWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.mode != .main else { return }
            self.switchMode(.main)
        }
        overlayAutoCloseWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    // MARK: - NSTouchBarDelegate

    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        switch identifier {
        case .appSwitcher:
            return makeAppSwitcherItem(identifier: identifier)

        case .museButton:
            let item = NSCustomTouchBarItem(identifier: identifier)
            let button = NSButton(
                title: CustomButtonAction.muse.shortTitle,
                image: CustomButtonAction.muse.iconImage(),
                target: self,
                action: #selector(handleMuseTapped)
            )
            button.imagePosition = .imageLeading
            item.view = button
            return item

        case .screenshotButton:
            let item = NSCustomTouchBarItem(identifier: identifier)
            let button = NSButton(
                title: "截图",
                image: NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "全屏截图") ?? NSImage(),
                target: self,
                action: #selector(handleScreenshotTapped)
            )
            button.imagePosition = .imageLeading
            item.view = button
            return item

        case .customButton:
            let item = NSCustomTouchBarItem(identifier: identifier)
            let button = NSButton(
                title: currentAction.shortTitle,
                image: currentAction.iconImage(),
                target: self,
                action: #selector(handleCustomButtonTapped)
            )
            button.imagePosition = .imageLeading
            button.bezelColor = (currentAction == .muse) ? nil : .systemBlue
            customButton = button
            item.view = button
            return item

        case .museIconOnly:
            let item = NSCustomTouchBarItem(identifier: identifier)
            let button = NSButton(
                image: CustomButtonAction.muse.iconImage(),
                target: self,
                action: #selector(handleMuseTapped)
            )
            button.imagePosition = .imageOnly
            item.view = button
            return item

        case .expandStrip:
            return makeIconButton(
                identifier: identifier,
                symbolName: "chevron.left",
                description: "展开控制条",
                action: #selector(handleOpenExpandedStrip),
                width: 28
            )

        case .overlayClose:
            return makeIconButton(
                identifier: identifier,
                symbolName: "xmark",
                description: "关闭",
                action: #selector(handleCloseOverlay),
                width: 34
            )

        case .brightness:
            return makeIconButton(
                identifier: identifier,
                symbolName: "sun.max.fill",
                description: "亮度",
                action: #selector(handleOpenBrightnessSlider)
            )

        case .brightnessDown:
            return makeIconButton(
                identifier: identifier,
                symbolName: "sun.min.fill",
                description: "降低亮度",
                action: #selector(handleBrightnessDownTapped)
            )

        case .brightnessUp:
            return makeIconButton(
                identifier: identifier,
                symbolName: "sun.max.fill",
                description: "提高亮度",
                action: #selector(handleBrightnessUpTapped)
            )

        case .brightnessSlider:
            let sliderItem = NSSliderTouchBarItem(identifier: identifier)
            sliderItem.label = "亮度"
            sliderItem.slider.minValue = 0.0
            sliderItem.slider.maxValue = 1.0
            sliderItem.slider.floatValue = service.getBrightness()
            sliderItem.slider.isContinuous = true
            sliderItem.slider.target = self
            sliderItem.slider.action = #selector(handleBrightnessSliderChanged(_:))
            brightnessSliderItem = sliderItem
            return sliderItem

        case .volume:
            return makeIconButton(
                identifier: identifier,
                symbolName: "speaker.wave.2.fill",
                description: "音量",
                action: #selector(handleOpenVolumeSlider)
            )

        case .volumeDown:
            return makeIconButton(
                identifier: identifier,
                symbolName: "speaker.wave.1.fill",
                description: "降低音量",
                action: #selector(handleVolumeDownTapped)
            )

        case .volumeUp:
            return makeIconButton(
                identifier: identifier,
                symbolName: "speaker.wave.3.fill",
                description: "提高音量",
                action: #selector(handleVolumeUpTapped)
            )

        case .volumeSlider:
            let sliderItem = NSSliderTouchBarItem(identifier: identifier)
            sliderItem.label = "音量"
            sliderItem.slider.minValue = 0.0
            sliderItem.slider.maxValue = 1.0
            sliderItem.slider.floatValue = service.getVolume()
            sliderItem.slider.isContinuous = true
            sliderItem.slider.target = self
            sliderItem.slider.action = #selector(handleVolumeSliderChanged(_:))
            volumeSliderItem = sliderItem
            return sliderItem

        case .missionControl:
            return makeIconButton(
                identifier: identifier,
                symbolName: "rectangle.3.group",
                description: "调度中心",
                action: #selector(handleMissionControlTapped)
            )

        case .mediaPrev:
            return makeIconButton(
                identifier: identifier,
                symbolName: "backward.fill",
                description: "上一曲",
                action: #selector(handleMediaPrevTapped)
            )

        case .mediaPlayPause:
            return makeIconButton(
                identifier: identifier,
                symbolName: "playpause.fill",
                description: "播放/暂停",
                action: #selector(handleMediaPlayPauseTapped)
            )

        case .mediaNext:
            return makeIconButton(
                identifier: identifier,
                symbolName: "forward.fill",
                description: "下一曲",
                action: #selector(handleMediaNextTapped)
            )

        case .mute:
            let item = NSCustomTouchBarItem(identifier: identifier)
            let muted = service.isMuted()
            let button = NSButton(
                image: NSImage(
                    systemSymbolName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                    accessibilityDescription: "静音"
                ) ?? NSImage(),
                target: self,
                action: #selector(handleMuteTapped)
            )
            if muted {
                button.bezelColor = .systemRed
            }
            muteButton = button
            item.view = button
            return item

        case .siri:
            let item = NSCustomTouchBarItem(identifier: identifier)
            let button = NSButton(
                image: NSImage(systemSymbolName: "mic.circle.fill", accessibilityDescription: "Siri") ?? NSImage(),
                target: self,
                action: #selector(handleSiriTapped)
            )
            button.bezelColor = .systemPurple
            item.view = button
            return item

        default:
            return nil
        }
    }

    // MARK: - App Switcher

    private func makeAppSwitcherItem(identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem {
        let item = NSCustomTouchBarItem(identifier: identifier)

        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        scrollView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 4
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 2, bottom: 0, right: 2)
        stack.translatesAutoresizingMaskIntoConstraints = false

        scrollView.documentView = stack
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentView.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            stack.heightAnchor.constraint(equalToConstant: 30),
            scrollView.heightAnchor.constraint(equalToConstant: 30)
        ])

        appSwitcherScrollView = scrollView
        appSwitcherStack = stack
        refreshAppSwitcher()

        item.view = scrollView
        return item
    }

    func refreshAppSwitcherIfNeeded() {
        refreshAppSwitcher(preferredFrontmostPID: nil)
    }

    func refreshAppSwitcher(preferredFrontmostPID: pid_t? = nil) {
        guard let stack = appSwitcherStack else { return }

        let apps = service.runningRegularApps()
        let pids = apps.map(\.processIdentifier)

        let focusedPID: pid_t? = {
            if let preferred = preferredFrontmostPID,
               let preferredApp = NSRunningApplication(processIdentifier: preferred),
               preferredApp.activationPolicy == .regular,
               service.hasVisibleWindow(for: preferredApp) {
                return preferred
            }
            return service.activeFocusedAppPID()
        }()

        if pids == lastRenderedPIDs {
            guard focusedPID != lastFocusedPID else { return }
            lastFocusedPID = focusedPID
            for pid in pids {
                if let button = appButtonsByPID[pid] {
                    applyButtonAppearance(button, isFocused: pid == focusedPID)
                }
            }
            return
        }

        let previousOrigin = appSwitcherScrollView?.contentView.bounds.origin ?? .zero

        stack.arrangedSubviews.forEach { view in
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        appButtonsByPID.removeAll()

        for app in apps {
            let pid = app.processIdentifier
            let icon = resizedIcon(app.icon, size: NSSize(width: 28, height: 28))
            let button = NSButton(image: icon, target: self, action: #selector(handleAppButtonTapped(_:)))
            button.imagePosition = .imageOnly
            button.isBordered = false
            button.imageScaling = .scaleProportionallyUpOrDown
            button.wantsLayer = true
            button.layer?.cornerRadius = 7
            button.layer?.masksToBounds = true
            button.tag = Int(pid)
            button.translatesAutoresizingMaskIntoConstraints = false
            button.setContentHuggingPriority(.required, for: .horizontal)
            button.setContentCompressionResistancePriority(.required, for: .horizontal)

            applyButtonAppearance(button, isFocused: pid == focusedPID)

            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: 32),
                button.heightAnchor.constraint(equalToConstant: 30)
            ])
            stack.addArrangedSubview(button)
            appButtonsByPID[pid] = button
        }

        lastRenderedPIDs = pids
        lastFocusedPID = focusedPID

        stack.layoutSubtreeIfNeeded()
        if let scrollView = appSwitcherScrollView {
            let maxX = max(0, stack.frame.width - scrollView.contentView.bounds.width)
            let clampedX = min(previousOrigin.x, maxX)
            scrollView.contentView.scroll(to: NSPoint(x: clampedX, y: 0))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
    }

    private func applyButtonAppearance(_ button: NSButton, isFocused: Bool) {
        button.wantsLayer = true
        button.layer?.cornerRadius = 7
        if isFocused {
            button.alphaValue = 1.0
            button.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.32).cgColor
            button.layer?.borderWidth = 1.5
            button.layer?.borderColor = NSColor.controlAccentColor.cgColor
        } else {
            button.alphaValue = 0.50
            button.layer?.backgroundColor = NSColor.clear.cgColor
            button.layer?.borderWidth = 0.0
            button.layer?.borderColor = nil
        }
    }

    private func resizedIcon(_ source: NSImage?, size: NSSize) -> NSImage {
        guard let source else {
            return NSImage(systemSymbolName: "app.fill", accessibilityDescription: nil) ?? NSImage()
        }
        let target = NSImage(size: size)
        target.lockFocus()
        source.draw(
            in: NSRect(origin: .zero, size: size),
            from: .zero,
            operation: .sourceOver,
            fraction: 1.0
        )
        target.unlockFocus()
        return target
    }

    private func updateCustomButtonAppearance() {
        customButton?.title = currentAction.shortTitle
        customButton?.image = currentAction.iconImage()
        customButton?.bezelColor = (currentAction == .muse) ? nil : .systemBlue
    }

    // MARK: - Actions

    @objc private func handleAppButtonTapped(_ sender: NSButton) {
        let pid = pid_t(sender.tag)
        guard let app = NSRunningApplication(processIdentifier: pid) else {
            refreshAppSwitcher()
            return
        }
        if pid == lastFocusedPID && service.hasVisibleWindow(for: app) {
            service.minimizeOrHideApplication(app)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                self.refreshAppSwitcher()
            }
        } else {
            service.activateApplication(app)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                self.refreshAppSwitcher(preferredFrontmostPID: pid)
            }
        }
    }

    @objc private func handleMuseTapped() {
        service.triggerMuse()
    }

    @objc private func handleScreenshotTapped() {
        service.captureFocusedScreenFullscreen()
    }

    @objc private func handleCustomButtonTapped() {
        service.performCustomAction(currentAction)
    }

    private func makeIconButton(
        identifier: NSTouchBarItem.Identifier,
        symbolName: String,
        description: String,
        action: Selector,
        width: CGFloat? = nil
    ) -> NSCustomTouchBarItem {
        let item = NSCustomTouchBarItem(identifier: identifier)
        let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: description) ?? NSImage()
        let button = NSButton(image: image, target: self, action: action)
        button.imagePosition = .imageOnly
        if let width {
            button.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: width),
                button.heightAnchor.constraint(equalToConstant: 30)
            ])
        }
        item.view = button
        return item
    }

    @objc private func handleOpenExpandedStrip() {
        switchMode(.expandedStrip)
    }

    @objc private func handleCloseOverlay() {
        switchMode(.main)
    }

    @objc private func handleOpenBrightnessSlider() {
        switchMode(.brightnessSlider, autoCloseAfter: 5.0)
    }

    @objc private func handleOpenVolumeSlider() {
        switchMode(.volumeSlider, autoCloseAfter: 5.0)
    }

    @objc private func handleBrightnessDownTapped() {
        let next = service.stepBrightness(by: -0.0625)
        brightnessSliderItem?.slider.floatValue = next
        if mode == .brightnessSlider {
            scheduleAutoClose(after: 5.0)
        }
    }

    @objc private func handleBrightnessUpTapped() {
        let next = service.stepBrightness(by: 0.0625)
        brightnessSliderItem?.slider.floatValue = next
        if mode == .brightnessSlider {
            scheduleAutoClose(after: 5.0)
        }
    }

    @objc private func handleVolumeDownTapped() {
        let next = service.stepVolume(by: -0.0625)
        volumeSliderItem?.slider.floatValue = next
        syncSystemStates()
    }

    @objc private func handleVolumeUpTapped() {
        let next = service.stepVolume(by: 0.0625)
        volumeSliderItem?.slider.floatValue = next
        syncSystemStates()
        if mode == .volumeSlider {
            scheduleAutoClose(after: 5.0)
        }
    }

    @objc private func handleMissionControlTapped() {
        service.openMissionControl()
    }

    @objc private func handleMediaPrevTapped() {
        service.sendMediaKey(18)
    }

    @objc private func handleMediaPlayPauseTapped() {
        service.sendMediaKey(16)
    }

    @objc private func handleMediaNextTapped() {
        service.sendMediaKey(17)
    }

    @objc private func handleBrightnessSliderChanged(_ sender: NSSlider) {
        service.setBrightness(sender.floatValue)
        scheduleAutoClose(after: 5.0)
    }

    @objc private func handleVolumeSliderChanged(_ sender: NSSlider) {
        service.setVolume(sender.floatValue)
        syncSystemStates()
        scheduleAutoClose(after: 5.0)
    }

    @objc private func handleMuteTapped() {
        _ = service.toggleMute()
        syncSystemStates()
    }

    @objc private func handleSiriTapped() {
        service.launchSiri()
    }
}
