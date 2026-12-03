import AppKit
import Combine
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let touchBarController = TouchBarController()
    private let config = TouchBarConfig.shared
    private var statusItem: NSStatusItem?
    private var toggleMenuItem: NSMenuItem?
    private var panelWindow: NSWindow?
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        setupMenuBar()
        bindConfig()
        touchBarController.applyConfig(config)
        updateMenuStates()
        openControlPanel()
    }

    func applicationWillTerminate(_ notification: Notification) {
        touchBarController.dismiss()
    }

    private func bindConfig() {
        Publishers.MergeMany(
            config.$isTouchBarEnabled.map { _ in () }.eraseToAnyPublisher(),
            config.$isFullTakeoverEnabled.map { _ in () }.eraseToAnyPublisher(),
            config.$isAppSwitcherEnabled.map { _ in () }.eraseToAnyPublisher(),
            config.$isMusicLyricsEnabled.map { _ in () }.eraseToAnyPublisher(),
            config.$isPodcastsEnabled.map { _ in () }.eraseToAnyPublisher(),
            config.$isMuseEnabled.map { _ in () }.eraseToAnyPublisher(),
            config.$isScreenshotEnabled.map { _ in () }.eraseToAnyPublisher()
        )
        .dropFirst(7)
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _ in
            guard let self else { return }
            self.touchBarController.applyConfig(self.config)
            self.updateMenuStates()
        }
        .store(in: &cancellables)
    }

    private func setupMenuBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(
            systemSymbolName: "rectangle.and.hand.point.up.left.filled",
            accessibilityDescription: "Magic-TorchBar"
        )
        item.button?.toolTip = "Magic-TorchBar"

        let menu = NSMenu()

        let panelItem = NSMenuItem(
            title: "打开控制面板...",
            action: #selector(openControlPanel),
            keyEquivalent: ","
        )
        panelItem.target = self
        menu.addItem(panelItem)

        let toggleItem = NSMenuItem(
            title: "启用自定义 Touch Bar",
            action: #selector(toggleTouchBar),
            keyEquivalent: "t"
        )
        toggleItem.target = self
        menu.addItem(toggleItem)
        toggleMenuItem = toggleItem

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "退出 Magic-TorchBar",
            action: #selector(quitApp),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        statusItem = item
    }

    private func updateMenuStates() {
        toggleMenuItem?.state = config.isTouchBarEnabled ? .on : .off
    }

    @objc private func openControlPanel() {
        if panelWindow == nil {
            let hostingController = NSHostingController(rootView: ControlPanelView())
            let window = NSWindow(contentViewController: hostingController)
            window.title = "Magic-TorchBar 控制面板"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.center()
            panelWindow = window
        }

        panelWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func toggleTouchBar() {
        touchBarController.toggle()
    }

    @objc private func quitApp() {
        touchBarController.dismiss()
        NSApp.terminate(nil)
    }
}
