import AppKit
import ApplicationServices
import AudioToolbox
import CoreAudio
import CoreGraphics
import CTouchBarBridge

enum CustomButtonAction: String, CaseIterable {
    case muse = "Muse 快捷交互"
    case screenshotToClipboard = "截图到剪贴板"
    case sleepDisplay = "熄屏锁定"
    case openTerminal = "打开终端"

    var symbolName: String {
        switch self {
        case .muse: return "waveform.circle.fill"
        case .screenshotToClipboard: return "camera.viewfinder"
        case .sleepDisplay: return "lock.fill"
        case .openTerminal: return "terminal.fill"
        }
    }

    var shortTitle: String {
        switch self {
        case .muse: return "Muse"
        case .screenshotToClipboard: return "截图"
        case .sleepDisplay: return "锁屏"
        case .openTerminal: return "终端"
        }
    }

    func iconImage() -> NSImage {
        if self == .muse {
            let musePath = "/Applications/Muse.app"
            if FileManager.default.fileExists(atPath: musePath) {
                let appIcon = NSWorkspace.shared.icon(forFile: musePath)
                let resized = NSImage(size: NSSize(width: 22, height: 22))
                resized.lockFocus()
                appIcon.draw(
                    in: NSRect(x: 0, y: 0, width: 22, height: 22),
                    from: .zero,
                    operation: .sourceOver,
                    fraction: 1.0
                )
                resized.unlockFocus()
                return resized
            }
        }
        return NSImage(systemSymbolName: symbolName, accessibilityDescription: rawValue) ?? NSImage()
    }
}

final class SystemControlService {
    static let shared = SystemControlService()
    private init() {}

    // MARK: - Brightness

    private func builtInDisplayID() -> CGDirectDisplayID {
        var ids = [CGDirectDisplayID](repeating: 0, count: 8)
        var count: UInt32 = 0
        if CGGetActiveDisplayList(8, &ids, &count) == .success {
            for i in 0..<Int(count) where CGDisplayIsBuiltin(ids[i]) != 0 {
                return ids[i]
            }
        }
        return CGMainDisplayID()
    }

    func getBrightness() -> Float {
        var value: Float = 0.5
        _ = MTB_GetDisplayBrightness(builtInDisplayID(), &value)
        return value
    }

    func setBrightness(_ value: Float) {
        _ = MTB_SetDisplayBrightness(builtInDisplayID(), value)
    }

    @discardableResult
    func stepBrightness(by delta: Float) -> Float {
        let next = min(max(getBrightness() + delta, 0.0), 1.0)
        setBrightness(next)
        return next
    }

    // MARK: - Volume & Mute (CoreAudio)

    private func defaultOutputDeviceID() -> AudioDeviceID? {
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        return status == noErr ? deviceID : nil
    }

    func getVolume() -> Float {
        guard let deviceID = defaultOutputDeviceID() else { return 0.5 }
        var volume: Float32 = 0.5
        var size = UInt32(MemoryLayout<Float32>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &volume)
        return status == noErr ? volume : 0.5
    }

    func setVolume(_ value: Float) {
        guard let deviceID = defaultOutputDeviceID() else { return }
        if value > 0 && isMuted() {
            setMuted(false)
        }
        var volume = Float32(min(max(value, 0.0), 1.0))
        let size = UInt32(MemoryLayout<Float32>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectSetPropertyData(deviceID, &address, 0, nil, size, &volume)
    }

    @discardableResult
    func stepVolume(by delta: Float) -> Float {
        if delta > 0 && isMuted() {
            setMuted(false)
        }
        let next = min(max(getVolume() + delta, 0.0), 1.0)
        setVolume(next)
        return next
    }

    func isMuted() -> Bool {
        guard let deviceID = defaultOutputDeviceID() else { return false }
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &muted)
        return status == noErr ? (muted != 0) : false
    }

