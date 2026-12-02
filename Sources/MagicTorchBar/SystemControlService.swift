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
                let resized = NSImage(size: NSSize(width: 20, height: 20))
                resized.lockFocus()
                appIcon.draw(
                    in: NSRect(x: 0, y: 0, width: 20, height: 20),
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

    func getBrightness() -> Float {
        var value: Float = 0.5
        _ = MTB_GetDisplayBrightness(CGMainDisplayID(), &value)
        return value
    }

    func setBrightness(_ value: Float) {
        _ = MTB_SetDisplayBrightness(CGMainDisplayID(), value)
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
        var volume = Float32(min(max(value, 0.0), 1.0))
        let size = UInt32(MemoryLayout<Float32>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectSetPropertyData(deviceID, &address, 0, nil, size, &volume)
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

    func performCustomAction(_ action: CustomButtonAction) {
        switch action {
        case .muse:
            triggerMuseShortcut()
        case .screenshotToClipboard:
            captureFocusedScreenFullscreen()
        case .sleepDisplay:
            runProcess("/usr/bin/pmset", arguments: ["displaysleepnow"])
        case .openTerminal:
            let terminalURL = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
            NSWorkspace.shared.openApplication(at: terminalURL, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    func triggerMuse() {
        triggerMuseShortcut()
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

    // MARK: - Muse Shortcut (Launch if needed + Double-tap Right Option)

    private func ensureAccessibilityPermission() -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    private func triggerMuseShortcut() {
        guard ensureAccessibilityPermission() else {
            return
        }

        let museBundleID = "com.meta.endo"
        let isRunning = NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier == museBundleID
        }

        if isRunning {
            DispatchQueue.global(qos: .userInitiated).async {
                self.doubleTapRightOption()
            }
            return
        }

        let museURL = URL(fileURLWithPath: "/Applications/Muse.app")
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        NSWorkspace.shared.openApplication(at: museURL, configuration: config) { _, error in
            guard error == nil else { return }
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 1.2) {
                self.doubleTapRightOption()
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

    private func runProcess(_ path: String, arguments: [String]) {
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = arguments
            try? process.run()
        }
    }
}
