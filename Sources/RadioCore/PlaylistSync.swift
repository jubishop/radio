import Foundation

/// Music.app's state during one sync. After a failure, the rest of the sync
/// skips Music.app and leaves its work for the next sync.
struct MusicAppSession {
    var failure: String?
    var succeeded = false
    /// Apple's current title, artist, and album of each catalog song
    /// Music.app couldn't find this sync, so Radio asks Apple about a song
    /// once a sync; nil for a song Apple no longer has.
    var current: [String: MusicAppSong?] = [:]
    /// Songs whose title or artist Apple changed since Radio stored them.
    var renamed = 0
}

/// Keeps Radio's playlists in order of each song's latest play on any
/// station: a few of the most recently played in "Radio", a few of the newest
/// releases in "Radio (New)", a few chosen by the user's plays and skips in
/// "Radio (Unplayed)" (see Listens.swift), and many more of the most
/// recently played in "Radio Archive". Music.app makes
/// every change to the playlists: it adds
/// and moves songs by placing them at the end, and drops songs that fall past
/// a playlist's limit. The web API only adds songs to the library, so
/// Music.app can find them.
extension Radio {
    public static let playlistName = "Radio"
    public static let newPlaylistName = "Radio (New)"
    public static let unplayedPlaylistName = "Radio (Unplayed)"
    public static let archivePlaylistName = "Radio Archive"

    /// How long a song added to the library through the web API may take to
    /// reach Music.app. Until then, songs played after it wait, so the
    /// playlist stays in play order; after it, they go ahead without it.
    static let librarySyncDelay: TimeInterval = 60 * 60

    func name(of kind: Playlist.Kind) -> String {
        switch kind {
        case .recent: Self.playlistName
        case .newest: Self.newPlaylistName
        case .unheard: Self.unplayedPlaylistName
        case .archive: Self.archivePlaylistName
        }
    }

    /// How many songs a playlist keeps.
    func limit(of kind: Playlist.Kind) -> Int {
        switch kind {
        case .recent, .newest, .unheard: playlistLimit
        case .archive: archiveLimit
        }
    }

    /// Records catalog titles for matches saved before Radio stored them,
    /// since Music.app finds entries by title and artist.
    func fillCatalogDetails(client: AppleMusicClient) async throws {
        let missing = try store.catalogIDsMissingDetails()
        guard !missing.isEmpty else { return }
        for song in try await client.songs(ids: missing) {
            try store.setCatalogDetails(song)
        }
    }

    /// Records the release date of each matched song Radio hasn't looked
    /// up, which "Radio (New)" goes by, or an empty one when Apple has none
    /// or no longer has the song.
    func fillReleaseDates(client: AppleMusicClient) async throws {
        let missing = try store.catalogIDsMissingReleaseDates()
        guard !missing.isEmpty else { return }
        var dates = Dictionary(uniqueKeysWithValues: missing.map { ($0, "") })
        for song in try await client.songs(ids: missing) {
            dates[song.id] = song.releaseDate ?? ""
        }
        try store.recordReleaseDates(dates)
    }

    /// Removes automatic matches that today's matching rules reject, such as
    /// DJ mixes matched before those were recognized, so they're matched
    /// again. A match stays until every playlist holding it has dropped it.
    func replaceRejectedMatches(client: AppleMusicClient, music: inout MusicAppSession) async throws -> Int {
        guard musicApp != nil else { return 0 }
        var replaced = 0
        for song in try store.songs(status: .matched) where song.matchedBy == "auto" {
            guard let catalogID = song.catalogID, let name = song.catalogName, let artist = song.catalogArtist else { continue }
            let catalog = CatalogSong(id: catalogID, name: name, artistName: artist, albumName: song.catalogAlbum ?? "",
                                      url: song.catalogURL ?? "", isExplicit: false)
            guard chooseMatch(artist: song.artist, title: song.title, candidates: [catalog]) == nil else { continue }
            let entry = MusicAppSong(name: name, artist: artist, album: song.catalogAlbum ?? "")
            var removedEverywhere = true
            for kind in try store.playlistsHolding(catalogID: catalogID) {
                var playlist = try store.playlist(kind)
                if try await !removeEntry(catalogID: catalogID, song: entry, client: client, playlist: &playlist, music: &music) {
                    removedEverywhere = false
                }
            }
            if removedEverywhere {
                try store.resetAutoMatches(catalogID: catalogID)
                replaced += 1
            }
        }
        return replaced
    }