    func setMuted(_ muted: Bool) {
        guard let deviceID = defaultOutputDeviceID() else { return }
        var value: UInt32 = muted ? 1 : 0
        let size = UInt32(MemoryLayout<UInt32>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectSetPropertyData(deviceID, &address, 0, nil, size, &value)
    }

    func toggleMute() -> Bool {
        let next = !isMuted()
        setMuted(next)
        return next
    }

    // MARK: - Siri & Custom Actions

    func launchSiri() {
        let siriURL = URL(fileURLWithPath: "/System/Applications/Siri.app")
        let config = NSWorkspace.OpenConfiguration()
        NSWorkspace.shared.openApplication(at: siriURL, configuration: config)
    }

    func openMissionControl() {
        let url = URL(fileURLWithPath: "/System/Applications/Mission Control.app")
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    func sendMediaKey(_ keyType: Int32) {
        guard ensureAccessibilityPermission() else { return }

        DispatchQueue.global(qos: .userInitiated).async {
            func postAuxKey(down: Bool) {
                let flags = NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00)
                let data1 = Int((keyType << 16) | ((down ? 0xA : 0xB) << 8))
                let event = NSEvent.otherEvent(
                    with: .systemDefined,
                    location: .zero,
                    modifierFlags: flags,
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: 0,
                    context: nil,
                    subtype: 8,
                    data1: data1,
                    data2: -1
                )
                event?.cgEvent?.post(tap: .cghidEventTap)
            }

            postAuxKey(down: true)
            usleep(25_000)
            postAuxKey(down: false)
        }
    }

    func performCustomAction(_ action: CustomButtonAction) {
        switch action {
        case .muse:
            triggerMuseShortcut(mode: TouchBarConfig.shared.museMode)
        case .screenshotToClipboard:
            captureFocusedScreenFullscreen()
        case .sleepDisplay:
            runProcess("/usr/bin/pmset", arguments: ["displaysleepnow"])
        case .openTerminal:
            let terminalURL = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
            NSWorkspace.shared.openApplication(at: terminalURL, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    func triggerMuse(mode: MuseMode = TouchBarConfig.shared.museMode) {
        triggerMuseShortcut(mode: mode)
    }

    func runningRegularApps() -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && !$0.isTerminated }
            .sorted { lhs, rhs in
                let lhsIsFinder = lhs.bundleIdentifier == "com.apple.finder"
                let rhsIsFinder = rhs.bundleIdentifier == "com.apple.finder"
                if lhsIsFinder != rhsIsFinder {
                    return lhsIsFinder
                }
                let lhsDate = lhs.launchDate ?? .distantFuture
                let rhsDate = rhs.launchDate ?? .distantFuture
                if lhsDate != rhsDate {
                    return lhsDate < rhsDate
                }
                return lhs.processIdentifier < rhs.processIdentifier
            }
    }

    func activateApplication(_ app: NSRunningApplication) {
        if app.isHidden {
            app.unhide()
        }
        if let bundleURL = app.bundleURL {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: bundleURL, configuration: config) { _, _ in
                DispatchQueue.main.async {
                    app.activate(options: [.activateIgnoringOtherApps])
                }
            }
        } else {
            app.activate(options: [.activateIgnoringOtherApps])
        }
    }

    func minimizeOrHideApplication(_ app: NSRunningApplication) {
        if AXIsProcessTrusted() {
            let axApp = AXUIElementCreateApplication(app.processIdentifier)
            var focusedWindow: CFTypeRef?
            let result = AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &focusedWindow)
            if result == .success, let window = focusedWindow {
                let windowElement = window as! AXUIElement
                let setResult = AXUIElementSetAttributeValue(
                    windowElement,
                    kAXMinimizedAttribute as CFString,
                    kCFBooleanTrue
                )
                if setResult == .success {
                    return
                }
            }
        }
        app.hide()
    }

    func hasVisibleWindow(for app: NSRunningApplication) -> Bool {
        guard !app.isHidden && !app.isTerminated else { return false }
        guard let windowList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return !app.isHidden
        }

