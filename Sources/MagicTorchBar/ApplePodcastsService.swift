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
        if let app = runningPodcastsApplication() {
            if app.isHidden { app.unhide() }
            app.activate(options: [.activateIgnoringOtherApps])
        }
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
                if let target,
                   AXUIElementPerformAction(target, kAXPressAction as CFString) == .success {
                    handled = true
                }
            }

            if !handled {
                let titles: [String]
                switch kind {
                case .playPause:
                    titles = ["暂停", "播放", "暂停播放", "Pause", "Play"]
                case .skipBackward:
                    titles = ["倒回", "快退", "上一集", "Rewind", "Back", "Skip Backward", "Previous"]
                case .skipForward:
                    titles = ["快进", "下一集", "Forward", "Skip Forward", "Next"]
                }
                _ = self?.pressMenuControlItem(appElement: appEl, matchingAny: titles)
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
              let items = axChildren(of: controlsMenu) else {
            return nil
        }

        for item in items {
            let title = axString(item, attribute: kAXTitleAttribute) ?? ""
            let enabled = axBool(item, attribute: kAXEnabledAttribute) ?? true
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
              let items = axChildren(of: controlsMenu) else {
            return false
        }

        for candidate in titles {
            for item in items {
                let title = axString(item, attribute: kAXTitleAttribute) ?? ""
                let enabled = axBool(item, attribute: kAXEnabledAttribute) ?? true
                guard enabled else { continue }
                if title == candidate || title.hasPrefix(candidate) {
                    if AXUIElementPerformAction(item, kAXPressAction as CFString) == .success {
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
              let topItems = axChildren(of: menuBar as! AXUIElement) else {
            return nil
        }

        for topItem in topItems {
            let title = axString(topItem, attribute: kAXTitleAttribute) ?? ""
            if title == "控制" || title == "Controls" {
                return axChildren(of: topItem)?.first
            }
        }
        return nil
    }

    private func inspectWindows(appElement: AXUIElement) -> WindowSnapshot {
        var snapshot = WindowSnapshot()
        var windowsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsRef) == .success,
              let windows = windowsRef as? [AXUIElement],
              !windows.isEmpty else {
            return snapshot
        }

        for window in windows {
            var visited = 0
            var episodeTitle = ""
            var subtitleOrDate = ""
            var pageCollectionID: Int?
            var pageShowTitle = ""
            var pageCreator = ""
            var episodeRowMatched = false

            traverseAX(
                element: window,
                depth: 0,
                maxDepth: 14,
                visited: &visited,
                maxNodes: 500
            ) { element in
                let ident = axString(element, attribute: kAXIdentifierAttribute) ?? ""
                guard !ident.isEmpty else { return }

                if ident.hasPrefix("podcasts.miniPlayer.contentView") {
                    if ident.contains("isPlaying=true") {
                        snapshot.contentViewPlaying = true
                    } else if ident.contains("isPlaying=false") {
                        snapshot.contentViewPlaying = false
                    }
                } else if ident == "podcasts.miniPlayer.leadingTransportControl" {
                    snapshot.rewindButton = element
                } else if ident == "podcasts.miniPlayer.playbackTransportControl" {
                    snapshot.playPauseButton = element
                    let text = axBestText(element)
                    if !text.isEmpty {
                        let lower = text.lowercased()
                        snapshot.buttonPlaying = text.contains("暂停")
                            || text.contains("播放中")
                            || lower.contains("pause")
                            || lower.contains("playing")
                    }
                } else if ident == "podcasts.miniPlayer.trailingTransportControl" {
                    snapshot.forwardButton = element
                } else if ident.hasPrefix("podcasts.miniPlayer.metadataRegion") {
                    let parsed = extractMiniPlayerMetadata(from: element)
                    if !parsed.title.isEmpty {
                        episodeTitle = parsed.title
                    }
                    if !parsed.subtitle.isEmpty {
                        subtitleOrDate = parsed.subtitle
                    }
                } else if ident.hasPrefix("podcasts.shelfItem.showHeaderRegular") {
                    if pageCollectionID == nil {
                        pageCollectionID = extractCollectionID(from: ident)
                    }
                } else if ident == "podcasts.productPage.showTitle" {
                    if pageShowTitle.isEmpty {
                        pageShowTitle = axBestText(element)
                    }
                } else if ident == "podcasts.productPage.showProvider" {
                    if pageCreator.isEmpty {
                        pageCreator = axBestText(element)
                    }
                } else if !episodeTitle.isEmpty,
                          !episodeRowMatched,
                          ident.hasPrefix("podcasts.shelfItem.episodeSingleShowList") {
                    if containsText(episodeTitle, in: element) {
                        episodeRowMatched = true
                    }
                }
            }

            if !episodeTitle.isEmpty {
                let winTitle = axString(window, attribute: kAXTitleAttribute)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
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

    private func extractMiniPlayerMetadata(from region: AXUIElement) -> (title: String, subtitle: String) {
        var title = ""
        var subtitle = ""
        var visited = 0

        traverseAX(element: region, depth: 0, maxDepth: 4, visited: &visited, maxNodes: 24) { child in
            let ident = axString(child, attribute: kAXIdentifierAttribute) ?? ""
            let role = axString(child, attribute: kAXRoleAttribute) ?? ""

            if ident == "podcasts.miniPlayer.artwork" {
                return
            }
            if ident == "podcasts.miniPlayer.subtitle" {
                let text = axBestText(child)
                if !text.isEmpty {
                    subtitle = text
                }
                return
            }

            if (role == "AXGenericElement" || role == kAXStaticTextRole as String), title.isEmpty {
                let text = axBestText(child)
                if !text.isEmpty && text != "迷你播放器插图" && !isDateText(text) {
                    title = text
                }
            }
        }

        return (title, subtitle)
    }

    private func extractCollectionID(from identifier: String) -> Int? {
        guard let range = identifier.range(of: #"id=(\d+)"#, options: .regularExpression) else {
            return nil
        }
        let match = identifier[range].replacingOccurrences(of: "id=", with: "")
        return Int(match)
    }

    private func containsText(_ needle: String, in element: AXUIElement) -> Bool {
        let prefix = String(needle.prefix(16))
        guard !prefix.isEmpty else { return false }
        var visited = 0
        var matched = false
        traverseAX(element: element, depth: 0, maxDepth: 4, visited: &visited, maxNodes: 20) { child in
            guard !matched else { return }
            let text = axBestText(child)
            if text.contains(prefix) {
                matched = true
            }
        }
        return matched
    }

    private func traverseAX(
        element: AXUIElement,
        depth: Int,
        maxDepth: Int,
        visited: inout Int,
        maxNodes: Int,
        visitor: (AXUIElement) -> Void
    ) {
        guard depth <= maxDepth, visited < maxNodes else { return }
        visited += 1
        visitor(element)

        guard let children = axChildren(of: element) else { return }
        for child in children {
            if visited >= maxNodes { break }
            traverseAX(
                element: child,
                depth: depth + 1,
                maxDepth: maxDepth,
                visited: &visited,
                maxNodes: maxNodes,
                visitor: visitor
            )
        }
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

    // MARK: - AX Helpers

    private func axBestText(_ element: AXUIElement) -> String {
        let desc = axString(element, attribute: kAXDescriptionAttribute)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !desc.isEmpty { return desc }
        let title = axString(element, attribute: kAXTitleAttribute)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !title.isEmpty { return title }
        let value = axString(element, attribute: kAXValueAttribute)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value
    }

    private func axChildren(of element: AXUIElement) -> [AXUIElement]? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success else {
            return nil
        }
        return value as? [AXUIElement]
    }

    private func axString(_ element: AXUIElement, attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let ref = value else {
            return nil
        }
        return ref as? String
    }

    private func axBool(_ element: AXUIElement, attribute: String) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let ref = value else {
            return nil
        }
        return ref as? Bool
    }
}
