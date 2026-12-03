import AppKit
import Foundation
import QuartzCore

struct AppleMusicTrack: Equatable {
    let title: String
    let artist: String
    let album: String
    let duration: TimeInterval

    var key: String {
        "\(title)|\(artist)|\(album)"
    }
}

final class AppleMusicService {
    static let shared = AppleMusicService()

    private let musicBundleID = "com.apple.Music"
    private let scriptQueue = DispatchQueue(label: "com.magictorchbar.applemusic")
    private var distributedObserver: NSObjectProtocol?
    private var pollTimer: Timer?
    private var isMonitoring = false
    private var isPolling = false

    private(set) var isRunning = false
    private(set) var isPlaying = false
    private(set) var currentTrack: AppleMusicTrack?
    private(set) var currentArtwork: NSImage?
    private(set) var lyrics: [LyricLine] = []
    private(set) var isFetchingLyrics = false

    private var anchorPosition: TimeInterval = 0
    private var anchorTimestamp: CFTimeInterval = 0

    var onStateChanged: (() -> Void)?

    private init() {}

    func currentPlaybackPosition() -> TimeInterval {
        let offset = TouchBarConfig.shared.lyricsTimeOffset
        guard isPlaying else { return max(0, anchorPosition + offset) }
        return max(0, anchorPosition + (CACurrentMediaTime() - anchorTimestamp) + offset)
    }

    func currentLyricSnapshot() -> (text: String, progress: CGFloat, lineKey: String) {
        guard let track = currentTrack else {
            return ("Apple Music", 0.5, "empty")
        }
        if lyrics.isEmpty {
            if isFetchingLyrics {
                return ("正在获取同步歌词...", 0.0, "loading|\(track.key)")
            }
            let fallback = track.artist.isEmpty ? track.title : "\(track.title) · \(track.artist)"
            return (fallback, 1.0, "fallback|\(track.key)")
        }

        let pos = currentPlaybackPosition()

        var activeIndex: Int?
        for idx in lyrics.indices {
            if lyrics[idx].startTime <= pos {
                activeIndex = idx
            } else {
                break
            }
        }

        guard let idx = activeIndex else {
            let first = lyrics[0]
            return (first.text, 0.0, "line|0|\(track.key)")
        }

        let currentLine = lyrics[idx]
        if idx + 1 < lyrics.count,
           pos > currentLine.endTime + 1.5,
           lyrics[idx + 1].startTime - pos <= 6.0 {
            let nextLine = lyrics[idx + 1]
            return (nextLine.text, 0.0, "line|\(idx + 1)|\(track.key)")
        }

        return (currentLine.text, currentLine.progress(at: pos), "line|\(idx)|\(track.key)")
    }

    // MARK: - Monitoring

    func startMonitoring() {
        guard !isMonitoring else { return }
        isMonitoring = true

        distributedObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.Music.playerInfo"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.pollAppleMusicState()
        }

        let timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
            self?.pollAppleMusicState()
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer

        pollAppleMusicState()
    }

    func stopMonitoring() {
        isMonitoring = false
        pollTimer?.invalidate()
        pollTimer = nil
        if let observer = distributedObserver {
            DistributedNotificationCenter.default().removeObserver(observer)
            distributedObserver = nil
        }
    }

    // MARK: - Controls

    func playPause() {
        runMusicCommand("tell application \"Music\" to playpause")
    }

    func nextTrack() {
        runMusicCommand("tell application \"Music\" to next track")
    }

    func previousTrack() {
        runMusicCommand("tell application \"Music\" to previous track")
    }

    func activateMusicApp() {
        if let app = runningMusicApplication() {
            if app.isHidden { app.unhide() }
            app.activate(options: [.activateIgnoringOtherApps])
        }
    }

    private func runMusicCommand(_ source: String) {
        guard isMusicAppRunning() else { return }
        scriptQueue.async { [weak self] in
            var error: NSDictionary?
            let script = NSAppleScript(source: source)
            script?.executeAndReturnError(&error)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                self?.pollAppleMusicState()
            }
        }
    }

    // MARK: - Polling

    private func runningMusicApplication() -> NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first {
            $0.bundleIdentifier == musicBundleID && !$0.isTerminated
        }
    }

    private func isMusicAppRunning() -> Bool {
        runningMusicApplication() != nil
    }

    func pollAppleMusicState() {
        guard isMusicAppRunning() else {
            let hadState = isRunning || isPlaying || currentTrack != nil
            isRunning = false
            isPlaying = false
            currentTrack = nil
            currentArtwork = nil
            lyrics = []
            isFetchingLyrics = false
            if hadState {
                onStateChanged?()
            }
            return
        }

        guard !isPolling else { return }
        isPolling = true

        let scriptSource = """
        tell application "Music"
            set isPl to (player state is playing)
            try
                set tName to (name of current track as string)
                set tArtist to (artist of current track as string)
                set tAlbum to (album of current track as string)
                set tDur to (duration of current track)
                set tPos to (player position)
                return (isPl as string) & (ASCII character 31) & tName & (ASCII character 31) & tArtist & (ASCII character 31) & tAlbum & (ASCII character 31) & (tDur as string) & (ASCII character 31) & (tPos as string)
            on error
                return (isPl as string) & (ASCII character 31)
            end try
        end tell
        """

        scriptQueue.async { [weak self] in
            guard let self else { return }
            let before = CACurrentMediaTime()
            var error: NSDictionary?
            let descriptor = NSAppleScript(source: scriptSource)?.executeAndReturnError(&error)
            let after = CACurrentMediaTime()
            let now = (before + after) * 0.5
            let rawString = descriptor?.stringValue ?? ""

            DispatchQueue.main.async {
                self.isPolling = false
                guard self.isMusicAppRunning() else { return }
                self.applyPollResult(rawString, sampledAt: now)
            }
        }
    }

    private func applyPollResult(_ rawString: String, sampledAt: CFTimeInterval) {
        let parts = rawString.components(separatedBy: "\u{1F}")
        let playingNow = (parts.first?.lowercased() == "true")

        let newTrack: AppleMusicTrack?
        let sampledPos: TimeInterval
        if parts.count >= 6 {
            let title = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
            let artist = parts[2].trimmingCharacters(in: .whitespacesAndNewlines)
            let album = parts[3].trimmingCharacters(in: .whitespacesAndNewlines)
            let duration = Double(parts[4].replacingOccurrences(of: ",", with: ".")) ?? 0
            sampledPos = Double(parts[5].replacingOccurrences(of: ",", with: ".")) ?? 0
            newTrack = title.isEmpty ? nil : AppleMusicTrack(title: title, artist: artist, album: album, duration: duration)
        } else {
            newTrack = nil
            sampledPos = 0
        }

        let runningChanged = !isRunning
        let playingChanged = (isPlaying != playingNow)
        let trackChanged = (currentTrack != newTrack)

        isRunning = true
        isPlaying = playingNow

        if trackChanged || playingChanged {
            anchorPosition = sampledPos
            anchorTimestamp = sampledAt
        } else if isPlaying {
            let predicted = anchorPosition + (sampledAt - anchorTimestamp)
            if abs(predicted - sampledPos) > 0.25 {
                anchorPosition = sampledPos
                anchorTimestamp = sampledAt
            }
        } else {
            anchorPosition = sampledPos
            anchorTimestamp = sampledAt
        }

        if trackChanged {
            currentTrack = newTrack
            currentArtwork = nil
            lyrics = []
            if let track = newTrack {
                isFetchingLyrics = true
                fetchArtworkAndLyrics(for: track)
            } else {
                isFetchingLyrics = false
            }
        }

        if runningChanged || playingChanged || trackChanged {
            onStateChanged?()
        }
    }

    private func fetchArtworkAndLyrics(for track: AppleMusicTrack) {
        scriptQueue.async { [weak self] in
            guard let self else { return }
            var error: NSDictionary?
            let artScript = NSAppleScript(source: "tell application \"Music\" to get raw data of artwork 1 of current track")
            let artDesc = artScript?.executeAndReturnError(&error)
            let embeddedImage = artDesc.flatMap { NSImage(data: $0.data) }

            DispatchQueue.main.async { [weak self] in
                guard let self, self.currentTrack == track else { return }
                if let embeddedImage {
                    self.currentArtwork = embeddedImage
                    self.onStateChanged?()
                } else {
                    LyricsFetcher.shared.fetchArtworkFallback(title: track.title, artist: track.artist) { [weak self] fallback in
                        guard let self, self.currentTrack == track else { return }
                        if let fallback {
                            self.currentArtwork = fallback
                            self.onStateChanged?()
                        }
                    }
                }
            }
        }

        LyricsFetcher.shared.fetchLyrics(
            title: track.title,
            artist: track.artist,
            album: track.album,
            duration: track.duration
        ) { [weak self] lines in
            guard let self, self.currentTrack == track else { return }
            self.lyrics = lines
            self.isFetchingLyrics = false
            self.onStateChanged?()
        }
    }
}
