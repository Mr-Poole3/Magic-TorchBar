import AppKit
import ApplicationServices
import Foundation

struct PodcastEpisode: Equatable {
    let title: String
    let showName: String
    let creatorName: String
    let dateOrHint: String

    var key: String {
        title
    }

    var subtitle: String {
        let trimmedShow = showName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedCreator = creatorName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedShow.isEmpty && !trimmedCreator.isEmpty {
            if trimmedShow.caseInsensitiveCompare(trimmedCreator) == .orderedSame {
                return trimmedShow
            }
            return "\(trimmedShow) · \(trimmedCreator)"
        }
        if !trimmedCreator.isEmpty { return trimmedCreator }
        if !trimmedShow.isEmpty { return trimmedShow }
        if !dateOrHint.isEmpty { return dateOrHint }
        return "Apple 播客"
    }
}

final class ApplePodcastsService {
    static let shared = ApplePodcastsService()

    private let podcastsBundleID = "com.apple.podcasts"
    private let axQueue = DispatchQueue(label: "com.magictorchbar.applepodcasts")

    private var pollTimer: Timer?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var isMonitoring = false
    private var isPolling = false

    private(set) var isRunning = false
    private(set) var isPlaying = false
    private(set) var currentEpisode: PodcastEpisode?
    private(set) var currentArtwork: NSImage?

    private var lastFetchedTitleKey: String?
    private var cachedShowName: String?
    private var cachedCreatorName: String?

    var onStateChanged: (() -> Void)?

    private init() {}

    // MARK: - Monitoring

