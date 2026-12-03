import CoreGraphics
import Foundation

struct LyricToken {
    let startTime: TimeInterval
    let endTime: TimeInterval
    let text: String
}

struct LyricLine {
    let startTime: TimeInterval
    let endTime: TimeInterval
    let text: String
    let tokens: [LyricToken]

    func progress(at time: TimeInterval) -> CGFloat {
        if time <= startTime {
            return 0
        }

        if !tokens.isEmpty {
            let totalWeight = Double(max(tokens.reduce(0) { $0 + max($1.text.count, 1) }, 1))
            var accumulated: Double = 0

            for token in tokens {
                let weight = Double(max(token.text.count, 1))
                if time >= token.endTime {
                    accumulated += weight
                } else if time > token.startTime {
                    let duration = max(token.endTime - token.startTime, 0.05)
                    let fraction = min(max((time - token.startTime) / duration, 0), 1)
                    accumulated += weight * fraction
                    break
                } else {
                    break
                }
            }
            return CGFloat(min(max(accumulated / totalWeight, 0), 1))
        }

        let naturalSpan = max(2.2, Double(max(text.count, 1)) * 0.42)
        let rawSpan = max(endTime - startTime, 0.5)
        let span = rawSpan > 8.0 ? min(rawSpan, naturalSpan) : max(rawSpan - 0.12, 0.4)
        let ratio = (time - startTime) / span
        return CGFloat(min(max(ratio, 0), 1))
    }
}

enum LyricsParser {
    private static let lrcTimestampRegex = try? NSRegularExpression(
        pattern: #"\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]"#
    )
    private static let inlineWordRegex = try? NSRegularExpression(
        pattern: #"<(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?>([^<]*)"#
    )
    private static let yrcLineRegex = try? NSRegularExpression(
        pattern: #"^\[(\d+),(\d+)\](.*)$"#
    )
    private static let yrcTokenRegex = try? NSRegularExpression(
        pattern: #"\((\d+),(\d+),\d+\)([^\(]*)"#
    )

    static func parseLRC(_ raw: String, trackDuration: TimeInterval) -> [LyricLine] {
        guard let regex = lrcTimestampRegex else { return [] }
        var entries: [(start: TimeInterval, text: String, tokens: [LyricToken])] = []

        for rawLine in raw.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            let nsLine = trimmed as NSString
            let matches = regex.matches(in: trimmed, range: NSRange(location: 0, length: nsLine.length))
            guard !matches.isEmpty else { continue }

            var timestamps: [TimeInterval] = []
            for match in matches {
                if let time = parseTimestamp(match: match, in: nsLine) {
                    timestamps.append(time)
                }
            }
            guard !timestamps.isEmpty else { continue }

            let bodyStart = matches.last!.range.location + matches.last!.range.length
            let body = nsLine.substring(from: bodyStart).trimmingCharacters(in: .whitespaces)
            guard !body.isEmpty else { continue }

            let parsedEnhanced = parseEnhancedBody(body)
            let cleanText = (parsedEnhanced?.cleanText ?? body)
                .trimmingCharacters(in: .whitespaces)
            guard !cleanText.isEmpty else { continue }

            for start in timestamps {
                let shiftedTokens: [LyricToken]
                if let tokens = parsedEnhanced?.tokens, timestamps.count == 1 {
                    shiftedTokens = tokens
                } else {
                    shiftedTokens = []
                }
                entries.append((start: start, text: cleanText, tokens: shiftedTokens))
            }
        }