    /// Removes the tracks of songs the user sent back to review, unless a
    /// song matched since still uses one. Returns how many tracks left.
    func removeTracksSentBack(client: AppleMusicClient, music: inout MusicAppSession) async throws -> Int {
        guard musicApp != nil else { return 0 }
        var removed = 0
        for removal in try store.playlistRemovals() {
            guard try !store.isMatched(catalogID: removal.catalogID) else {
                try store.deleteRemoval(catalogID: removal.catalogID)
                continue
            }
            let holding = try store.playlistsHolding(catalogID: removal.catalogID)
            var removedEverywhere = true
            for kind in holding {
                var playlist = try store.playlist(kind)
                if try await !removeEntry(catalogID: removal.catalogID, song: removal.song, client: client,
                                          playlist: &playlist, music: &music) {
                    removedEverywhere = false
                }
            }
            if removedEverywhere {
                try store.deleteRemoval(catalogID: removal.catalogID)
                if !holding.isEmpty { removed += 1 }
            }
        }
        return removed
    }

    /// Syncs the 100-song playlists before the archive, so trouble in the
    /// much larger archive can't hold them up. "Radio (New)" holds the
    /// newest releases, and "Radio (Unplayed)" the songs Radio chose by the
    /// user's plays and skips (see Listens.swift). Without Music.app,
    /// nothing changes. Returns the changes by playlist name.
    func syncPlaylists(client: AppleMusicClient, music: inout MusicAppSession) async throws -> [String: PlaylistChanges] {
        guard musicApp != nil else { return [:] }
        try await renamePlaylist(music: &music)
        try await fillReleaseDates(client: client)
        try await readListens(music: &music)
        try chooseUnheardSongs()
        var changes: [String: PlaylistChanges] = [:]
        for kind in Playlist.Kind.allCases {
            changes[name(of: kind)] = try await syncPlaylist(kind, client: client, music: &music)
        }
        return changes
    }

    /// Gives a renamed playlist its new name in Music.app, which finds it by
    /// its ID: the "Radio (New)" that became "Radio (Unplayed)" on
    /// 2026-10-22. Until then, Music.app would find that playlist by name
    /// for the new "Radio (New)", so a failure stops the sync's Music.app
    /// work.
    private func renamePlaylist(music: inout MusicAppSession) async throws {
        guard let kind = try store.meta(Store.renameKey).flatMap(Playlist.Kind.init(rawValue:)) else { return }
        var playlist = try store.playlist(kind)
        // Renaming involves no song.
        _ = try await perform(.rename, song: MusicAppSong(name: "", artist: "", album: ""), playlist: &playlist, music: &music)
        // Done once Music.app answers, even that the playlist was deleted.
        if music.failure == nil { try store.setMeta(Store.renameKey, nil) }
    }

