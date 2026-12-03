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
    static let musicVolumeDown = NSTouchBarItem.Identifier("com.magictorchbar.musicVolumeDown")
    static let musicPlayPause = NSTouchBarItem.Identifier("com.magictorchbar.musicPlayPause")
    static let musicVolumeUp = NSTouchBarItem.Identifier("com.magictorchbar.musicVolumeUp")
    static let musicNext = NSTouchBarItem.Identifier("com.magictorchbar.musicNext")
    static let musicExit = NSTouchBarItem.Identifier("com.magictorchbar.musicExit")
    static let podcastsTrackInfo = NSTouchBarItem.Identifier("com.magictorchbar.podcastsTrackInfo")
    static let podcastsBack = NSTouchBarItem.Identifier("com.magictorchbar.podcastsBack")
    static let podcastsPlayPause = NSTouchBarItem.Identifier("com.magictorchbar.podcastsPlayPause")
    static let podcastsForward = NSTouchBarItem.Identifier("com.magictorchbar.podcastsForward")
    static let podcastsExit = NSTouchBarItem.Identifier("com.magictorchbar.podcastsExit")
}

private enum TouchBarMode {
    case main
    case brightnessSlider
    case volumeSlider
    case expandedStrip
    case musicLyrics
    case podcastsPlayer
}

final class TouchBarController: NSObject, NSTouchBarDelegate {
    private let service = SystemControlService.shared
    private let musicService = AppleMusicService.shared
    private let podcastsService = ApplePodcastsService.shared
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
    private var userDismissedPodcastsForKey: String?
    private var lastObservedPodcastKey: String?
    private var wasPodcastsPlaying = false

