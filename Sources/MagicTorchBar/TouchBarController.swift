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
    static let musicTrackInfo = NSTouchBarItem.Identifier("com.magictorchbar.musicTrackInfo")
    static let musicLyricsView = NSTouchBarItem.Identifier("com.magictorchbar.musicLyricsView")
    static let musicPrev = NSTouchBarItem.Identifier("com.magictorchbar.musicPrev")
    static let musicPlayPause = NSTouchBarItem.Identifier("com.magictorchbar.musicPlayPause")
    static let musicNext = NSTouchBarItem.Identifier("com.magictorchbar.musicNext")
    static let musicExit = NSTouchBarItem.Identifier("com.magictorchbar.musicExit")
}

private enum TouchBarMode {
    case main
    case brightnessSlider
    case volumeSlider
    case expandedStrip
    case musicLyrics
}

final class TouchBarController: NSObject, NSTouchBarDelegate {
    private let service = SystemControlService.shared
    private let musicService = AppleMusicService.shared
    private var touchBar: NSTouchBar?

    private weak var appSwitcherStack: NSStackView?
    private weak var appSwitcherScrollView: NSScrollView?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var lastRenderedPIDs: [pid_t] = []
    private var lastFocusedPID: pid_t?
    private var appButtonsByPID: [pid_t: NSButton] = [:]
    private var syncTimer: Timer?
    private var lyricsTimer: Timer?
    private var mode: TouchBarMode = .main
    private var overlayAutoCloseWorkItem: DispatchWorkItem?
    private var userDismissedMusicForTrackKey: String?
    private var lastObservedTrackKey: String?
    private var wasMusicPlaying = false

    private weak var customButton: NSButton?
    private weak var muteButton: NSButton?
    private weak var brightnessSliderItem: NSSliderTouchBarItem?
    private weak var volumeSliderItem: NSSliderTouchBarItem?
    private weak var musicArtworkView: NSImageView?
    private weak var musicTitleLabel: NSTextField?
    private weak var musicArtistLabel: NSTextField?
    private weak var musicLyricsView: LyricsKaraokeView?
    private weak var musicPlayPauseButton: NSButton?

    private(set) var isPresented = false
    var currentAction: CustomButtonAction = .muse {
        didSet {
            updateCustomButtonAppearance()
        }
    }

    override init() {
        super.init()
        setupWorkspaceObservers()
        musicService.onStateChanged = { [weak self] in
            self?.handleMusicStateChanged()
        }
    }

    deinit {
        overlayAutoCloseWorkItem?.cancel()
        syncTimer?.invalidate()
        lyricsTimer?.invalidate()
        let nc = NSWorkspace.shared.notificationCenter
        workspaceObservers.forEach { nc.removeObserver($0) }
    }

    func applyConfig(_ config: TouchBarConfig) {
        let hasActiveItems = config.isAppSwitcherEnabled
            || config.isMuseEnabled
            || config.isScreenshotEnabled
            || config.isFullTakeoverEnabled
            || config.isMusicLyricsEnabled
        guard config.isTouchBarEnabled && hasActiveItems else {
            dismiss()
            return
        }

        if !config.isMusicLyricsEnabled {
            userDismissedMusicForTrackKey = nil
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
        if config.isMusicLyricsEnabled {
            musicService.startMonitoring()
        } else {
            musicService.stopMonitoring()
        }

        let shouldShowMusic = config.isMusicLyricsEnabled
            && musicService.isPlaying
            && userDismissedMusicForTrackKey != musicService.currentTrack?.key
        mode = shouldShowMusic ? .musicLyrics : .main

        let bar = buildTouchBar(with: config)
        touchBar = bar
        let placement = config.isFullTakeoverEnabled ? 1 : 0
        MTB_SetSystemModalShowsCloseBox(false)
        MTB_PresentSystemModalTouchBarWithPlacement(bar, placement, nil)
        MTB_SetSystemModalShowsCloseBox(false)
        isPresented = true
        syncSystemStates()
        startSyncTimerIfNeeded()
        if mode == .musicLyrics {
            refreshMusicViews()
            startLyricsTimerIfNeeded()
        }
    }

    func dismiss() {
        overlayAutoCloseWorkItem?.cancel()
        overlayAutoCloseWorkItem = nil
        mode = .main
        stopSyncTimer()
        stopLyricsTimer()
        musicService.stopMonitoring()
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

        case .musicLyrics:
            return [
                .musicTrackInfo,
                .musicLyricsView,
                .musicPrev,
                .musicPlayPause,
                .musicNext,
                .musicExit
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
            stopLyricsTimer()
            lastRenderedPIDs.removeAll()
            refreshAppSwitcher()
        } else if newMode == .musicLyrics {
            refreshMusicViews()
            startLyricsTimerIfNeeded()
        } else {
            stopLyricsTimer()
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

        case .musicTrackInfo:
            return makeMusicTrackInfoItem(identifier: identifier)

        case .musicLyricsView:
            return makeMusicLyricsItem(identifier: identifier)

        case .musicPrev:
            return makeIconButton(
                identifier: identifier,
                symbolName: "backward.fill",
                description: "上一曲",
                action: #selector(handleMusicPrevTapped),
                width: 34
            )

        case .musicPlayPause:
            let item = NSCustomTouchBarItem(identifier: identifier)
            let symbol = musicService.isPlaying ? "pause.fill" : "play.fill"
            let button = NSButton(
                image: NSImage(systemSymbolName: symbol, accessibilityDescription: "播放/暂停") ?? NSImage(),
                target: self,
                action: #selector(handleMusicPlayPauseTapped)
            )
            button.imagePosition = .imageOnly
            button.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: 36),
                button.heightAnchor.constraint(equalToConstant: 30)
            ])
            musicPlayPauseButton = button
            item.view = button
            return item

