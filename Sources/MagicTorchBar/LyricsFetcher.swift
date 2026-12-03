import AppKit
import Foundation

final class LyricsFetcher {
    static let shared = LyricsFetcher()

    private let cacheQueue = DispatchQueue(label: "com.magictorchbar.lyricscache")
    private var lyricsCache: [String: [LyricLine]] = [:]
    private var artworkCache: [String: NSImage] = [:]

    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 6.0
        config.timeoutIntervalForResource = 8.0
        return URLSession(configuration: config)
    }()

    private init() {}

    func fetchLyrics(
        title: String,
        artist: String,
        album: String,
        duration: TimeInterval,
        completion: @escaping ([LyricLine]) -> Void
    ) {
        let key = cacheKey(title: title, artist: artist)
        if let cached = cacheQueue.sync(execute: { lyricsCache[key] }) {
            DispatchQueue.main.async {
                completion(cached)
            }
            return
        }

        let group = DispatchGroup()
        let resultQueue = DispatchQueue(label: "com.magictorchbar.lyricsmerge")
        var neteaseWordLyrics: [LyricLine] = []
        var lrclibLyrics: [LyricLine] = []
        var neteaseLineLyrics: [LyricLine] = []

        group.enter()
        fetchFromNetEase(title: title, artist: artist, duration: duration) { yrcLines, lrcLines in
            resultQueue.sync {
                neteaseWordLyrics = yrcLines
                neteaseLineLyrics = lrcLines
            }
            group.leave()
        }

        group.enter()
        fetchFromLRCLIB(title: title, artist: artist, album: album, duration: duration) { lines in
            resultQueue.sync {
                lrclibLyrics = lines
            }
            group.leave()
        }

        group.notify(queue: .main) { [weak self] in
            let chosen: [LyricLine]
            if !neteaseWordLyrics.isEmpty {
                chosen = neteaseWordLyrics
            } else if !lrclibLyrics.isEmpty {
                chosen = lrclibLyrics
            } else {
                chosen = neteaseLineLyrics
            }

            if !chosen.isEmpty {
                self?.cacheQueue.sync {
                    self?.lyricsCache[key] = chosen
                }
            }
            completion(chosen)
        }
    }

    func fetchArtworkFallback(
        title: String,
        artist: String,
        completion: @escaping (NSImage?) -> Void
    ) {
        let key = cacheKey(title: title, artist: artist)
        if let cached = cacheQueue.sync(execute: { artworkCache[key] }) {
            DispatchQueue.main.async {
                completion(cached)
            }
            return
        }

        let term = [artist, title]
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .joined(separator: " ")
        guard var components = URLComponents(string: "https://itunes.apple.com/search") else {
            DispatchQueue.main.async { completion(nil) }
            return
        }
        components.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "1")
        ]
        guard let url = components.url else {
            DispatchQueue.main.async { completion(nil) }
            return
        }

        session.dataTask(with: url) { [weak self] data, _, _ in
            guard let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let results = json["results"] as? [[String: Any]],
                  let first = results.first,
                  let artStr = first["artworkUrl100"] as? String,
                  let artURL = URL(string: artStr.replacingOccurrences(of: "100x100bb", with: "256x256bb")) else {
                DispatchQueue.main.async { completion(nil) }
                return
            }

            self?.session.dataTask(with: artURL) { imgData, _, _ in
                let image = imgData.flatMap { NSImage(data: $0) }
                if let image {
                    self?.cacheQueue.sync {
                        self?.artworkCache[key] = image
                    }
                }
                DispatchQueue.main.async {
                    completion(image)
                }
            }.resume()
        }.resume()
    }

    // MARK: - NetEase Cloud Music

    private func fetchFromNetEase(
        title: String,
        artist: String,
        duration: TimeInterval,
        completion: @escaping (_ yrcLines: [LyricLine], _ lrcLines: [LyricLine]) -> Void
    ) {
        let query = [title, artist]
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .joined(separator: " ")
        guard var components = URLComponents(string: "https://music.163.com/api/search/get/web") else {
            completion([], [])
            return
        }
        components.queryItems = [
            URLQueryItem(name: "s", value: query),
            URLQueryItem(name: "type", value: "1"),
            URLQueryItem(name: "limit", value: "3")
        ]
        guard let searchURL = components.url else {
            completion([], [])
            return
        }

        var request = URLRequest(url: searchURL)
        request.setValue("https://music.163.com", forHTTPHeaderField: "Referer")

        session.dataTask(with: request) { [weak self] data, _, _ in
            guard let self,
                  let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let result = json["result"] as? [String: Any],
                  let songs = result["songs"] as? [[String: Any]],
                  let songID = self.pickBestSongID(songs: songs, title: title, artist: artist, duration: duration) else {
                completion([], [])
                return
            }

            guard var lyricComp = URLComponents(string: "https://music.163.com/api/song/lyric") else {
                completion([], [])
                return
            }
            lyricComp.queryItems = [
                URLQueryItem(name: "id", value: "\(songID)"),
                URLQueryItem(name: "lv", value: "1"),
                URLQueryItem(name: "yv", value: "1")
            ]
            guard let lyricURL = lyricComp.url else {
                completion([], [])
                return
            }

            var lyricReq = URLRequest(url: lyricURL)
            lyricReq.setValue("https://music.163.com", forHTTPHeaderField: "Referer")

            self.session.dataTask(with: lyricReq) { lyricData, _, _ in
                guard let lyricData,
                      let lJson = try? JSONSerialization.jsonObject(with: lyricData) as? [String: Any] else {
                    completion([], [])
                    return
                }

                let yrcRaw = (lJson["yrc"] as? [String: Any])?["lyric"] as? String
                let lrcRaw = (lJson["lrc"] as? [String: Any])?["lyric"] as? String

                let yrcLines = yrcRaw.map { LyricsParser.parseYRC($0, trackDuration: duration) } ?? []
                let lrcLines = lrcRaw.map { LyricsParser.parseLRC($0, trackDuration: duration) } ?? []
                completion(yrcLines, lrcLines)
            }.resume()
        }.resume()
    }

    private func pickBestSongID(
        songs: [[String: Any]],
        title: String,
        artist: String,
        duration: TimeInterval
    ) -> Int? {
        let targetTitle = title.lowercased()
        let targetArtist = artist.lowercased()
        var bestID: Int?
        var bestScore = Int.min

        for song in songs {
            guard let id = song["id"] as? Int else { continue }
            var score = 0
            if let name = (song["name"] as? String)?.lowercased() {
                if name == targetTitle { score += 40 }
                else if name.contains(targetTitle) || targetTitle.contains(name) { score += 20 }
            }
            if let artists = song["artists"] as? [[String: Any]] {
                let names = artists.compactMap { ($0["name"] as? String)?.lowercased() }
                if names.contains(where: { $0 == targetArtist || targetArtist.contains($0) || $0.contains(targetArtist) }) {
                    score += 30
                }
            }
            if duration > 0, let durMs = song["duration"] as? Double {
                let diff = abs((durMs / 1000.0) - duration)
                if diff <= 3.0 { score += 20 }
                else if diff <= 8.0 { score += 5 }
                else { score -= 15 }
            }
            if score > bestScore {
                bestScore = score
                bestID = id
            }
        }
        return bestID ?? (songs.first?["id"] as? Int)
    }

    // MARK: - LRCLIB

    private func fetchFromLRCLIB(
        title: String,
        artist: String,
        album: String,
        duration: TimeInterval,
        completion: @escaping ([LyricLine]) -> Void
    ) {
        guard var components = URLComponents(string: "https://lrclib.net/api/get") else {
            completion([])
            return
        }
        var items = [
            URLQueryItem(name: "artist_name", value: artist),
            URLQueryItem(name: "track_name", value: title)
        ]
        if !album.trimmingCharacters(in: .whitespaces).isEmpty {
            items.append(URLQueryItem(name: "album_name", value: album))
        }
        if duration > 0 {
            items.append(URLQueryItem(name: "duration", value: "\(Int(duration.rounded()))"))
        }
        components.queryItems = items

        guard let url = components.url else {
            completion([])
            return
        }

        session.dataTask(with: url) { [weak self] data, _, _ in
            if let data,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let synced = json["syncedLyrics"] as? String,
               !synced.isEmpty {
                let parsed = LyricsParser.parseLRC(synced, trackDuration: duration)
                if !parsed.isEmpty {
                    completion(parsed)
                    return
                }
            }

            self?.searchLRCLIB(title: title, artist: artist, duration: duration, completion: completion)
        }.resume()
    }

    private func searchLRCLIB(
        title: String,
        artist: String,
        duration: TimeInterval,
        completion: @escaping ([LyricLine]) -> Void
    ) {
        let query = [artist, title]
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .joined(separator: " ")
        guard var components = URLComponents(string: "https://lrclib.net/api/search") else {
            completion([])
            return
        }
        components.queryItems = [URLQueryItem(name: "q", value: query)]
        guard let url = components.url else {
            completion([])
            return
        }

        session.dataTask(with: url) { data, _, _ in
            guard let data,
                  let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                completion([])
                return
            }

            for item in list {
                if let synced = item["syncedLyrics"] as? String, !synced.isEmpty {
                    let parsed = LyricsParser.parseLRC(synced, trackDuration: duration)
                    if !parsed.isEmpty {
                        completion(parsed)
                        return
                    }
                }
            }
            completion([])
        }.resume()
    }

    private func cacheKey(title: String, artist: String) -> String {
        "\(title.lowercased())|\(artist.lowercased())"
    }
}