        let targetPID = app.processIdentifier
        for dict in windowList {
            guard let ownerPID = dict[kCGWindowOwnerPID as String] as? Int32,
                  ownerPID == targetPID,
                  let layer = dict[kCGWindowLayer as String] as? Int,
                  layer == 0,
                  let bounds = dict[kCGWindowBounds as String] as? [String: Any],
                  let width = bounds["Width"] as? CGFloat,
                  let height = bounds["Height"] as? CGFloat,
                  width > 0 && height > 0 else {
                continue
            }
            return true
        }
        return false
    }

    func activeFocusedAppPID() -> pid_t? {
        guard let frontmost = NSWorkspace.shared.frontmostApplication,
              frontmost.activationPolicy == .regular else {
            return nil
        }
        return hasVisibleWindow(for: frontmost) ? frontmost.processIdentifier : nil
    }

    func captureFocusedScreenFullscreen() {
        let targetInfo = focusedDisplayTarget()

        DispatchQueue.global(qos: .userInitiated).async {
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
            let timestamp = formatter.string(from: Date())
            let desktopURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Desktop")
            let outputURL = desktopURL.appendingPathComponent("截屏_\(timestamp).png")

            var arguments = ["-x"]
            if let displayIndex = targetInfo.displayIndex {
                arguments.append(contentsOf: ["-D", "\(displayIndex)"])
            }
            arguments.append(outputURL.path)

            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = arguments
            do {
                try process.run()
                process.waitUntilExit()
                guard process.terminationStatus == 0 else { return }

                let image = NSImage(contentsOf: outputURL)
                DispatchQueue.main.async {
                    if let image {
                        let pasteboard = NSPasteboard.general
                        pasteboard.clearContents()
                        pasteboard.writeObjects([image])
                    }
                    ScreenshotFeedback.showSuccess(on: targetInfo.screen)
                }
            } catch {
                // Ignore launch failure
            }
        }
    }

    private func focusedDisplayTarget() -> (displayIndex: Int?, screen: NSScreen?) {
        let screens = NSScreen.screens
        let mouseLocation = NSEvent.mouseLocation
        if let idx = screens.firstIndex(where: { NSMouseInRect(mouseLocation, $0.frame, false) }) {
            let displayIndex = screens.count > 1 ? idx + 1 : nil
            return (displayIndex, screens[idx])
        }
        return (screens.count > 1 ? 1 : nil, NSScreen.main ?? screens.first)
    }

    // MARK: - Muse Shortcut (Launch if needed + Mode action)

    private func ensureAccessibilityPermission() -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    private func triggerMuseShortcut(mode: MuseMode) {
        guard ensureAccessibilityPermission() else {
            return
        }

        let museBundleID = "com.meta.endo"
        let isRunning = NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier == museBundleID
        }

        let executeMode: () -> Void = {
            switch mode {
            case .voice:
                self.doubleTapRightOption()
            case .quickChat:
                self.pressOptionSpace()
            }
        }

        if isRunning {
            DispatchQueue.global(qos: .userInitiated).async {
                executeMode()
            }
            return
        }

        let museURL = URL(fileURLWithPath: "/Applications/Muse.app")
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        NSWorkspace.shared.openApplication(at: museURL, configuration: config) { _, error in
            guard error == nil else { return }
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 1.2) {
                executeMode()
            }
        }
    }

    private func doubleTapRightOption() {
        let rightOptionKeyCode: CGKeyCode = 0x3D
        let rightOptionDownFlags = CGEventFlags(rawValue: CGEventFlags.maskAlternate.rawValue | 0x00000040)
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }

        for tapIndex in 0..<2 {
            if let downEvent = CGEvent(keyboardEventSource: source, virtualKey: rightOptionKeyCode, keyDown: true) {
                downEvent.type = .flagsChanged
                downEvent.flags = rightOptionDownFlags
                downEvent.post(tap: .cghidEventTap)
            }
            usleep(35_000)
            if let upEvent = CGEvent(keyboardEventSource: source, virtualKey: rightOptionKeyCode, keyDown: false) {
                upEvent.type = .flagsChanged
                upEvent.flags = []
                upEvent.post(tap: .cghidEventTap)
            }
            if tapIndex == 0 {
                usleep(80_000)
            }
        }
    }

    private func pressOptionSpace() {
        let spaceKeyCode: CGKeyCode = 0x31
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }

        if let downEvent = CGEvent(keyboardEventSource: source, virtualKey: spaceKeyCode, keyDown: true) {
            downEvent.flags = .maskAlternate
            downEvent.post(tap: .cghidEventTap)
        }
        usleep(30_000)
        if let upEvent = CGEvent(keyboardEventSource: source, virtualKey: spaceKeyCode, keyDown: false) {
            upEvent.flags = .maskAlternate
            upEvent.post(tap: .cghidEventTap)
        }
    }

    private func runProcess(_ path: String, arguments: [String]) {
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = arguments
            try? process.run()
        }
    }
}
