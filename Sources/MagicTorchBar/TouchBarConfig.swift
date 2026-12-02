import Combine
import Foundation

final class TouchBarConfig: ObservableObject {
    static let shared = TouchBarConfig()

    private enum Keys {
        static let touchBarEnabled = "mtb.touchBarEnabled"
        static let museEnabled = "mtb.museEnabled"
        static let screenshotEnabled = "mtb.screenshotEnabled"
    }

    @Published var isTouchBarEnabled: Bool {
        didSet { UserDefaults.standard.set(isTouchBarEnabled, forKey: Keys.touchBarEnabled) }
    }

    @Published var isMuseEnabled: Bool {
        didSet { UserDefaults.standard.set(isMuseEnabled, forKey: Keys.museEnabled) }
    }

    @Published var isScreenshotEnabled: Bool {
        didSet { UserDefaults.standard.set(isScreenshotEnabled, forKey: Keys.screenshotEnabled) }
    }

    private init() {
        let defaults = UserDefaults.standard
        defaults.register(defaults: [
            Keys.touchBarEnabled: true,
            Keys.museEnabled: true,
            Keys.screenshotEnabled: true
        ])
        self.isTouchBarEnabled = defaults.bool(forKey: Keys.touchBarEnabled)
        self.isMuseEnabled = defaults.bool(forKey: Keys.museEnabled)
        self.isScreenshotEnabled = defaults.bool(forKey: Keys.screenshotEnabled)
    }
}
