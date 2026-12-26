import Foundation

/// A song in the Apple Music catalog.
public struct CatalogSong: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var artistName: String
    public var albumName: String
    public var url: String
    public var isExplicit: Bool
    /// The recording's ISRC, which copies of it on other releases share.
    public var isrc: String?
    public var durationMillis: Int?
    /// Such as "2026-10-02", or "2026" when Apple knows only the year. A
    /// reissue or compilation keeps the recording's original date.
    public var releaseDate: String?

    public init(id: String, name: String, artistName: String, albumName: String, url: String, isExplicit: Bool,
                isrc: String? = nil, durationMillis: Int? = nil, releaseDate: String? = nil) {
        self.id = id
        self.name = name
        self.artistName = artistName
        self.albumName = albumName
        self.url = url
        self.isExplicit = isExplicit
        self.isrc = isrc
        self.durationMillis = durationMillis
        self.releaseDate = releaseDate
    }
}

/// How Radio identifies a song across plays, stations, and the catalog.
enum SongIdentity {
    /// One key per song, so differently credited plays of it share a match.
    static func key(artist: String, title: String) -> String {
        "\(primaryArtist(artist))|\(normalize(baseTitle(title)))"
    }

    /// The search text for a played song.
    static func searchTerm(artist: String, title: String) -> String {
        let primary = artistParts(artist).first ?? artist
        return "\(primary) \(baseTitle(title))"
    }

    /// A broader search for a song whose first one found nothing: the lead
    /// artist and the title, without other artists or notes, even one the
    /// station cut off before its closing parenthesis. Apple's search finds
    /// nothing when it credits the song without one of the words.
    static func leadSearchTerm(artist: String, title: String) -> String {
        let note = #"\s+[\(\[].*$"#
        let others = #"(\s+(and|with|x|feat|ft|featuring|vs)\b|\s+f/|\s+\+\s|\s*[/,&]).*$"#
        let lead = cut(cut(artist, from: note), from: others)
        return "\(lead) \(cut(cut(baseTitle(title), from: note), from: titleCreditPattern))"
    }

    static func primaryArtist(_ artist: String) -> String {
        normalizeArtist(artistParts(artist).first ?? artist)
    }

    /// Whether two credits name the same act: they match as a whole, or
    /// either one's lead artist is credited anywhere in the other.
    static func sameArtist(_ artist: String, _ other: String) -> Bool {
        let artists = creditedArtists(artist), others = creditedArtists(other)
        return normalizeArtist(artist) == normalizeArtist(other)
            || artists.first.map(others.contains) == true
            || others.first.map(artists.contains) == true
    }