    /// Leaves one entry per track, drops songs that more recent ones have
    /// pushed out, and places new and re-played songs at the end in play
    /// order, so the playlist ends with the most recent play. Music.app does
    /// them with one delete (see `MusicApp.update`). A song it can't find by
    /// the title and artist Radio stored goes on its own, as Apple may have
    /// renamed it, and so does the first song of a playlist Music.app has to
    /// make. A song whose library track hasn't reached Music.app holds back
    /// the songs played after it, for up to the sync delay.
    private func syncPlaylist(_ kind: Playlist.Kind, client: AppleMusicClient,
                              music: inout MusicAppSession) async throws -> PlaylistChanges {
        var playlist = try store.playlist(kind)
        var changes = PlaylistChanges()
        changes.duplicatesRemoved = await removeDuplicates(from: playlist, music: &music)
        var drops = try store.tracksToDrop(from: kind, limit: limit(of: kind)).filter { $0.song != nil }
        // A replay that more recent plays leave out of the playlist is
        // dropped, not placed.
        let dropping = Set(drops.map(\.catalogID))
        var tracks = try store.tracksToPlace(in: kind, limit: limit(of: kind)).filter { !dropping.contains($0.catalogID) }
        try await requestLibraryAdds(tracks, client: client)
        tracks = tracks.filter { $0.song != nil }

        while !drops.isEmpty || !tracks.isEmpty {
            if playlist.musicID != nil {
                guard let outcomes = try await update(&playlist, dropping: drops, placing: tracks, music: &music) else {
                    guard music.failure == nil else { return changes }
                    // The playlist is gone, and its entries with it, so every
                    // song is new to the one placing makes.
                    drops = []
                    tracks = try store.tracksToPlace(in: kind, limit: limit(of: kind)).filter { $0.song != nil }
                    continue
                }
                let placed = Array(outcomes.dropFirst(drops.count))
                var unfound: [TrackToDrop] = []
                var left: [TrackToDrop] = []
                for (track, outcome) in zip(drops, outcomes) {
                    switch outcome {
                    case .dropped:
                        try store.removePlaylistTrack(from: kind, catalogID: track.catalogID)
                        changes.dropped += 1
                    case .notFound: unfound.append(track)
                    case .placed, .removed, .skipped: left.append(track)
                    }
                }
                drops = left
                let done = placed.firstIndex { $0 != .placed && $0 != .removed } ?? placed.count
                for (track, outcome) in zip(tracks, placed.prefix(done)) {
                    if outcome == .placed {
                        try store.recordPlaced(track, in: kind, at: now())
                        if track.inPlaylist { changes.moved += 1 } else { changes.added += 1 }
                    } else {
                        // Music.app removed the entry but couldn't add it
                        // back; the next sync adds the song again.
                        try store.removePlaylistTrack(from: kind, catalogID: track.catalogID)
                    }
                }
                tracks.removeFirst(done)
                for track in unfound {
                    guard try await removeEntry(catalogID: track.catalogID, song: track.song!, client: client,
                                                playlist: &playlist, music: &music)
                    else { return changes }
                    // Without an ID, the playlist is gone, and its entries with it.
                    guard playlist.musicID != nil else {
                        drops = []
                        tracks = try store.tracksToPlace(in: kind, limit: limit(of: kind)).filter { $0.song != nil }
                        break
                    }
                    changes.dropped += 1
                }
                // Songs left as they were go in the next update, unless
                // Music.app couldn't find the first of them.
                guard playlist.musicID != nil, done < placed.count, placed[done] == .notFound else { continue }
            }
            drops = []
            guard !tracks.isEmpty else { break }
            guard try await placeAlone(tracks.removeFirst(), waitingAfter: tracks.count, kind, client: client,
                                       playlist: &playlist, changes: &changes, music: &music)
            else { return changes }
        }
        return changes
    }

    /// Places one song through Music.app, which makes the playlist if it's
    /// missing and asks Apple for the song's new title if Music.app can't
    /// find it. Returns false when the songs after it have to wait.
    private func placeAlone(_ track: TrackToPlace, waitingAfter later: Int, _ kind: Playlist.Kind,
                            client: AppleMusicClient, playlist: inout Playlist, changes: inout PlaylistChanges,
                            music: inout MusicAppSession) async throws -> Bool {
        guard let result = try await perform(.place, catalogID: track.catalogID, song: track.song!, client: client,
                                             playlist: &playlist, music: &music)
        else { return false }
        switch result {
        case .placed:
            try store.recordPlaced(track, in: kind, at: now())
            if track.inPlaylist { changes.moved += 1 } else { changes.added += 1 }
        case .removed:
            // Music.app removed the entry but couldn't add it back; the next
            // sync adds the song again.
            try store.removePlaylistTrack(from: kind, catalogID: track.catalogID)
        case .notInLibrary:
            let requestedAt = track.libraryRequestedAt ?? now()
            if now().timeIntervalSince(requestedAt) < Self.librarySyncDelay {
                changes.waiting += 1 + later
                return false
            }
            changes.waiting += 1
            // An entry whose track will apparently never reach the library
            // stays where it is.
            if track.inPlaylist { try store.setPosition(in: kind, catalogID: track.catalogID, playedAt: track.latestPlay) }
        case .trackNotFound, .commented, .renamed, .playlistNotFound, .ambiguousPlaylist:
            return false
        }
        return true
    }

    /// Drops and places songs through Music.app at once. Returns nil when
    /// Music.app failed, or when the playlist turned out to be gone, which
    /// Radio then forgets.
    private func update(_ playlist: inout Playlist, dropping drops: [TrackToDrop], placing tracks: [TrackToPlace],
                        music: inout MusicAppSession) async throws -> [MusicAppOutcome]? {
        guard let musicApp, music.failure == nil, let id = playlist.musicID else { return nil }
        let outcomes: [MusicAppOutcome]?
        do {
            outcomes = try await musicApp.update(playlist: id, dropping: drops.map { $0.song! }, placing: tracks.map { $0.song! })
        } catch {
            music.failure = String(describing: error)
            return nil
        }
        music.succeeded = true
        if outcomes == nil {
            // Deleted in Music; placing the next song makes a new one.
            try store.forgetEntries(of: playlist.kind)
            try store.setMusicPlaylistID(nil, for: playlist.kind)
            playlist.musicID = nil
        }
        return outcomes
    }