    func startMonitoring() {
        guard !isMonitoring else { return }
        isMonitoring = true

        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            let obs = nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.pollPodcastsState()
            }
            workspaceObservers.append(obs)
        }

        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.pollPodcastsState()
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer

        pollPodcastsState()
    }

    func stopMonitoring() {
        isMonitoring = false
        pollTimer?.invalidate()
        pollTimer = nil
        let nc = NSWorkspace.shared.notificationCenter
        workspaceObservers.forEach { nc.removeObserver($0) }
        workspaceObservers.removeAll()
    }

    // MARK: - Controls

    func playPause() {
        performTransportAction(kind: .playPause)
    }

    func skipBackward() {
        performTransportAction(kind: .skipBackward)
    }

    func skipForward() {
        performTransportAction(kind: .skipForward)
    }

    func activatePodcastsApp() {
        guard let app = runningPodcastsApplication() else { return }
        SystemControlService.shared.activateApplication(app)
    }

    private enum TransportKind {
        case playPause
        case skipBackward
        case skipForward
    }

    private func performTransportAction(kind: TransportKind) {
        guard let app = runningPodcastsApplication(), AXIsProcessTrusted() else { return }
        let pid = app.processIdentifier

        axQueue.async { [weak self] in
            let appEl = AXUIElementCreateApplication(pid)
            var handled = false

            if let snapshot = self?.inspectWindows(appElement: appEl) {
                let target: AXUIElement?
                switch kind {
                case .playPause: target = snapshot.playPauseButton
                case .skipBackward: target = snapshot.rewindButton
                case .skipForward: target = snapshot.forwardButton
                }
                if let target, AXSupport.press(target) {
                    handled = true
                }
            }

            if !handled {
                let titles: [String]
                switch kind {
                case .playPause:
                    titles = ["暂停", "播放", "暂停播放", "Pause", "Play"]
                case .skipBackward:
                    // 中文界面实测是「倒回15秒」，靠 hasPrefix 命中「倒回」。
                    // 注意「跳过30秒」是前进不是后退，别放这一组。
                    titles = ["倒回", "快退", "上一集", "Rewind", "Back", "Skip Backward", "Previous"]
                case .skipForward:
                    // 中文界面实测是「跳过30秒」—— 原来只列「快进」，前进键一直静默无响应。
                    titles = ["跳过", "快进", "下一集", "Forward", "Skip Forward", "Skip", "Next"]
                }
                let pressed = self?.pressMenuControlItem(appElement: appEl, matchingAny: titles) ?? false
                if !pressed {
                    TorchBarLog.podcastsUnrecognised(windowTitle: "transport \(kind)")
                }
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                self?.pollPodcastsState()
            }
        }
    }

    // MARK: - Polling

    private func runningPodcastsApplication() -> NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first {
            $0.bundleIdentifier == podcastsBundleID && !$0.isTerminated
        }
    }

    func pollPodcastsState() {
        guard let app = runningPodcastsApplication() else {
            let hadState = isRunning || isPlaying || currentEpisode != nil
            isRunning = false
            isPlaying = false
            currentEpisode = nil
            currentArtwork = nil
            lastFetchedTitleKey = nil
            cachedShowName = nil
            cachedCreatorName = nil
            if hadState {
                onStateChanged?()
            }
            return
        }

        guard AXIsProcessTrusted() else {
            let runningChanged = !isRunning
            isRunning = true
            if runningChanged {
                onStateChanged?()
            }
            return
        }

        guard !isPolling else { return }
        isPolling = true
        let pid = app.processIdentifier

        axQueue.async { [weak self] in
            guard let self else { return }
            let appEl = AXUIElementCreateApplication(pid)
            let menuPlaying = self.detectMenuPlayingState(appElement: appEl)
            let winSnapshot = self.inspectWindows(appElement: appEl)

            let resolvedPlaying = winSnapshot.buttonPlaying ?? menuPlaying ?? winSnapshot.contentViewPlaying ?? false
            let resolvedEpisode = winSnapshot.episode
            let resolvedCollectionID = winSnapshot.collectionID

            DispatchQueue.main.async {
                self.isPolling = false
                guard self.runningPodcastsApplication() != nil else { return }
                self.applyPolledState(
                    isPlaying: resolvedPlaying,
                    episode: resolvedEpisode,
                    collectionID: resolvedCollectionID
                )
            }
        }
    }

    private func applyPolledState(
        isPlaying playingNow: Bool,
        episode rawEpisode: PodcastEpisode?,
        collectionID: Int?
    ) {
        let runningChanged = !isRunning
        let playingChanged = (isPlaying != playingNow)
        let previousTitle = currentEpisode?.title

        isRunning = true
        isPlaying = playingNow

        var episodeChanged = false
        if let rawEpisode {
            let titleChanged = (previousTitle != rawEpisode.title)
            if titleChanged {
                cachedShowName = nil
                cachedCreatorName = nil
                currentArtwork = nil
            }

            let resolvedShow = cachedShowName ?? rawEpisode.showName
            let resolvedCreator = cachedCreatorName ?? rawEpisode.creatorName
            let mergedEpisode = PodcastEpisode(
                title: rawEpisode.title,
                showName: resolvedShow,
                creatorName: resolvedCreator,
                dateOrHint: rawEpisode.dateOrHint
            )
            episodeChanged = (currentEpisode != mergedEpisode)
            currentEpisode = mergedEpisode

            if titleChanged || lastFetchedTitleKey != rawEpisode.title {
                fetchMetadataIfNeeded(for: mergedEpisode, collectionID: collectionID)
            }
        }

        if runningChanged || playingChanged || episodeChanged {
            onStateChanged?()
        }
    }

    private func fetchMetadataIfNeeded(for episode: PodcastEpisode, collectionID: Int?) {
        let titleKey = episode.title
        guard lastFetchedTitleKey != titleKey else { return }
        lastFetchedTitleKey = titleKey

        LyricsFetcher.shared.fetchPodcastMetadata(
            episodeTitle: episode.title,
            showHint: episode.showName,
            collectionID: collectionID
        ) { [weak self] metadata in
            guard let self, self.currentEpisode?.title == titleKey, let metadata else { return }
            self.cachedShowName = metadata.showName
            self.cachedCreatorName = metadata.creatorName
            if let artwork = metadata.artwork {
                self.currentArtwork = artwork
            }
            if let existing = self.currentEpisode {
                let showName = (metadata.showName?.isEmpty == false) ? metadata.showName! : existing.showName
                let creatorName = (metadata.creatorName?.isEmpty == false) ? metadata.creatorName! : existing.creatorName
                self.currentEpisode = PodcastEpisode(
                    title: existing.title,
                    showName: showName,
                    creatorName: creatorName,
                    dateOrHint: existing.dateOrHint
                )
            }
            self.onStateChanged?()
        }
    }

    // MARK: - Accessibility Inspection

    private struct WindowSnapshot {
        var buttonPlaying: Bool?
        var contentViewPlaying: Bool?
        var episode: PodcastEpisode?
        var collectionID: Int?
        var playPauseButton: AXUIElement?
        var rewindButton: AXUIElement?
        var forwardButton: AXUIElement?
    }

    private func detectMenuPlayingState(appElement: AXUIElement) -> Bool? {
        guard let controlsMenu = findControlsMenu(appElement: appElement),
              let items = AXSupport.children(of: controlsMenu) else {
            return nil
        }

        for item in items {
            let title = AXSupport.string(item, attribute: kAXTitleAttribute) ?? ""
            let enabled = AXSupport.bool(item, attribute: kAXEnabledAttribute) ?? true
            guard enabled else { continue }
            if title == "暂停" || title == "暂停播放" || title == "Pause" || title == "Pause Playback" {
                return true
            }
            if title == "播放" || title == "Play" {
                return false
            }
        }
        return nil
    }

    private func pressMenuControlItem(appElement: AXUIElement, matchingAny titles: [String]) -> Bool {
        guard let controlsMenu = findControlsMenu(appElement: appElement),
              let items = AXSupport.children(of: controlsMenu) else {
            return false
        }

        for candidate in titles {
            for item in items {
                let title = AXSupport.string(item, attribute: kAXTitleAttribute) ?? ""
                let enabled = AXSupport.bool(item, attribute: kAXEnabledAttribute) ?? true
                guard enabled else { continue }
                if title == candidate || title.hasPrefix(candidate) {
                    if AXSupport.press(item) {
                        return true
                    }
                }
            }
        }
        return false
    }

    private func findControlsMenu(appElement: AXUIElement) -> AXUIElement? {
        var menuBarRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXMenuBarAttribute as CFString, &menuBarRef) == .success,
              let menuBar = menuBarRef,
              let topItems = AXSupport.children(of: menuBar as! AXUIElement) else {
            return nil
        }

        for topItem in topItems {
            let title = AXSupport.string(topItem, attribute: kAXTitleAttribute) ?? ""
            if title == "控制" || title == "Controls" {
                return AXSupport.children(of: topItem)?.first
            }
        }
        return nil
    }

    private func inspectWindows(appElement: AXUIElement) -> WindowSnapshot {
        var snapshot = WindowSnapshot()

        // 迷你播放器不在 AXWindows 里 —— 播客窗口全关、只剩菜单栏小窗在播时，
        // AXWindows 实测是空数组。所以拿不到窗口就退到整个应用的子树。
        var roots: [AXUIElement] = []
        var windowsRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsRef) == .success,
           let windows = windowsRef as? [AXUIElement],
           !windows.isEmpty {
            roots = windows
        } else {
            roots = [appElement]
        }

        for window in roots {
            var visited = 0
            var episodeTitle = ""
            var subtitleOrDate = ""
            var pageCollectionID: Int?
            var pageShowTitle = ""
            var pageCreator = ""
            var episodeRowMatched = false
            var recognised = 0
            var seenIdentifiers: [String] = []
            // 标识符全都对不上时的备用候选。
            var untaggedTitles: [String] = []
            var metadataRegionMatched = false

            AXSupport.traverse(
                element: window,
                depth: 0,
                maxDepth: 14,
                visited: &visited,
                maxNodes: 500
            ) { element in
                let ident = AXSupport.string(element, attribute: kAXIdentifierAttribute) ?? ""
                guard !ident.isEmpty else {
                    // 没标识符的节点：留作文本兜底的候选。
                    let text = AXSupport.bestText(element)
                    if !text.isEmpty {
                        untaggedTitles.append(text)
                    }
                    return
                }
                guard let role = PodcastsAXIdentifier.classify(ident) else { return }
                recognised += 1
                seenIdentifiers.append(ident)

                switch role {
                case .miniPlayerContent(let playing):
                    if let playing {
                        snapshot.contentViewPlaying = playing
                    }
                case .transportLeading:
                    snapshot.rewindButton = element
                case .transportPlayPause:
                    snapshot.playPauseButton = element
                    let text = AXSupport.bestText(element)
                    if !text.isEmpty {
                        let lower = text.lowercased()
                        snapshot.buttonPlaying = text.contains("暂停")
                            || text.contains("播放中")
                            || lower.contains("pause")
                            || lower.contains("playing")
                    }
                case .transportTrailing:
                    snapshot.forwardButton = element
                case .metadataRegion:
                    metadataRegionMatched = true
                    let parsed = extractMiniPlayerMetadata(from: element)
                    if !parsed.title.isEmpty {
                        episodeTitle = parsed.title
                    }
                    if !parsed.subtitle.isEmpty {
                        subtitleOrDate = parsed.subtitle
                    }
                case .showHeader(let collectionID):
                    if pageCollectionID == nil {
                        pageCollectionID = collectionID
                    }
                case .showTitle:
                    if pageShowTitle.isEmpty {
                        pageShowTitle = AXSupport.bestText(element)
                    }
                case .showProvider:
                    if pageCreator.isEmpty {
                        pageCreator = AXSupport.bestText(element)
                    }
                case .episodeRow:
                    if !episodeTitle.isEmpty,
                       !episodeRowMatched,
                       containsText(episodeTitle, in: element) {
                        episodeRowMatched = true
                    }
                case .artwork, .subtitle:
                    break
                }
            }

            // 兜底：标识符全都对不上时，才用「最像单集标题的那条文本」。
            // recognised > 0 说明界面结构还在，只是元数据区没吐标题，此时用同级文本补救是安全的；
            // recognised == 0 说明 Apple 改了整套命名，此时界面里任意文字都可能是集名（列表页有几十条），
            // 猜出来的东西比不显示更糟 —— 只记日志，不动手。
            if episodeTitle.isEmpty, recognised > 0, !metadataRegionMatched {
                let fallback = bestUntaggedTitle(untaggedTitles, excluding: episodeTitle)
                if PodcastsTextFilter.isPlausibleEpisodeTitle(fallback) {
                    episodeTitle = fallback
                }
            }

            if recognised == 0 {
                let winTitle = AXSupport.string(window, attribute: kAXTitleAttribute) ?? ""
                TorchBarLog.podcastsMiss(windowTitle: winTitle, nodesVisited: visited, recognised: recognised)
            } else {
                TorchBarLog.podcastIdentifiers(seenIdentifiers)
            }

            if !episodeTitle.isEmpty {
                let winTitle = AXSupport.string(window, attribute: kAXTitleAttribute)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let matchedShow: String
                let matchedCreator: String
                let matchedCollectionID: Int?

                if episodeRowMatched {
                    matchedShow = pageShowTitle
                    matchedCreator = pageCreator
                    matchedCollectionID = pageCollectionID
                } else if !pageShowTitle.isEmpty && !winTitle.isEmpty && pageShowTitle == winTitle && pageCollectionID != nil {
                    // Fallback if list hasn't scrolled to the episode yet but header matches window
                    matchedShow = ""
                    matchedCreator = ""
                    matchedCollectionID = nil
                } else {
                    matchedShow = ""
                    matchedCreator = ""
                    matchedCollectionID = nil
                }

                snapshot.collectionID = matchedCollectionID
                snapshot.episode = PodcastEpisode(
                    title: episodeTitle,
                    showName: matchedShow,
                    creatorName: matchedCreator,
                    dateOrHint: subtitleOrDate
                )
                break
            }
        }

        return snapshot
    }

    /// 无标识符节点里挑一条最像标题的：优先最长的那条（标题通常比时间/倍速长），
    /// 但先让 `PodcastsTextFilter` 把明显不是标题的滤掉。
    private func bestUntaggedTitle(_ candidates: [String], excluding current: String) -> String {
        candidates
            .filter { !$0.isEmpty && $0 != current && PodcastsTextFilter.isPlausibleEpisodeTitle($0) }
            .max { $0.count < $1.count } ?? ""
    }

    private func extractMiniPlayerMetadata(from region: AXUIElement) -> (title: String, subtitle: String) {
        var title = ""
        var subtitle = ""
        var visited = 0

        AXSupport.traverse(element: region, depth: 0, maxDepth: 4, visited: &visited, maxNodes: 24) { child in
            let ident = AXSupport.string(child, attribute: kAXIdentifierAttribute) ?? ""
            let role = AXSupport.string(child, attribute: kAXRoleAttribute) ?? ""

            if let known = PodcastsAXIdentifier.classify(ident) {
                switch known {
                case .artwork:
                    return
                case .subtitle:
                    let text = AXSupport.bestText(child)
                    if !text.isEmpty {
                        subtitle = text
                    }
                    return
                default:
                    break
                }
            }

            if (role == "AXGenericElement" || role == kAXStaticTextRole as String), title.isEmpty {
                let text = AXSupport.bestText(child)
                if PodcastsTextFilter.isPlausibleEpisodeTitle(text) && !isDateText(text) {
                    title = text
                }
            }
        }

        return (title, subtitle)
    }

    private func containsText(_ needle: String, in element: AXUIElement) -> Bool {
        let prefix = String(needle.prefix(16))
        guard !prefix.isEmpty else { return false }
        var visited = 0
        var matched = false
        AXSupport.traverse(element: element, depth: 0, maxDepth: 4, visited: &visited, maxNodes: 20) { child in
            guard !matched else { return }
            let text = AXSupport.bestText(child)
            if text.contains(prefix) {
                matched = true
            }
        }
        return matched
    }

    private func isDateText(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "今天" || trimmed == "昨天" || trimmed == "前天"
            || trimmed.caseInsensitiveCompare("Today") == .orderedSame
            || trimmed.caseInsensitiveCompare("Yesterday") == .orderedSame {
            return true
        }
        if trimmed.range(of: #"^\d{1,2}月\d{1,2}日$"#, options: .regularExpression) != nil {
            return true
        }
        if trimmed.range(of: #"^\d{4}年\d{1,2}月\d{1,2}日$"#, options: .regularExpression) != nil {
            return true
        }
        if trimmed.range(of: #"^\d+(天|小时|分钟)前$"#, options: .regularExpression) != nil {
            return true
        }
        return false
    }
}