        entries.sort { $0.start < $1.start }
        return finalizeLines(entries, trackDuration: trackDuration)
    }

    static func parseYRC(_ raw: String, trackDuration: TimeInterval) -> [LyricLine] {
        guard let lineRegex = yrcLineRegex, let tokenRegex = yrcTokenRegex else { return [] }
        var entries: [(start: TimeInterval, text: String, tokens: [LyricToken])] = []

        for rawLine in raw.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("{") else { continue }

            let nsLine = trimmed as NSString
            guard let lineMatch = lineRegex.firstMatch(in: trimmed, range: NSRange(location: 0, length: nsLine.length)),
                  let lineStartMs = Double(nsLine.substring(with: lineMatch.range(at: 1))),
                  let lineDurMs = Double(nsLine.substring(with: lineMatch.range(at: 2))) else {
                continue
            }

            let body = nsLine.substring(with: lineMatch.range(at: 3))
            let nsBody = body as NSString
            let tokenMatches = tokenRegex.matches(in: body, range: NSRange(location: 0, length: nsBody.length))
            guard !tokenMatches.isEmpty else { continue }

            var tokens: [LyricToken] = []
            var fullText = ""
            for match in tokenMatches {
                guard let startMs = Double(nsBody.substring(with: match.range(at: 1))),
                      let durMs = Double(nsBody.substring(with: match.range(at: 2))) else {
                    continue
                }
                let word = nsBody.substring(with: match.range(at: 3))
                guard !word.isEmpty else { continue }
                let start = startMs / 1000.0
                let end = (startMs + max(durMs, 50)) / 1000.0
                tokens.append(LyricToken(startTime: start, endTime: end, text: word))
                fullText += word
            }

            let cleanText = fullText.trimmingCharacters(in: .whitespaces)
            guard !cleanText.isEmpty else { continue }
            let lineStart = lineStartMs / 1000.0
            let lineEnd = (lineStartMs + max(lineDurMs, 300)) / 1000.0
            if tokens.last?.endTime ?? 0 > lineEnd {
                // Keep token timestamps intact
            }
            entries.append((start: lineStart, text: cleanText, tokens: tokens))
        }

        entries.sort { $0.start < $1.start }
        return finalizeLines(entries, trackDuration: trackDuration)
    }

    private static func parseEnhancedBody(_ body: String) -> (cleanText: String, tokens: [LyricToken])? {
        guard let regex = inlineWordRegex else { return nil }
        let nsBody = body as NSString
        let matches = regex.matches(in: body, range: NSRange(location: 0, length: nsBody.length))
        guard !matches.isEmpty else { return nil }

        var rawTokens: [(start: TimeInterval, text: String)] = []
        var combined = ""
        for match in matches {
            guard let start = parseTimestamp(match: match, in: nsBody) else { continue }
            let word = nsBody.substring(with: match.range(at: 4))
            if !word.isEmpty {
                rawTokens.append((start: start, text: word))
                combined += word
            }
        }
        guard !rawTokens.isEmpty else { return nil }

        var tokens: [LyricToken] = []
        for idx in rawTokens.indices {
            let start = rawTokens[idx].start
            let end = (idx + 1 < rawTokens.count) ? max(rawTokens[idx + 1].start, start + 0.08) : (start + 0.45)
            tokens.append(LyricToken(startTime: start, endTime: end, text: rawTokens[idx].text))
        }
        return (combined, tokens)
    }

    private static func parseTimestamp(match: NSTextCheckingResult, in text: NSString) -> TimeInterval? {
        guard let minutes = Double(text.substring(with: match.range(at: 1))),
              let seconds = Double(text.substring(with: match.range(at: 2))) else {
            return nil
        }
        var fraction: Double = 0
        let fracRange = match.range(at: 3)
        if fracRange.location != NSNotFound {
            let fracStr = text.substring(with: fracRange)
            if let value = Double(fracStr) {
                let divisor = pow(10.0, Double(fracStr.count))
                fraction = value / divisor
            }
        }
        return minutes * 60.0 + seconds + fraction
    }

    private static func finalizeLines(
        _ entries: [(start: TimeInterval, text: String, tokens: [LyricToken])],
        trackDuration: TimeInterval
    ) -> [LyricLine] {
        var result: [LyricLine] = []
        result.reserveCapacity(entries.count)

        for idx in entries.indices {
            let entry = entries[idx]
            let fallbackEnd = trackDuration > entry.start
                ? trackDuration
                : (entry.tokens.last?.endTime ?? (entry.start + 5.0))
            let nextStart = (idx + 1 < entries.count) ? entries[idx + 1].start : fallbackEnd
            let endTime = max(entry.start + 0.3, nextStart)
            result.append(LyricLine(
                startTime: entry.start,
                endTime: endTime,
                text: entry.text,
                tokens: entry.tokens
            ))
        }
        return result
    }
}