    /// Starts every comment Radio writes, so it replaces only its own.
    static let commentMark = "📻"

    /// Such as "📻 2026-10-13 15:14 · Alt 102.1 ×3, 107.7 The End": the
    /// song's latest play in the Mac's time zone, which sorts the Comments
    /// column in time order, then the stations that played it, most recently
    /// first, each with how often it did when more than once.
    static func comment(for entry: PlaylistEntry) -> String? {
        guard let latest = entry.latestPlay else { return nil }
        let time = latest.formatted(Date.VerbatimFormatStyle(
            format: "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
            timeZone: .current, calendar: Calendar(identifier: .gregorian)
        ))
        return "\(commentMark) \(time) · " + entry.stations.map { $0.plays > 1 ? "\($0.name) ×\($0.plays)" : $0.name }
            .joined(separator: ", ")
    }

    /// Gives each song in the playlists a Music.app comment with its latest
    /// play and each station's plays, when its plays have changed it, since Music.app's
    /// playlists can't show Radio's details any other way. Returns how many
    /// songs Music.app was asked to comment.
    func syncComments(client: AppleMusicClient, music: inout MusicAppSession) async throws -> Int {
        guard musicApp != nil else { return 0 }
        var commented = 0
        var seen = Set<String>()
        for kind in Playlist.Kind.allCases {
            var playlist = try store.playlist(kind)
            entries: for entry in try store.playlistEntries(kind) where seen.insert(entry.catalogID).inserted {
                guard let song = entry.song, let text = Self.comment(for: entry), text != entry.comment else { continue }
                let action = MusicAppAction.comment(text, mark: Self.commentMark)
                guard let result = try await perform(action, catalogID: entry.catalogID, song: song, client: client,
                                                     playlist: &playlist, music: &music)
                else { break }
                switch result {
                case .commented:
                    try store.recordComment(text, catalogID: entry.catalogID)
                    commented += 1
                case .notInLibrary, .trackNotFound, .placed, .removed, .renamed:
                    continue
                case .playlistNotFound, .ambiguousPlaylist:
                    break entries
                }
            }
        }
        return commented
    }

    /// Asks Apple to add songs to the library, where Music.app can find
    /// them, unless that was asked within the sync delay. Adding a song
    /// that's already there changes nothing.
    private func requestLibraryAdds(_ tracks: [TrackToPlace], client: AppleMusicClient) async throws {
        var seen = Set<String>()
        let ids = tracks.filter { track in
            track.libraryRequestedAt.map { now().timeIntervalSince($0) >= Self.librarySyncDelay } ?? true
        }.map(\.catalogID).filter { seen.insert($0).inserted }
        guard !ids.isEmpty else { return }
        try await client.addToLibrary(songIDs: ids)
        try store.recordLibraryRequests(ids, at: now())
    }

    /// Leaves one entry per track in the playlist before the sync edits it.
    /// Music.app keeps two copies of a playlist's entries each time it
    /// deletes any, and on 2026-12-13 "Radio" held one song 16,384 times, so
    /// each copy took 912 KB and Music grew by about 2.8 GB a day. See
    /// docs/design.md.
    private func removeDuplicates(from playlist: Playlist, music: inout MusicAppSession) async -> Int {
        guard let musicApp, music.failure == nil, let id = playlist.musicID else { return 0 }
        do {
            let removed = try await musicApp.removeDuplicates(inPlaylist: id)
            music.succeeded = true
            return removed
        } catch {
            music.failure = String(describing: error)
            return 0
        }
    }

    /// Removes a song's entry through Music.app. Returns true once the entry
    /// is gone, and false when Music.app failed or the entry can't be
    /// removed. An entry Music.app can't find by the song's title and artist,
    /// as Radio stored them or as Apple now gives them, was removed by hand
    /// as far as Radio can tell, so Radio forgets it. See docs/design.md.
    private func removeEntry(catalogID: String, song: MusicAppSong, client: AppleMusicClient, playlist: inout Playlist,
                             music: inout MusicAppSession) async throws -> Bool {
        guard let result = try await perform(.remove, catalogID: catalogID, song: song, client: client,
                                             playlist: &playlist, music: &music)
        else { return false }
        switch result {
        case .removed, .placed, .trackNotFound, .playlistNotFound:
            try store.removePlaylistTrack(from: playlist.kind, catalogID: catalogID)
            return true
        case .notInLibrary, .commented, .renamed, .ambiguousPlaylist:
            return false
        }
    }