        case .musicNext:
            return makeIconButton(
                identifier: identifier,
                symbolName: "forward.fill",
                description: "下一曲",
                action: #selector(handleMusicNextTapped),
                width: 34
            )

        case .musicExit:
            return makeIconButton(
                identifier: identifier,
                symbolName: "xmark",
                description: "退出歌词栏",
                action: #selector(handleMusicExitTapped),
                width: 28
            )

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

    // MARK: - Apple Music Lyrics Mode

    private func makeMusicTrackInfoItem(identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem {
        let item = NSCustomTouchBarItem(identifier: identifier)

        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false

        let artworkView = NSImageView()
        artworkView.imageScaling = .scaleProportionallyUpOrDown
        artworkView.wantsLayer = true
        artworkView.layer?.cornerRadius = 5
        artworkView.layer?.masksToBounds = true
        artworkView.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.12).cgColor
        artworkView.translatesAutoresizingMaskIntoConstraints = false

        let titleLabel = NSTextField(labelWithString: "")
        titleLabel.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        titleLabel.textColor = .white
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        let artistLabel = NSTextField(labelWithString: "")
        artistLabel.font = NSFont.systemFont(ofSize: 9.5, weight: .regular)
        artistLabel.textColor = NSColor.white.withAlphaComponent(0.65)
        artistLabel.lineBreakMode = .byTruncatingTail
        artistLabel.maximumNumberOfLines = 1
        artistLabel.translatesAutoresizingMaskIntoConstraints = false

        let textStack = NSStackView(views: [titleLabel, artistLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 0
        textStack.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(artworkView)
        container.addSubview(textStack)

        NSLayoutConstraint.activate([
            container.widthAnchor.constraint(equalToConstant: 148),
            container.heightAnchor.constraint(equalToConstant: 30),

            artworkView.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 2),
            artworkView.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            artworkView.widthAnchor.constraint(equalToConstant: 26),
            artworkView.heightAnchor.constraint(equalToConstant: 26),

            textStack.leadingAnchor.constraint(equalTo: artworkView.trailingAnchor, constant: 7),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -2),
            textStack.centerYAnchor.constraint(equalTo: container.centerYAnchor)
        ])

        let click = NSClickGestureRecognizer(target: self, action: #selector(handleMusicTrackInfoTapped))
        container.addGestureRecognizer(click)

        musicArtworkView = artworkView
        musicTitleLabel = titleLabel
        musicArtistLabel = artistLabel
        refreshMusicViews()

        item.view = container
        return item
    }

    private func makeMusicLyricsItem(identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem {
        let item = NSCustomTouchBarItem(identifier: identifier)
        let view = LyricsKaraokeView()
        view.translatesAutoresizingMaskIntoConstraints = false
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            view.heightAnchor.constraint(equalToConstant: 30),
            view.widthAnchor.constraint(greaterThanOrEqualToConstant: 120)
        ])
        musicLyricsView = view
        refreshLyricsFrame()
        item.view = view
        return item
    }

    private func handleMusicStateChanged() {
        let currentKey = musicService.currentTrack?.key
        let trackChanged = (currentKey != lastObservedTrackKey)
        lastObservedTrackKey = currentKey

        let resumedFromPause = !wasMusicPlaying && musicService.isPlaying
        wasMusicPlaying = musicService.isPlaying

        if trackChanged {
            userDismissedMusicForTrackKey = nil
        }

        guard TouchBarConfig.shared.isMusicLyricsEnabled, isPresented else { return }

        if musicService.isPlaying {
            if mode != .musicLyrics && (resumedFromPause || userDismissedMusicForTrackKey != currentKey) {
                userDismissedMusicForTrackKey = nil
                switchMode(.musicLyrics)
                return
            }
        } else if !musicService.isRunning && mode == .musicLyrics {
            switchMode(.main)
            return
        }

        if mode == .musicLyrics {
            refreshMusicViews()
        }
    }

    private func refreshMusicViews() {
        let track = musicService.currentTrack
        musicTitleLabel?.stringValue = track?.title ?? "Apple Music"
        musicArtistLabel?.stringValue = track?.artist ?? ""

        if let artwork = musicService.currentArtwork {
            musicArtworkView?.image = artwork
        } else {
            musicArtworkView?.image = NSImage(
                systemSymbolName: "music.note",
                accessibilityDescription: "Music"
            )
        }

        let symbol = musicService.isPlaying ? "pause.fill" : "play.fill"
        musicPlayPauseButton?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "播放/暂停")
        refreshLyricsFrame()
    }

    private func startLyricsTimerIfNeeded() {
        stopLyricsTimer()
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            guard let self, self.isPresented, self.mode == .musicLyrics else { return }
            self.refreshLyricsFrame()
        }
        RunLoop.main.add(timer, forMode: .common)
        lyricsTimer = timer
    }

    private func stopLyricsTimer() {
        lyricsTimer?.invalidate()
        lyricsTimer = nil
    }

    private func refreshLyricsFrame() {
        let snapshot = musicService.currentLyricSnapshot()
        musicLyricsView?.update(text: snapshot.text, progress: snapshot.progress, lineKey: snapshot.lineKey)
    }

    @objc private func handleMusicTrackInfoTapped() {
        musicService.activateMusicApp()
    }

    @objc private func handleMusicPrevTapped() {
        musicService.previousTrack()
    }

    @objc private func handleMusicPlayPauseTapped() {
        musicService.playPause()
    }

    @objc private func handleMusicNextTapped() {
        musicService.nextTrack()
    }

    @objc private func handleMusicExitTapped() {
        userDismissedMusicForTrackKey = musicService.currentTrack?.key
        switchMode(.main)
    }
}
