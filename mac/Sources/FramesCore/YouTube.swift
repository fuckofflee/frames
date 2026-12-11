import Foundation

/// YouTube videos can't be saved as files, so the browser takes pictures from
/// them: the thumbnail, or the frame on screen.
public enum YouTube {
    public static func isSite(_ url: URL) -> Bool {
        guard let host = url.host()?.lowercased() else { return false }
        return host == "youtu.be" || host == "youtube.com" || host.hasSuffix(".youtube.com")
            || host == "youtube-nocookie.com" || host.hasSuffix(".youtube-nocookie.com")
    }

    /// The video an address shows: a watch page, a short, an embed, a short link,
    /// or one of the video's thumbnails.
    public static func videoID(from url: URL) -> String? {
        guard let host = url.host()?.lowercased() else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        var found: String?
        if host == "youtu.be" {
            found = parts.first
        } else if host == "i.ytimg.com" || host.hasSuffix(".ytimg.com") {
            if let i = parts.firstIndex(where: { $0 == "vi" || $0 == "vi_webp" }), parts.indices.contains(i + 1) { found = parts[i + 1] }
        } else if isSite(url) {
            if parts.first == "watch" {
                found = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "v" }?.value
            } else if let first = parts.first, ["shorts", "embed", "live", "v"].contains(first), parts.count > 1 {
                found = parts[1]
            }
        }
        guard let id = found, id.range(of: #"^[A-Za-z0-9_-]{11}$"#, options: .regularExpression) != nil else { return nil }
        return id
    }

    /// Thumbnails to try, largest first. Not every video has the largest one.
    public static func thumbnailCandidates(for id: String) -> [URL] {
        ["maxresdefault", "sddefault", "hqdefault"].compactMap { URL(string: "https://i.ytimg.com/vi/\(id)/\($0).jpg") }
    }

    /// The video's page, starting at a moment when one is given.
    public static func watchURL(for id: String, at seconds: Double? = nil) -> URL {
        var parts = URLComponents(string: "https://www.youtube.com/watch")!
        parts.queryItems = [URLQueryItem(name: "v", value: id)]
        if let seconds, seconds >= 1 { parts.queryItems?.append(URLQueryItem(name: "t", value: "\(Int(seconds))s")) }
        return parts.url!
    }

    /// Where an address asks the video to start, from "t=83", "t=83s" or "t=1m23s".
    public static func startSeconds(in url: URL) -> Int {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard let text = items.first(where: { $0.name == "t" || $0.name == "start" })?.value?.lowercased() else { return 0 }
        if let plain = Int(text.hasSuffix("s") ? String(text.dropLast()) : text) { return max(plain, 0) }
        var total = 0, number = 0
        for character in text {
            if let digit = character.wholeNumberValue { number = number * 10 + digit; continue }
            switch character {
            case "h": total += number * 3600
            case "m": total += number * 60
            case "s": total += number
            default: return 0
            }
            number = 0
        }
        return total + number
    }

    /// A page title without the " - YouTube" YouTube adds to it.
    public static func videoTitle(fromPageTitle title: String) -> String? {
        var text = title.trimmingCharacters(in: .whitespaces)
        if text.hasSuffix(" - YouTube") { text.removeLast(" - YouTube".count) }
        if let notifications = text.range(of: #"^\(\d+\+?\) "#, options: .regularExpression) { text.removeSubrange(notifications) }
        text = text.trimmingCharacters(in: .whitespaces)
        return text.isEmpty || text == "YouTube" ? nil : text
    }
}