    /// The credit's artists, normalized, lead artist first. This splits more
    /// than `key` does, at "BEYONCE/JAY-Z" and "Usher f/ Pitbull", because
    /// splitting there in `key` would also split names like "HUNTR/X" and
    /// change the keys of logged songs.
    private static func creditedArtists(_ artist: String) -> [String] {
        artist.replacingOccurrences(of: #"\s*(\bf)?/\s*"#, with: "\u{1F}", options: [.regularExpression, .caseInsensitive])
            .split(separator: "\u{1F}")
            .flatMap { artistParts(String($0)) }
            .map(normalizeArtist)
            .filter { !$0.isEmpty }
    }

    /// The title without parenthetical or bracketed notes or a " - " suffix.
    static func baseTitle(_ title: String) -> String {
        var result = title.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*[\)\]]"#, with: "", options: .regularExpression)
        if let dash = result.range(of: " - ") {
            result = String(result[..<dash.lowerBound])
        }
        let trimmed = result.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? title : trimmed
    }

    /// The title as matching compares it: the base title without a trailing
    /// featured credit, as in "Rein Me In Ft. Olivia Dean". `key` keeps the
    /// credit, so logged songs keep their keys.
    static func matchingTitle(_ title: String) -> String {
        normalize(cut(baseTitle(title), from: titleCreditPattern))
    }

    private static let titleCreditPattern = #"\s+(ft|feat|featuring)\b.*$"#

    /// The text before a pattern's match, or all of it when nothing is left.
    private static func cut(_ text: String, from pattern: String) -> String {
        let kept = text.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespaces)
        return kept.isEmpty ? text : kept
    }

    static func normalize(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US"))
            .replacingOccurrences(of: "&", with: " and ")
            .replacingOccurrences(of: "['’`]", with: "", options: .regularExpression)
            .replacingOccurrences(of: #"[^a-z0-9]+"#, with: " ", options: .regularExpression)
        return folded.trimmingCharacters(in: .whitespaces)
    }

    static func normalizeArtist(_ artist: String) -> String {
        let normalized = normalize(artist)
        return normalized.hasPrefix("the ") ? String(normalized.dropFirst(4)) : normalized
    }

    private static func artistParts(_ artist: String) -> [String] {
        artist.replacingOccurrences(
            of: #"\s*(/|,|&|\bfeat\.?|\bft\.?|\bfeaturing\b|\bwith\b|\bx\b|\bvs\.?)\s+"#,
            with: "\u{1F}",
            options: [.regularExpression, .caseInsensitive]
        )
        .split(separator: "\u{1F}")
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty }
    }

    /// Words that mark an alternate recording in a title or album.
    private static let versionPattern =
        #"[\(\[\-]\s*[^\)\]]*\b(live|acoustic|remix|mix|mixed|karaoke|instrumental|demo|unplugged|sped up|slowed|a cappella)\b"#
    private static let liveAlbumPattern =
        #"(\(live\)|\blive (at|from|in|on)\b|\bunplugged\b|\bkaraoke\b|\btribute\b|\bdj mix\b|\bmixed by\b|\bcontinuous mix\b)"#

    static func isAlternateVersion(title: String) -> Bool {
        title.range(of: versionPattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func isAlternateAlbum(_ album: String) -> Bool {
        album.range(of: liveAlbumPattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Whether two catalog songs are copies of one recording: they share an
    /// ISRC, or they have the same title and artist and lengths within three
    /// seconds, as a clean edit and its explicit original do, or a recording
    /// re-released under a new ISRC. A live or remixed version must match
    /// its full title too, so a live take and a remix stay apart.
    static func sameRecording(_ song: CatalogSong, _ other: CatalogSong) -> Bool {
        if let isrc = song.isrc, !isrc.isEmpty, isrc == other.isrc { return true }
        guard let length = song.durationMillis, let otherLength = other.durationMillis, abs(length - otherLength) <= 3000,
              matchingTitle(song.name) == matchingTitle(other.name), sameArtist(song.artistName, other.artistName)
        else { return false }
        let alternate = isAlternateVersion(title: song.name) || isAlternateAlbum(song.albumName)
        let otherAlternate = isAlternateVersion(title: other.name) || isAlternateAlbum(other.albumName)
        return alternate == otherAlternate && (!alternate || normalize(song.name) == normalize(other.name))
    }
}

/// Candidates grouped into recordings, as indices in search order: each
/// group holds the copies of one recording.
func groupCopies(_ candidates: [CatalogSong]) -> [[Int]] {
    var groups: [[Int]] = []
    for (index, candidate) in candidates.enumerated() {
        if let group = groups.firstIndex(where: { SongIdentity.sameRecording(candidates[$0[0]], candidate) }) {
            groups[group].append(index)
        } else {
            groups.append([index])
        }
    }
    return groups
}

/// Picks the catalog song for a played song, or nil when no candidate
/// matches strictly enough to add without review.
public func chooseMatch(artist: String, title: String, candidates: [CatalogSong]) -> CatalogSong? {
    let wantedTitle = SongIdentity.matchingTitle(title)
    let alternateWanted = SongIdentity.isAlternateVersion(title: title)
    let accepted = candidates.filter { candidate in
        guard SongIdentity.sameArtist(artist, candidate.artistName),
              SongIdentity.matchingTitle(candidate.name) == wantedTitle
        else { return false }
        if alternateWanted { return true }
        return !SongIdentity.isAlternateVersion(title: candidate.name) && !SongIdentity.isAlternateAlbum(candidate.albumName)
    }
    return accepted.first(where: \.isExplicit) ?? accepted.first
}