    /// Runs a song's action through Music.app. When Music.app can't find the
    /// song by the title and artist Radio stored, and Apple has renamed it
    /// since, as it renamed "Flower In A Hurricane [from GTAVI]" and its
    /// library track on 2026-11-02, Radio records Apple's new details and
    /// tries again with them.
    private func perform(_ action: MusicAppAction, catalogID: String, song: MusicAppSong, client: AppleMusicClient,
                         playlist: inout Playlist, music: inout MusicAppSession) async throws -> MusicAppResult? {
        let result = try await perform(action, song: song, playlist: &playlist, music: &music)
        switch result {
        case .notInLibrary, .trackNotFound:
            guard let renamed = try await appleRenamed(song, catalogID: catalogID, client: client, music: &music) else {
                return result
            }
            return try await perform(action, song: renamed, playlist: &playlist, music: &music)
        default:
            return result
        }
    }

    /// The song as Apple now gives it, when Music.app would find it by
    /// another title or artist than `song`'s. Asks Apple once a sync and
    /// records any change, so Music.app finds the song by Apple's details
    /// from then on.
    private func appleRenamed(_ song: MusicAppSong, catalogID: String, client: AppleMusicClient,
                              music: inout MusicAppSession) async throws -> MusicAppSong? {
        if !music.current.keys.contains(catalogID) {
            let catalog = try await client.songs(ids: [catalogID]).first { !$0.name.isEmpty && !$0.artistName.isEmpty }
            let current = catalog.map { MusicAppSong(name: $0.name, artist: $0.artistName, album: $0.albumName) }
            music.current[catalogID] = .some(current)
            if let catalog, let current, current != song {
                try store.setCatalogDetails(catalog)
                if current.key != song.key { music.renamed += 1 }
            }
        }
        guard let current = music.current[catalogID] ?? nil, current.key != song.key else { return nil }
        return current
    }

    /// Runs one Music.app action on a playlist, remembering the playlist's
    /// Music.app ID. Returns nil when Music.app failed, now or earlier in
    /// this sync, or when Radio's playlist turned out to be gone, which
    /// leaves the playlist for the next sync to fill in order.
    private func perform(_ action: MusicAppAction, song: MusicAppSong, playlist: inout Playlist,
                         music: inout MusicAppSession) async throws -> MusicAppResult? {
        guard let musicApp, music.failure == nil else { return nil }
        let limit = limit(of: playlist.kind).formatted()
        let description = switch playlist.kind {
        case .recent, .archive: "The \(limit) songs played most recently on the stations Radio follows, most recent last."
        case .newest: "The \(limit) newest releases played on the stations Radio follows, most recently played last. "
            + "Each newer release pushes out the oldest."
        case .unheard: "\(limit) songs played recently on the stations Radio follows, most recent last. "
            + "Each new song pushes out the one you've played and skipped most."
        }
        let target = MusicAppPlaylist(id: playlist.musicID, name: name(of: playlist.kind), description: description)
        let result: MusicAppResult
        do {
            result = try await musicApp.perform(action, playlist: target, song: song)
        } catch {
            music.failure = String(describing: error)
            return nil
        }
        switch result {
        case .placed(let id), .removed(let id), .commented(let id), .renamed(let id), .trackNotFound(let id),
             .notInLibrary(let id):
            music.succeeded = true
            guard playlist.musicID != id else { break }
            let replaced = playlist.musicID != nil
            // Music.app found another playlist by that name, or made one,
            // so the playlist Radio knew is gone, with its entries.
            if replaced { try store.forgetEntries(of: playlist.kind) }
            try store.setMusicPlaylistID(id, for: playlist.kind)
            playlist.musicID = id
            if replaced { return nil }
        case .playlistNotFound:
            // Deleted in Music; placing the next song makes a new one.
            music.succeeded = true
            try store.forgetEntries(of: playlist.kind)
            try store.setMusicPlaylistID(nil, for: playlist.kind)
            playlist.musicID = nil
        case .ambiguousPlaylist:
            music.failure = "Music has more than one playlist named \"\(target.name)\". "
                + "Rename the others so Radio can tell which one is its playlist."
        }
        return result
    }

    /// Shows a Music.app failure on the dashboard until Music.app works again.
    func finish(_ music: MusicAppSession) throws {
        if let failure = music.failure {
            try store.setMeta("music.last_error", failure)
        } else if music.succeeded {
            try store.setMeta("music.last_error", nil)
        }
    }
}