    private weak var customButton: NSButton?
    private weak var muteButton: NSButton?
    private weak var brightnessSliderItem: NSSliderTouchBarItem?
    private weak var volumeSliderItem: NSSliderTouchBarItem?
    private weak var musicArtworkView: NSImageView?
    private weak var musicTitleLabel: NSTextField?
    private weak var musicArtistLabel: NSTextField?
    private weak var musicLyricsView: LyricsKaraokeView?
    private weak var musicPlayPauseButton: NSButton?
    private weak var podcastsArtworkView: NSImageView?
    private weak var podcastsTitleLabel: NSTextField?
    private weak var podcastsShowLabel: NSTextField?
    private weak var podcastsPlayPauseButton: NSButton?
    private let musicControlSymbolConfig = NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)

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
        podcastsService.onStateChanged = { [weak self] in
            self?.handlePodcastsStateChanged()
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
            || config.isPodcastsEnabled
        guard config.isTouchBarEnabled && hasActiveItems else {
            dismiss()
            return
        }

        if !config.isMusicLyricsEnabled {
            userDismissedMusicForTrackKey = nil
        }
        if !config.isPodcastsEnabled {
            userDismissedPodcastsForKey = nil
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
        if config.isPodcastsEnabled {
            podcastsService.startMonitoring()
        } else {
            podcastsService.stopMonitoring()
        }

        mode = preferredMediaMode(for: config) ?? .main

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
        } else if mode == .podcastsPlayer {
            refreshPodcastsViews()
        }
    }

    private func isDismissed(_ dismissedKey: String?, currentKey: String?) -> Bool {
        guard let dismissedKey else { return false }
        return dismissedKey == currentKey
    }

    private func preferredMediaMode(for config: TouchBarConfig) -> TouchBarMode? {
        if config.isMusicLyricsEnabled
            && musicService.isPlaying
            && !isDismissed(userDismissedMusicForTrackKey, currentKey: musicService.currentTrack?.key) {
            return .musicLyrics
        }
        if config.isPodcastsEnabled
            && podcastsService.isPlaying
            && !isDismissed(userDismissedPodcastsForKey, currentKey: podcastsService.currentEpisode?.key) {
            return .podcastsPlayer
        }
        return nil
    }

    func dismiss() {
        overlayAutoCloseWorkItem?.cancel()
        overlayAutoCloseWorkItem = nil
        mode = .main
        stopSyncTimer()
        stopLyricsTimer()
        musicService.stopMonitoring()
        podcastsService.stopMonitoring()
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
                .musicVolumeDown,
                .musicPlayPause,
                .musicVolumeUp,
                .musicNext,
                .musicExit
            ]

        case .podcastsPlayer:
            return [
                .podcastsTrackInfo,
                .flexibleSpace,
                .podcastsBack,
                .podcastsPlayPause,
                .podcastsForward,
                .podcastsExit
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
        } else if newMode == .podcastsPlayer {
            stopLyricsTimer()
            refreshPodcastsViews()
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
                width: 38,
                symbolConfiguration: musicControlSymbolConfig,
                imageScaling: .scaleNone
            )

        case .musicVolumeDown:
            return makeIconButton(
                identifier: identifier,
                symbolName: "speaker.wave.1.fill",
                description: "降低音量",
                action: #selector(handleVolumeDownTapped),
                width: 38,
                symbolConfiguration: musicControlSymbolConfig,
                imageScaling: .scaleNone
            )

        case .musicPlayPause:
            return makePlayPauseItem(
                identifier: identifier,
                isPlaying: musicService.isPlaying,
                action: #selector(handleMusicPlayPauseTapped),
                buttonOut: &musicPlayPauseButton,
                width: 38,
                symbolConfiguration: musicControlSymbolConfig,
                imageScaling: .scaleNone
            )

        case .musicVolumeUp:
            return makeIconButton(
                identifier: identifier,
                symbolName: "speaker.wave.3.fill",
                description: "提高音量",
                action: #selector(handleVolumeUpTapped),
                width: 38,
                symbolConfiguration: musicControlSymbolConfig,
                imageScaling: .scaleNone
            )

        case .musicNext:
            return makeIconButton(
                identifier: identifier,
                symbolName: "forward.fill",
                description: "下一曲",
                action: #selector(handleMusicNextTapped),
                width: 38,
                symbolConfiguration: musicControlSymbolConfig,
                imageScaling: .scaleNone
            )

        case .musicExit:
            return makeIconButton(
                identifier: identifier,
                symbolName: "xmark",
                description: "退出歌词栏",
                action: #selector(handleMusicExitTapped),
                width: 28
            )

        case .podcastsTrackInfo:
            return makePodcastsTrackInfoItem(identifier: identifier)

        case .podcastsBack:
            return makeIconButton(
                identifier: identifier,
                symbolName: "gobackward.15",
                description: "倒回",
                action: #selector(handlePodcastsBackTapped),
                width: 34
            )

        case .podcastsPlayPause:
            return makePlayPauseItem(
                identifier: identifier,
                isPlaying: podcastsService.isPlaying,
                action: #selector(handlePodcastsPlayPauseTapped),
                buttonOut: &podcastsPlayPauseButton
            )

        case .podcastsForward:
            return makeIconButton(
                identifier: identifier,
                symbolName: "goforward.30",
                description: "快进",
                action: #selector(handlePodcastsForwardTapped),
                width: 34
            )

        case .podcastsExit:
            return makeIconButton(
                identifier: identifier,
                symbolName: "xmark",
                description: "退出播客栏",
                action: #selector(handlePodcastsExitTapped),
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
        width: CGFloat? = nil,
        symbolConfiguration: NSImage.SymbolConfiguration? = nil,
        imageScaling: NSImageScaling? = nil
    ) -> NSCustomTouchBarItem {
        let item = NSCustomTouchBarItem(identifier: identifier)
        let baseImage = NSImage(systemSymbolName: symbolName, accessibilityDescription: description) ?? NSImage()
        let image = symbolConfiguration.flatMap { baseImage.withSymbolConfiguration($0) } ?? baseImage
        let button = NSButton(image: image, target: self, action: action)
        button.imagePosition = .imageOnly
        if let symbolConfiguration {
            button.symbolConfiguration = symbolConfiguration
        }
        if let imageScaling {
            button.imageScaling = imageScaling
        }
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

    // MARK: - Apple Music & Podcasts Player Modes

    private func makeMediaTrackInfoItem(
        identifier: NSTouchBarItem.Identifier,
        minWidth: CGFloat,
        maxWidth: CGFloat,
        clickAction: Selector,
        artworkOut: inout NSImageView?,
        titleOut: inout NSTextField?,
        subtitleOut: inout NSTextField?
    ) -> NSTouchBarItem {
        let item = NSCustomTouchBarItem(identifier: identifier)

        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.setContentHuggingPriority(.defaultLow, for: .horizontal)
        container.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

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

        let subtitleLabel = NSTextField(labelWithString: "")
        subtitleLabel.font = NSFont.systemFont(ofSize: 9.5, weight: .regular)
        subtitleLabel.textColor = NSColor.white.withAlphaComponent(0.65)
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.maximumNumberOfLines = 1
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        let textStack = NSStackView(views: [titleLabel, subtitleLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 0
        textStack.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(artworkView)
        container.addSubview(textStack)

        NSLayoutConstraint.activate([
            container.widthAnchor.constraint(greaterThanOrEqualToConstant: minWidth),
            container.widthAnchor.constraint(lessThanOrEqualToConstant: maxWidth),
            container.heightAnchor.constraint(equalToConstant: 30),

            artworkView.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 2),
            artworkView.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            artworkView.widthAnchor.constraint(equalToConstant: 26),
            artworkView.heightAnchor.constraint(equalToConstant: 26),

            textStack.leadingAnchor.constraint(equalTo: artworkView.trailingAnchor, constant: 7),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -2),
            textStack.centerYAnchor.constraint(equalTo: container.centerYAnchor)
        ])

        let click = NSClickGestureRecognizer(target: self, action: clickAction)
        container.addGestureRecognizer(click)

        artworkOut = artworkView
        titleOut = titleLabel
        subtitleOut = subtitleLabel

        item.view = container
        return item
    }

    private func makeKaraokeLyricsItem(
        identifier: NSTouchBarItem.Identifier,
        viewOut: inout LyricsKaraokeView?
    ) -> NSTouchBarItem {
        let item = NSCustomTouchBarItem(identifier: identifier)
        let view = LyricsKaraokeView()
        view.translatesAutoresizingMaskIntoConstraints = false
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            view.heightAnchor.constraint(equalToConstant: 30),
            view.widthAnchor.constraint(greaterThanOrEqualToConstant: 120)
        ])
        viewOut = view
        item.view = view
        return item
    }

    private func makePlayPauseItem(
        identifier: NSTouchBarItem.Identifier,
        isPlaying: Bool,
        action: Selector,
        buttonOut: inout NSButton?,
        width: CGFloat = 36,
        symbolConfiguration: NSImage.SymbolConfiguration? = nil,
        imageScaling: NSImageScaling? = nil
    ) -> NSTouchBarItem {
        let item = NSCustomTouchBarItem(identifier: identifier)
        let symbol = isPlaying ? "pause.fill" : "play.fill"
        let baseImage = NSImage(systemSymbolName: symbol, accessibilityDescription: "播放/暂停") ?? NSImage()
        let image = symbolConfiguration.flatMap { baseImage.withSymbolConfiguration($0) } ?? baseImage
        let button = NSButton(
            image: image,
            target: self,
            action: action
        )
        button.imagePosition = .imageOnly
        if let symbolConfiguration {
            button.symbolConfiguration = symbolConfiguration
        }
        if let imageScaling {
            button.imageScaling = imageScaling
        }
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: width),
            button.heightAnchor.constraint(equalToConstant: 30)
        ])
        buttonOut = button
        item.view = button
        return item
    }

    private func makeMusicTrackInfoItem(identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem {
        let item = makeMediaTrackInfoItem(
            identifier: identifier,
            minWidth: 148,
            maxWidth: 148,
            clickAction: #selector(handleMusicTrackInfoTapped),
            artworkOut: &musicArtworkView,
            titleOut: &musicTitleLabel,
            subtitleOut: &musicArtistLabel
        )
        refreshMusicViews()
        return item
    }

    private func makeMusicLyricsItem(identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem {
        let item = makeKaraokeLyricsItem(identifier: identifier, viewOut: &musicLyricsView)
        refreshLyricsFrame()
        return item
    }

    private func makePodcastsTrackInfoItem(identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem {
        let item = makeMediaTrackInfoItem(
            identifier: identifier,
            minWidth: 240,
            maxWidth: 460,
            clickAction: #selector(handlePodcastsTrackInfoTapped),
            artworkOut: &podcastsArtworkView,
            titleOut: &podcastsTitleLabel,
            subtitleOut: &podcastsShowLabel
        )
        refreshPodcastsViews()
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

        let config = TouchBarConfig.shared
        guard config.isMusicLyricsEnabled, isPresented else { return }

        if musicService.isPlaying {
            if mode != .musicLyrics && (resumedFromPause || !isDismissed(userDismissedMusicForTrackKey, currentKey: currentKey)) {
                userDismissedMusicForTrackKey = nil
                switchMode(.musicLyrics)
                return
            }
        } else if !musicService.isRunning && mode == .musicLyrics {
            if config.isPodcastsEnabled && podcastsService.isPlaying {
                switchMode(.podcastsPlayer)
            } else {
                switchMode(.main)
            }
            return
        }

        if mode == .musicLyrics {
            refreshMusicViews()
        }
    }

    private func handlePodcastsStateChanged() {
        let currentKey = podcastsService.currentEpisode?.key
        let episodeChanged = (currentKey != lastObservedPodcastKey)
        lastObservedPodcastKey = currentKey

        let resumedFromPause = !wasPodcastsPlaying && podcastsService.isPlaying
        wasPodcastsPlaying = podcastsService.isPlaying

        if episodeChanged {
            userDismissedPodcastsForKey = nil
        }

        let config = TouchBarConfig.shared
        guard config.isPodcastsEnabled, isPresented else { return }

        if podcastsService.isPlaying {
            let musicActive = config.isMusicLyricsEnabled && musicService.isPlaying
            if mode != .podcastsPlayer && (!musicActive || resumedFromPause) && (resumedFromPause || !isDismissed(userDismissedPodcastsForKey, currentKey: currentKey)) {
                userDismissedPodcastsForKey = nil
                switchMode(.podcastsPlayer)
                return
            }
        } else if !podcastsService.isRunning && mode == .podcastsPlayer {
            if config.isMusicLyricsEnabled && musicService.isPlaying {
                switchMode(.musicLyrics)
            } else {
                switchMode(.main)
            }
            return
        }

        if mode == .podcastsPlayer {
            refreshPodcastsViews()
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
        let playPauseImage = NSImage(systemSymbolName: symbol, accessibilityDescription: "播放/暂停")
        musicPlayPauseButton?.image = playPauseImage?.withSymbolConfiguration(musicControlSymbolConfig) ?? playPauseImage
        refreshLyricsFrame()
    }

    private func refreshPodcastsViews() {
        let episode = podcastsService.currentEpisode
        podcastsTitleLabel?.stringValue = episode?.title ?? "Apple 播客"
        podcastsShowLabel?.stringValue = episode?.subtitle ?? ""

        if let artwork = podcastsService.currentArtwork {
            podcastsArtworkView?.image = artwork
        } else {
            let podPath = "/System/Applications/Podcasts.app"
            if FileManager.default.fileExists(atPath: podPath) {
                podcastsArtworkView?.image = NSWorkspace.shared.icon(forFile: podPath)
            } else {
                podcastsArtworkView?.image = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: "Podcasts")
            }
        }

        let symbol = podcastsService.isPlaying ? "pause.fill" : "play.fill"
        podcastsPlayPauseButton?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "播放/暂停")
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
        guard mode == .musicLyrics else { return }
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

    @objc private func handlePodcastsTrackInfoTapped() {
        podcastsService.activatePodcastsApp()
    }

    @objc private func handlePodcastsBackTapped() {
        podcastsService.skipBackward()
    }

    @objc private func handlePodcastsPlayPauseTapped() {
        podcastsService.playPause()
    }

    @objc private func handlePodcastsForwardTapped() {
        podcastsService.skipForward()
    }

    @objc private func handlePodcastsExitTapped() {
        userDismissedPodcastsForKey = podcastsService.currentEpisode?.key
        switchMode(.main)
    }
}
