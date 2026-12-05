import Foundation

/// Apple 从未承诺 Podcasts 的 accessibility identifier 稳定。
/// 所以这里不比对完整字符串，而是拆成语义片段匹配：
/// 去掉任意命名空间前缀（`podcasts.`、`miniPlayer.` 之类）后仍然成立，
/// 改名成 `podcasts.NowPlaying.*` 或换个前缀都还能命中。
enum PodcastsAXRole: Equatable {
    case miniPlayerContent(playing: Bool?)
    case transportLeading
    case transportPlayPause
    case transportTrailing
    case metadataRegion
    case showHeader(collectionID: Int?)
    case showTitle
    case showProvider
    case episodeRow
    case artwork
    case subtitle
}

enum PodcastsAXIdentifier {
    static func classify(_ raw: String) -> PodcastsAXRole? {
        let ident = raw.lowercased()
        guard !ident.isEmpty else { return nil }

        // 先剥离叶子语义，避免被上层关键词抢走。
        if ident.contains("artwork") { return .artwork }
        if ident.contains("subtitle") { return .subtitle }
        if ident.contains("contentview") { return .miniPlayerContent(playing: playingFlag(in: ident)) }

        if ident.contains("transport") {
            if containsAny(ident, ["leading", "rewind", "backward", "previous"]) { return .transportLeading }
            if containsAny(ident, ["trailing", "forward", "next"]) { return .transportTrailing }
            // 只剩 `transport` / `playback` / `playpause` 一种可能：播/暂。
            return .transportPlayPause
        }

        if ident.contains("metadataregion") { return .metadataRegion }
        if ident.contains("showheader") { return .showHeader(collectionID: collectionID(in: ident)) }
        if ident.contains("showtitle") { return .showTitle }
        if ident.contains("provider") { return .showProvider }
        if ident.contains("episodesingleshowlist") { return .episodeRow }
        if ident.contains("shelfitem") && ident.contains("episode") { return .episodeRow }

        return nil
    }

    /// identifier 里内嵌的 `isPlaying=true/false`。拿不到就返回 nil —— 不要假装是 false。
    static func playingFlag(in raw: String) -> Bool? {
        guard let value = firstMatch(in: raw.lowercased(), pattern: #"isplaying\s*[=:]\s*(true|false)"#) else {
            return nil
        }
        return value == "true"
    }

    static func collectionID(in raw: String) -> Int? {
        guard let value = firstMatch(in: raw, pattern: #"id\s*=\s*(\d+)"#) else { return nil }
        return Int(value)
    }

    private static func containsAny(_ text: String, _ needles: [String]) -> Bool {
        needles.contains { text.contains($0) }
    }

    private static func firstMatch(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[range])
    }
}

/// 迷你播放器里会混进时间、倍速之类的文本，别把那些当成单集标题。
enum PodcastsTextFilter {
    static func isPlausibleEpisodeTitle(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (2...160).contains(trimmed.count) else { return false }
        if trimmed == "迷你播放器插图" { return false }
        // 纯时间 `12:34` / `-1:23`
        if trimmed.range(of: #"^-?\d{1,2}:\d{2}$"#, options: .regularExpression) != nil { return false }
        // 倍速 `1.5x` / `2×`
        if trimmed.range(of: #"^\d+(\.\d+)?\s*[x×]$"#, options: .regularExpression) != nil { return false }
        // 纯数字或纯标点
        if trimmed.range(of: #"^[\d\s\p{P}]+$"#, options: .regularExpression) != nil { return false }
        return true
    }
}
