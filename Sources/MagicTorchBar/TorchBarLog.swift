import Foundation
import os
import QuartzCore

/// 统一日志入口。播客 AX 识别一旦失效不会报错 —— 界面上只是什么都不显示。
/// 这里把「识别到了什么」记下来，出问题时：
/// `log stream --predicate 'subsystem == "com.magictorchbar.app"'`
enum TorchBarLog {
    private static let subsystem = "com.magictorchbar.app"

    static let podcasts = Logger(subsystem: subsystem, category: "podcasts")
    static let touchbar = Logger(subsystem: subsystem, category: "touchbar")

    /// 同一份标识符名单只记一次，避免 1 秒轮询把日志刷爆。
    private static var lastIdentifierFingerprint: String?
    private static var lastFingerprintAt: CFTimeInterval = 0
    private static let fingerprintLock = NSLock()

    static func podcastIdentifiers(_ identifiers: [String]) {
        let unique = Array(Set(identifiers)).sorted()
        let fingerprint = unique.joined(separator: "\n")

        fingerprintLock.lock()
        let now = CACurrentMediaTime()
        let isNew = fingerprint != lastIdentifierFingerprint
        // 同一份名单 10 分钟内不重复记录，但改了就得立刻可见。
        let throttleExpired = now - lastFingerprintAt > 600
        if !isNew && !throttleExpired {
            fingerprintLock.unlock()
            return
        }
        lastIdentifierFingerprint = fingerprint
        lastFingerprintAt = now
        fingerprintLock.unlock()

        podcasts.notice("podcasts AX identifiers (\(unique.count, privacy: .public) 个):\n\(fingerprint, privacy: .public)")
    }

    /// 60 秒内只说一次，轮询不会把日志冲垮。
    private static var lastMissAt: CFTimeInterval = 0
    private static let missLock = NSLock()

    static func podcastsMiss(windowTitle: String, nodesVisited: Int, recognised: Int) {
        missLock.lock()
        let now = CACurrentMediaTime()
        guard now - lastMissAt > 60 else {
            missLock.unlock()
            return
        }
        lastMissAt = now
        missLock.unlock()

        podcasts.error(
            "播客「\(windowTitle, privacy: .public)」没认出任何界面元素（遍历 \(nodesVisited, privacy: .public) 个节点，已识别 \(recognised, privacy: .public) 个）—— Apple 多半改了 AX identifier。"
        )
    }

    static func podcastsUnrecognised(windowTitle: String) {
        podcasts.error("播客「\(windowTitle, privacy: .public)」的传输按钮按不动，且菜单项也没匹配上。")
    }
}
