import AppKit
import ApplicationServices
import Combine
import Foundation

enum MuseMode: String, CaseIterable {
    case voice = "voice"
    case quickChat = "quickChat"

    var displayName: String {
        switch self {
        case .voice: return "语音交互 (双击 Option)"
        case .quickChat: return "快速对话 (Option + 空格)"
        }
    }
}

final class TouchBarConfig: ObservableObject {
    static let shared = TouchBarConfig()

    private enum Keys {
        static let touchBarEnabled = "mtb.touchBarEnabled"
        static let fullTakeoverEnabled = "mtb.fullTakeoverEnabled"
        static let appSwitcherEnabled = "mtb.appSwitcherEnabled"
        static let musicLyricsEnabled = "mtb.musicLyricsEnabled"
        static let podcastsEnabled = "mtb.podcastsEnabled"
        static let lyricsTimeOffset = "mtb.lyricsTimeOffset"
        static let museEnabled = "mtb.museEnabled"
        static let museMode = "mtb.museMode"
        static let screenshotEnabled = "mtb.screenshotEnabled"
    }

    @Published var isTouchBarEnabled: Bool {
        didSet { UserDefaults.standard.set(isTouchBarEnabled, forKey: Keys.touchBarEnabled) }
    }

    @Published var isFullTakeoverEnabled: Bool {
        didSet { UserDefaults.standard.set(isFullTakeoverEnabled, forKey: Keys.fullTakeoverEnabled) }
    }

    @Published var isAppSwitcherEnabled: Bool {
        didSet { UserDefaults.standard.set(isAppSwitcherEnabled, forKey: Keys.appSwitcherEnabled) }
    }

    @Published var isMusicLyricsEnabled: Bool {
        didSet { UserDefaults.standard.set(isMusicLyricsEnabled, forKey: Keys.musicLyricsEnabled) }
    }

    @Published var isPodcastsEnabled: Bool {
        didSet { UserDefaults.standard.set(isPodcastsEnabled, forKey: Keys.podcastsEnabled) }
    }

    @Published var lyricsTimeOffset: Double {
        didSet { UserDefaults.standard.set(lyricsTimeOffset, forKey: Keys.lyricsTimeOffset) }
    }

    @Published var isMuseEnabled: Bool {
        didSet { UserDefaults.standard.set(isMuseEnabled, forKey: Keys.museEnabled) }
    }

    @Published var museMode: MuseMode {
        didSet { UserDefaults.standard.set(museMode.rawValue, forKey: Keys.museMode) }
    }

    @Published var isScreenshotEnabled: Bool {
        didSet { UserDefaults.standard.set(isScreenshotEnabled, forKey: Keys.screenshotEnabled) }
    }

    @Published var isAccessibilityTrusted: Bool = AXIsProcessTrusted()

    func refreshAccessibilityStatus(prompt: Bool = false) {
        if prompt {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            isAccessibilityTrusted = AXIsProcessTrustedWithOptions(options)
        } else {
            isAccessibilityTrusted = AXIsProcessTrusted()
        }
    }

    private init() {
        let defaults = UserDefaults.standard
        defaults.register(defaults: [
            Keys.touchBarEnabled: true,
            Keys.fullTakeoverEnabled: false,
            Keys.appSwitcherEnabled: true,
            Keys.musicLyricsEnabled: true,
            Keys.podcastsEnabled: true,
            Keys.lyricsTimeOffset: 0.0,
            Keys.museEnabled: true,
            Keys.museMode: MuseMode.quickChat.rawValue,
            Keys.screenshotEnabled: true
        ])
        self.isTouchBarEnabled = defaults.bool(forKey: Keys.touchBarEnabled)
        self.isFullTakeoverEnabled = defaults.bool(forKey: Keys.fullTakeoverEnabled)
        self.isAppSwitcherEnabled = defaults.bool(forKey: Keys.appSwitcherEnabled)
        self.isMusicLyricsEnabled = defaults.bool(forKey: Keys.musicLyricsEnabled)
        self.isPodcastsEnabled = defaults.bool(forKey: Keys.podcastsEnabled)
        self.lyricsTimeOffset = defaults.double(forKey: Keys.lyricsTimeOffset)
        self.isMuseEnabled = defaults.bool(forKey: Keys.museEnabled)
        self.museMode = MuseMode(rawValue: defaults.string(forKey: Keys.museMode) ?? "") ?? .quickChat
        self.isScreenshotEnabled = defaults.bool(forKey: Keys.screenshotEnabled)
    }
}
