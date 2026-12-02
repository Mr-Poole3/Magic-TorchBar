import AppKit
import CTouchBarBridge

private extension NSTouchBarItem.Identifier {
    static let museButton = NSTouchBarItem.Identifier("com.magictorchbar.muse")
    static let screenshotButton = NSTouchBarItem.Identifier("com.magictorchbar.screenshot")
    static let customButton = NSTouchBarItem.Identifier("com.magictorchbar.custom")
    static let brightness = NSTouchBarItem.Identifier("com.magictorchbar.brightness")
    static let volume = NSTouchBarItem.Identifier("com.magictorchbar.volume")
    static let mute = NSTouchBarItem.Identifier("com.magictorchbar.mute")
    static let siri = NSTouchBarItem.Identifier("com.magictorchbar.siri")
}

final class TouchBarController: NSObject, NSTouchBarDelegate {
    private let service = SystemControlService.shared
    private var touchBar: NSTouchBar?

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

    func applyConfig(_ config: TouchBarConfig) {
        let hasActiveButtons = config.isMuseEnabled || config.isScreenshotEnabled
        guard config.isTouchBarEnabled && hasActiveButtons else {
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
        let bar = buildTouchBar(with: config)
        touchBar = bar
        MTB_SetSystemModalShowsCloseBox(false)
        MTB_PresentSystemModalTouchBar(bar, nil)
        isPresented = true
        syncSystemStates()
    }

    func dismiss() {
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

    private func buildTouchBar(with config: TouchBarConfig) -> NSTouchBar {
        let bar = NSTouchBar()
        bar.delegate = self
        // 系统右侧的控制条（亮度、音量、静音、Siri）会由 macOS 保留，
        // 这里用 flexibleSpace 将开启的功能按钮推到紧邻系统控制条的右侧位置。
        var identifiers: [NSTouchBarItem.Identifier] = [.flexibleSpace]
        if config.isMuseEnabled {
            identifiers.append(.museButton)
        }
        if config.isScreenshotEnabled {
            identifiers.append(.screenshotButton)
        }
        bar.defaultItemIdentifiers = identifiers
        return bar
    }

    // MARK: - NSTouchBarDelegate

    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        switch identifier {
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

        case .brightness:
            let popoverItem = NSPopoverTouchBarItem(identifier: identifier)
            popoverItem.collapsedRepresentationImage = NSImage(
                systemSymbolName: "sun.max.fill",
                accessibilityDescription: "亮度"
            )
            popoverItem.showsCloseButton = true

            let popoverBar = NSTouchBar()
            let sliderID = NSTouchBarItem.Identifier("com.magictorchbar.brightness.slider")
            let sliderItem = NSSliderTouchBarItem(identifier: sliderID)
            sliderItem.label = "亮度"
            sliderItem.slider.minValue = 0.0
            sliderItem.slider.maxValue = 1.0
            sliderItem.slider.floatValue = service.getBrightness()
            sliderItem.slider.target = self
            sliderItem.slider.action = #selector(handleBrightnessChanged(_:))
            brightnessSliderItem = sliderItem

            popoverBar.defaultItemIdentifiers = [sliderID]
            popoverBar.templateItems = [sliderItem]
            popoverItem.popoverTouchBar = popoverBar
            return popoverItem

        case .volume:
            let popoverItem = NSPopoverTouchBarItem(identifier: identifier)
            popoverItem.collapsedRepresentationImage = NSImage(
                systemSymbolName: "speaker.wave.2.fill",
                accessibilityDescription: "音量"
            )
            popoverItem.showsCloseButton = true

            let popoverBar = NSTouchBar()
            let sliderID = NSTouchBarItem.Identifier("com.magictorchbar.volume.slider")
            let sliderItem = NSSliderTouchBarItem(identifier: sliderID)
            sliderItem.label = "音量"
            sliderItem.slider.minValue = 0.0
            sliderItem.slider.maxValue = 1.0
            sliderItem.slider.floatValue = service.getVolume()
            sliderItem.slider.target = self
            sliderItem.slider.action = #selector(handleVolumeChanged(_:))
            volumeSliderItem = sliderItem

            popoverBar.defaultItemIdentifiers = [sliderID]
            popoverBar.templateItems = [sliderItem]
            popoverItem.popoverTouchBar = popoverBar
            return popoverItem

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

    private func updateCustomButtonAppearance() {
        customButton?.title = currentAction.shortTitle
        customButton?.image = currentAction.iconImage()
        customButton?.bezelColor = (currentAction == .muse) ? nil : .systemBlue
    }

    // MARK: - Actions

    @objc private func handleMuseTapped() {
        service.triggerMuse()
    }

    @objc private func handleScreenshotTapped() {
        service.captureFocusedScreenFullscreen()
    }

    @objc private func handleCustomButtonTapped() {
        service.performCustomAction(currentAction)
    }

    @objc private func handleBrightnessChanged(_ sender: NSSliderTouchBarItem) {
        service.setBrightness(sender.slider.floatValue)
    }

    @objc private func handleVolumeChanged(_ sender: NSSliderTouchBarItem) {
        service.setVolume(sender.slider.floatValue)
    }

    @objc private func handleMuteTapped() {
        _ = service.toggleMute()
        syncSystemStates()
    }

    @objc private func handleSiriTapped() {
        service.launchSiri()
    }
}
