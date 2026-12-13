import Foundation
import Synchronization

public enum MusicAppAction: Equatable, Sendable {
    /// Puts the song at the end of the playlist: removes any entries it has
    /// there, then adds its library track. Makes the playlist if it's missing.
    case place
    /// Removes the song's entries from the playlist, keeping it in the library.
    case remove
    /// Sets the comment of the song's track, the one in the playlist or else
    /// the one placing would add. Keeps a comment that doesn't start with
    /// `mark`, which someone else wrote.
    case comment(String, mark: String)
    /// Gives the playlist its name and description, without a song.
    case rename
}

/// A playlist as Music.app finds it: by persistent ID once Radio knows it,
/// otherwise by name.
public struct MusicAppPlaylist: Sendable {
    public var id: String?
    public var name: String
    /// Given to the playlist when Music.app makes it.
    public var description: String

    public init(id: String?, name: String, description: String) {
        self.id = id
        self.name = name
        self.description = description
    }
}

/// A song as Music.app finds it: by title and artist, since Music.app
/// scripting has no catalog IDs, preferring a library track from the album.
public struct MusicAppSong: Equatable, Sendable {
    public var name: String
    public var artist: String
    public var album: String

    public init(name: String, artist: String, album: String) {
        self.name = name
        self.artist = artist
        self.album = album
    }

    /// Music.app tells songs apart by title and artist, ignoring case, so
    /// songs with the same key share one entry in a playlist.
    static func key(name: String, artist: String) -> String {
        name.lowercased() + "\u{1F}" + artist.lowercased()
    }

    var key: String { Self.key(name: name, artist: artist) }
}

/// How often the user played and skipped a library track in Music, as its
/// Plays and Skips columns count them, and whether they favorited it or
/// marked it Suggest Less.
public struct TrackListens: Equatable, Sendable {
    public var name: String
    public var artist: String
    public var plays: Int
    public var skips: Int
    public var favorited: Bool
    /// Suggest Less, which Music.app's scripting calls disliked.
    public var disliked: Bool

    public init(name: String, artist: String, plays: Int, skips: Int, favorited: Bool = false, disliked: Bool = false) {
        self.name = name
        self.artist = artist
        self.plays = plays
        self.skips = skips
        self.favorited = favorited
        self.disliked = disliked
    }
}

/// What Music.app did. Playlist IDs are Music.app's persistent IDs.
public enum MusicAppResult: Equatable, Sendable {
    case placed(playlistID: String)
    /// Also returned when placing removed the entry but couldn't add it back.
    case removed(playlistID: String)
    /// The track has the comment, or keeps one someone else wrote.
    case commented(playlistID: String)
    /// The playlist has its name and description.
    case renamed(playlistID: String)
    /// The playlist has no entry with that title and artist.
    case trackNotFound(playlistID: String)
    /// The library has no track for the song, perhaps because a song added
    /// to the library through the web API hasn't reached this Mac yet.
    /// Nothing was changed.
    case notInLibrary(playlistID: String)
    case playlistNotFound
    case ambiguousPlaylist
}

/// What became of each song when Music.app updated a playlist at once.
public enum MusicAppOutcome: String, Equatable, Sendable {
    /// The song's entries were deleted.
    case dropped
    /// The song's library track was added at the end, after any entries it
    /// had were deleted.
    case placed
    /// The song's entries were deleted, but its library track couldn't be
    /// added back.
    case removed
    /// Music.app found no entry of a song to drop, or no library track for
    /// one to place, by its title and artist.
    case notFound = "not-found"
    /// Left as it was: a song to place, after a song wasn't found, or any
    /// song past the update's first reply with one.
    case skipped
}

/// What Music.app's player is doing, as its scripting names it.
public enum MusicPlayerState: String, Sendable {
    case stopped, playing, paused
    case fastForwarding = "fast forwarding"
    case rewinding
}

/// Music.app's player state, and whether Music is the frontmost app.
public struct MusicAppActivity: Equatable, Sendable {
    public var player: MusicPlayerState
    public var frontmost: Bool

    public init(player: MusicPlayerState, frontmost: Bool) {
        self.player = player
        self.frontmost = frontmost
    }
}

/// Edits playlists through Music.app, the only thing that changes them.
/// Music.app uploads its whole copy of a playlist it changed, which would
/// wipe out songs the web API added that hadn't reached this Mac yet. See
/// docs/design.md.
public protocol MusicApp: Sendable {
    func perform(_ action: MusicAppAction, playlist: MusicAppPlaylist, song: MusicAppSong) async throws -> MusicAppResult
    /// Every library track's plays, skips, and marks.
    func listens() async throws -> [TrackListens]
    /// Leaves one entry for each track the playlist with this persistent ID
    /// holds more than once, and returns how many entries it removed.
    func removeDuplicates(inPlaylist id: String) async throws -> Int
    /// Drops songs from the playlist with this persistent ID and places
    /// others at its end in order, as `remove` and `place` would, deleting
    /// all their entries in one delete before adding any track: Music.app
    /// keeps two copies of a playlist's entries each time it deletes any of
    /// them, however many, and none when it adds one. Placing stops at the
    /// first song Music.app can't find, leaving the rest, so the caller can
    /// handle that song first. Returns an outcome for each song, drops
    /// first, or nil when the playlist is missing. See docs/design.md.
    func update(playlist id: String, dropping drops: [MusicAppSong], placing places: [MusicAppSong]) async throws
        -> [MusicAppOutcome]?
    /// Whether Music.app has changed the library from an out-of-date copy
    /// of it since `date`. Music.app stops taking in the library's changes
    /// while an alert waits for it to be opened, so it can't find songs the
    /// web API adds. See docs/design.md.
    func fellBehind(since date: Date) async throws -> Bool
    /// Music.app's physical memory footprint in bytes, the figure in
    /// Activity Monitor's Memory column, or nil when Music isn't running.
    func footprint() throws -> UInt64?
    /// What Music.app is doing, or nil when it isn't running.
    func activity() async throws -> MusicAppActivity?
    /// Asks Music.app to quit, so it saves its library, waits for it to
    /// exit, and reopens it hidden in the background. Returns false, leaving
    /// Music running, when it doesn't exit in time; a prompt nobody can see
    /// may be holding it. Never sends Music a signal, since a hard kill
    /// risks the library file.
    func restart() async throws -> Bool
}

/// Runs AppleScript in Music.app through `osascript`. Values travel as
/// arguments, never as script source.
public struct ScriptedMusicApp: MusicApp {
    let timeout: TimeInterval
    let osascript: String
    let log: String
    let lsappinfo: String
    let open: String
    let quitWait: TimeInterval
    let musicProcess: @Sendable () -> pid_t?

    public static let musicExecutable = "/System/Applications/Music.app/Contents/MacOS/Music"

    /// Tests pass stand-ins for `osascript`, `log`, `lsappinfo`, `open`, and
    /// the lookup of Music.app's process.
    public init(timeout: TimeInterval = 120, osascript: String = "/usr/bin/osascript", log: String = "/usr/bin/log",
                lsappinfo: String = "/usr/bin/lsappinfo", open: String = "/usr/bin/open", quitWait: TimeInterval = 60,
                musicProcess: @escaping @Sendable () -> pid_t? = { processIDs(at: musicExecutable).first }) {
        self.timeout = timeout
        self.osascript = osascript
        self.log = log
        self.lsappinfo = lsappinfo
        self.open = open
        self.quitWait = quitWait
        self.musicProcess = musicProcess
    }

    public func perform(_ action: MusicAppAction, playlist: MusicAppPlaylist, song: MusicAppSong) async throws -> MusicAppResult {
        let (name, comment, mark) = switch action {
        case .place: ("place", "", "")
        case .remove: ("remove", "", "")
        case .comment(let text, let mark): ("comment", text, mark)
        case .rename: ("rename", "", "")
        }
        let output = try await runOSAScript(Self.script, arguments: [
            name, playlist.id ?? "", playlist.name, playlist.description, song.name, song.artist, song.album, comment, mark,
        ])
        let parts = output.split(separator: " ", maxSplits: 1).map(String.init)
        let id = parts.count > 1 ? parts[1] : ""
        switch parts.first {
        case "placed": return .placed(playlistID: id)
        case "removed": return .removed(playlistID: id)
        case "commented": return .commented(playlistID: id)
        case "renamed": return .renamed(playlistID: id)
        case "no-track": return .trackNotFound(playlistID: id)
        case "not-in-library": return .notInLibrary(playlistID: id)
        case "no-playlist": return .playlistNotFound
        case "ambiguous-playlist": return .ambiguousPlaylist
        default: throw RadioError("Unexpected reply from Music: \(output)")
        }
    }

    public func listens() async throws -> [TrackListens] {
        Self.listens(fromOutput: try await runOSAScript(Self.listensScript, arguments: []))
    }

    /// Reads the playlist's track IDs, which changes nothing, and asks
    /// Music.app to change the playlist only when a track repeats.
    public func removeDuplicates(inPlaylist id: String) async throws -> Int {
        let tracks = try await runOSAScript(Self.trackIDsScript, arguments: [id])
        guard let repeated = Self.repeatedTracks(fromOutput: tracks) else {
            throw RadioError("Unexpected reply from Music: \(tracks.prefix(200))")
        }
        guard !repeated.isEmpty else { return 0 }
        let arguments = [id] + repeated.prefix(Self.repeatedTracksPerCall).map(String.init)
        let output = try await runOSAScript(Self.removeDuplicatesScript, arguments: arguments)
        if output == "no-playlist" { return 0 }
        guard output.hasPrefix("removed "), let removed = Int(output.dropFirst("removed ".count)) else {
            throw RadioError("Unexpected reply from Music: \(output)")
        }
        return removed
    }

    /// At most this many tracks lose their extra entries in one call, so
    /// one stays well within the timeout; a sync finishes the rest.
    static let repeatedTracksPerCall = 100

    public func update(playlist id: String, dropping drops: [MusicAppSong], placing places: [MusicAppSong]) async throws
        -> [MusicAppOutcome]? {
        let songs = drops.map { (drop: true, song: $0) } + places.map { (drop: false, song: $0) }
        var outcomes: [MusicAppOutcome] = []
        for start in stride(from: 0, to: songs.count, by: Self.songsPerUpdate) {
            let batch = songs[start..<min(start + Self.songsPerUpdate, songs.count)]
            let output = try await runOSAScript(
                Self.updateScript(count: batch.count),
                arguments: [id, String(batch.count { $0.drop })] + batch.flatMap { [$0.song.name, $0.song.artist, $0.song.album] }
            )
            if output == "no-playlist" { return nil }
            let replies = output.split(separator: " ").map { MusicAppOutcome(rawValue: String($0)) }
            guard replies.count == batch.count, replies.allSatisfy({ $0 != nil }) else {
                throw RadioError("Unexpected reply from Music: \(output.prefix(200))")
            }
            outcomes += replies.map { $0! }
            if replies.contains(.notFound) {
                return outcomes + Array(repeating: .skipped, count: songs.count - outcomes.count)
            }
        }
        return outcomes
    }

    /// One update names at most this many songs, so its delete names at most
    /// this many tracks. Deleting 200 entries of a 4,170-entry playlist
    /// took 0.36 seconds on 2026-12-13.
    static let songsPerUpdate = 100

    /// The database IDs the track IDs script lists more than once, in the
    /// order they first appear: empty when none repeats or the playlist is
    /// missing, and nil for any other reply.
    public static func repeatedTracks(fromOutput output: String) -> [Int]? {
        if output == "no-playlist" { return [] }
        guard output.hasPrefix("tracks") else { return nil }
        let ids = output.dropFirst("tracks".count).split(separator: " ").compactMap { Int($0) }
        var counts: [Int: Int] = [:]
        for id in ids { counts[id, default: 0] += 1 }
        var seen = Set<Int>()
        return ids.filter { counts[$0]! > 1 && seen.insert($0).inserted }
    }

    /// Looks in the unified log for the library agent's note that Music.app
    /// changed the library from an older revision than the library's, and
    /// for Music.app taking in the library's changes. The agent logged the
    /// note with every edit Radio made while an alert held Music.app back,
    /// from 11:28 PM on 2026-10-24 to 9:13 AM the next day. A healthy
    /// Music.app also sends one now and then, when a change reaches the
    /// library just before its own, and takes in that change within seconds.
    public func fellBehind(since date: Date) async throws -> Bool {
        let output = try await run(log, [
            "show", "--start", Self.logTime(date), "--style", "compact",
            "--predicate", "(process == \"AMPLibraryAgent\" AND eventMessage CONTAINS \"\(Self.behindNote)\")"
                + " OR (process == \"Music\" AND eventMessage CONTAINS \"\(Self.appliedNote)\")",
        ], name: "log") { RadioError("Couldn't read Music's log: \($0)") }
        return Self.fellBehind(fromOutput: output)
    }

    static let behindNote = "sent change using non-current revision"
    static let appliedNote = "changes from library"

    /// Whether Music.app still hasn't taken in the library's revision as of
    /// its latest out-of-date change. The agent's note gives the library's
    /// revision, as in `client:11091 library:11092`. Music.app logs "Starting
    /// applying 2 changes from library at revision: 11093." and then "Applied
    /// 2 changes from library" once it has caught up to that revision. A
    /// note without a revision counts as behind.
    public static func fellBehind(fromOutput output: String) -> Bool {
        var needed = 0
        var applying = 0
        var applied = 0
        for line in output.split(separator: "\n") {
            if line.contains(behindNote) {
                guard let revision = line.firstMatch(of: /library:(\d+)/).flatMap({ Int($0.1) }) else { return true }
                needed = max(needed, revision)
            } else if let match = line.firstMatch(of: /Starting applying \d+ changes from library at revision: (\d+)/) {
                applying = Int(match.1) ?? 0
            } else if line.contains(/Applied \d+ changes from library/) {
                applied = max(applied, applying)
            }
        }
        return needed > applied
    }

    /// A time as `log show` reads it, in UTC, which no change of clocks
    /// makes ambiguous.
    static func logTime(_ date: Date) -> String {
        date.formatted(Date.VerbatimFormatStyle(
            format: "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits)",
            timeZone: .gmt, calendar: Calendar(identifier: .gregorian)
        )) + "+0000"
    }

    public func footprint() throws -> UInt64? {
        guard let pid = musicProcess() else { return nil }
        var info = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        guard status == 0 else {
            if errno == ESRCH { return nil }
            throw RadioError("Couldn't read Music's memory: \(String(cString: strerror(errno)))")
        }
        return info.ri_phys_footprint
    }

    public func activity() async throws -> MusicAppActivity? {
        let output = try await runOSAScript(Self.activityScript, arguments: [], failing: "Music couldn't report its state")
        if output == "not-running" { return nil }
        let parts = output.split(separator: " ", maxSplits: 1).map(String.init)
        guard parts.count == 2, let player = MusicPlayerState(rawValue: parts[1]), ["true", "false"].contains(parts[0]) else {
            throw RadioError("Unexpected reply from Music: \(output)")
        }
        return MusicAppActivity(player: player, frontmost: parts[0] == "true")
    }

    public func restart() async throws -> Bool {
        let quitting = musicProcess()
        if let pid = quitting, let path = Self.path(of: pid) {
            _ = try await runOSAScript(Self.quitScript, arguments: [], failing: "Music couldn't quit")
            let deadline = Date().addingTimeInterval(quitWait)
            while Self.path(of: pid) == path {
                guard Date() < deadline else { return false }
                try await Task.sleep(for: .milliseconds(250))
            }
            // LaunchServices lets go of a quitting app a moment after its
            // process exits. Until then, `open` sends the old process a
            // reopen event, which failed with -600 on 2026-12-06.
            while await launchServicesListsMusic(), Date() < deadline {
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        var attempts = 0
        while true {
            do {
                _ = try await run(open, ["-g", "-j", "-a", "Music"], name: "open") { RadioError("Couldn't reopen Music: \($0)") }
                return true
            } catch {
                // Something outside Radio, such as the user, may have opened
                // Music meanwhile. Radio's own scripting waits for the sync
                // lock this restart holds.
                if let running = musicProcess(), running != quitting { return true }
                attempts += 1
                guard attempts < Self.reopenAttempts, String(describing: error).contains("error -600") else { throw error }
                try await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    /// `open` tries this many times while LaunchServices answers -600.
    static let reopenAttempts = 5

    /// Whether LaunchServices still lists a running Music. A failure to ask
    /// counts as no, leaving `open` to retry.
    private func launchServicesListsMusic() async -> Bool {
        let listing = try? await run(lsappinfo, ["find", "bundleid=com.apple.Music"], name: "lsappinfo") {
            RadioError("Couldn't ask LaunchServices about Music: \($0)")
        }
        return listing?.isEmpty == false
    }

    /// The processes running the executable at `path`.
    public static func processIDs(at path: String) -> [pid_t] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        // Room for processes started since the count.
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let found = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        return pids.prefix(Int(max(found, 0))).filter { $0 > 0 && Self.path(of: $0) == path }
    }

    /// The executable a process runs, or nil once it has exited.
    static func path(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// Reads the listens script's output: tracks separated by character 30
    /// and fields by character 31, which no title or artist contains.
    public static func listens(fromOutput output: String) -> [TrackListens] {
        output.split(separator: "\u{1E}").compactMap { record in
            let fields = record.split(separator: "\u{1F}", omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 6, let plays = Int(fields[2]), let skips = Int(fields[3]) else { return nil }
            return TrackListens(name: fields[0], artist: fields[1], plays: plays, skips: skips,
                                favorited: fields[4] == "true", disliked: fields[5] == "true")
        }
    }

    private func runOSAScript(_ script: String, arguments: [String],
                              failing problem: String = "Music couldn't update the playlist") async throws -> String {
        try await run(osascript, ["-e", script] + arguments, name: "Music") { Self.error(from: $0, problem: problem) }
    }

    /// Runs a command and returns its output, or throws `failure` of its
    /// trimmed errors when it fails.
    private func run(_ executable: String, _ arguments: [String], name: String,
                     failure: @escaping @Sendable (String) -> RadioError) async throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        let timeout = self.timeout
        // Both pipes are read as the command writes them. When osascript's
        // were read only after it exited, a reply longer than a pipe holds,
        // such as every track's plays and skips, stalled it until the timeout.
        let replies = Mutex((output: Data(), errors: Data()))
        let reading = DispatchGroup()
        return try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { process in
                reading.wait()
                let (stdout, stderr) = replies.withLock {
                    (String(decoding: $0.output, as: UTF8.self), String(decoding: $0.errors, as: UTF8.self))
                }
                if process.terminationReason == .uncaughtSignal {
                    continuation.resume(throwing: RadioError("\(name) didn't respond within \(Int(timeout)) seconds"))
                } else if process.terminationStatus != 0 {
                    continuation.resume(throwing: failure(stderr.trimmingCharacters(in: .whitespacesAndNewlines)))
                } else {
                    continuation.resume(returning: stdout.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
            reading.enter()
            reading.enter()
            do {
                try process.run()
            } catch {
                continuation.resume(throwing: error)
                return
            }
            DispatchQueue.global().async {
                let data = output.fileHandleForReading.readDataToEndOfFile()
                try? output.fileHandleForReading.close()
                replies.withLock { $0.output = data }
                reading.leave()
            }
            DispatchQueue.global().async {
                let data = errors.fileHandleForReading.readDataToEndOfFile()
                try? errors.fileHandleForReading.close()
                replies.withLock { $0.errors = data }
                reading.leave()
            }
            // Held weakly, so a command that exits sooner doesn't keep its
            // process and pipes open until the timeout.
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak process] in
                if let process, process.isRunning { process.terminate() }
            }
        }
    }

    private static func error(from stderr: String, problem: String) -> RadioError {
        if stderr.contains("-1743") {
            return RadioError("Radio isn't allowed to control Music. Allow it in System Settings > Privacy & Security > Automation.")
        }
        return RadioError("\(problem): \(stderr)")
    }

    /// Asks only while Music runs, since telling it anything would open it.
    /// Names each player state itself, so the reply doesn't depend on how
    /// AppleScript turns Music's constants into text.
    static let activityScript = """
        on run
            if application "Music" is not running then return "not-running"
            tell application "Music"
                set playerState to player state
                if playerState is playing then
                    set stateName to "playing"
                else if playerState is paused then
                    set stateName to "paused"
                else if playerState is stopped then
                    set stateName to "stopped"
                else if playerState is fast forwarding then
                    set stateName to "fast forwarding"
                else if playerState is rewinding then
                    set stateName to "rewinding"
                else
                    set stateName to "unknown"
                end if
                return (frontmost as text) & " " & stateName
            end tell
        end run
        """

    /// Asks Music to quit without waiting for its reply, which an unseen
    /// prompt could hold back; the caller watches for its process to exit.
    static let quitScript = """
        on run
            if application "Music" is running then
                ignoring application responses
                    tell application "Music" to quit
                end ignoring
            end if
        end run
        """

    /// Finds the playlist by persistent ID, then by name, and makes it when
    /// placing a song and there's none. Renaming sets the name of the
    /// playlist found and changes no entries. Entries and library tracks are
    /// found by title and artist. Placing deletes every entry for the song's
    /// library track (by its database ID) and adds the track back, which
    /// appends it; script positions follow the playlist's view sort, so they
    /// can't be used. A comment belongs to the library track, so it shows in
    /// every playlist, and changing it doesn't edit the playlist.
    static let script = """
        on run argv
            set {action, playlistID, playlistName, playlistDescription, songName, songArtist, songAlbum, songComment, commentMark} to argv
            tell application "Music"
                set found to {}
                if playlistID is not "" then set found to (every user playlist whose persistent ID is playlistID)
                if (count of found) is 0 then set found to (every user playlist whose name is playlistName and smart is false)
                if (count of found) > 1 then return "ambiguous-playlist"
                if (count of found) is 1 then
                    set target to item 1 of found
                else if action is not "place" then
                    return "no-playlist"
                else
                    set target to make new user playlist with properties {name:playlistName}
                    try
                        set description of target to playlistDescription
                    end try
                end if
                set targetID to persistent ID of target
                if action is "rename" then
                    set name of target to playlistName
                    try
                        set description of target to playlistDescription
                    end try
                    return "renamed " & targetID
                end if
                set entries to (every track of target whose name is songName and artist is songArtist)
                if action is "remove" then
                    if (count of entries) is 0 then return "no-track " & targetID
                    set songID to database ID of item 1 of entries
                    delete (every track of target whose database ID is songID)
                    return "removed " & targetID
                end if
                if (count of entries) > 0 then
                    set entryID to database ID of item 1 of entries
                    set libraryTracks to (every track of library playlist 1 whose database ID is entryID)
                else
                    set libraryTracks to (every track of library playlist 1 whose name is songName and artist is songArtist and album is songAlbum)
                    if (count of libraryTracks) is 0 then
                        set libraryTracks to (every track of library playlist 1 whose name is songName and artist is songArtist)
                    end if
                end if
                if (count of libraryTracks) is 0 then return "not-in-library " & targetID
                set libraryTrack to item 1 of libraryTracks
                if action is "comment" then
                    set existingComment to comment of libraryTrack
                    if existingComment is "" or existingComment starts with commentMark then
                        set comment of libraryTrack to songComment
                    end if
                    return "commented " & targetID
                end if
                set songID to database ID of libraryTrack
                delete (every track of target whose database ID is songID)
                try
                    duplicate libraryTrack to target
                on error
                    return "removed " & targetID
                end try
                return "placed " & targetID
            end tell
        end run
        """

    /// Lists the database ID of each of the playlist's entries, about a
    /// third of a second for 16,515 on 2026-12-13.
    static let trackIDsScript = """
        on run argv
            set playlistID to item 1 of argv
            tell application "Music"
                set found to (every user playlist whose persistent ID is playlistID)
                if (count of found) is not 1 then return "no-playlist"
                set trackIDs to database ID of every track of (item 1 of found)
            end tell
            set AppleScript's text item delimiters to " "
            return "tracks " & (trackIDs as text)
        end run
        """

    /// For each track ID after the playlist's, deletes every entry of a
    /// track the playlist holds more than once and adds its library track
    /// back, which appends it, as placing does; script positions follow the
    /// playlist's view sort, so the extra entries can't be picked out.
    /// Music's scripting has a `copies` term, so the count has another name.
    static let removeDuplicatesScript = """
        on run argv
            set playlistID to item 1 of argv
            set trackIDs to {}
            repeat with i from 2 to count of argv
                set end of trackIDs to (item i of argv) as integer
            end repeat
            tell application "Music"
                set found to (every user playlist whose persistent ID is playlistID)
                if (count of found) is not 1 then return "no-playlist"
                set target to item 1 of found
                set removedCount to 0
                repeat with trackID in trackIDs
                    set trackID to contents of trackID
                    set entryCount to count of (every track of target whose database ID is trackID)
                    if entryCount > 1 then
                        set libraryTracks to (every track of library playlist 1 whose database ID is trackID)
                        delete (every track of target whose database ID is trackID)
                        set removedCount to removedCount + entryCount
                        if (count of libraryTracks) > 0 then
                            try
                                duplicate (item 1 of libraryTracks) to target
                                set removedCount to removedCount - 1
                            end try
                        end if
                    end if
                end repeat
                return "removed " & removedCount
            end tell
        end run
        """

    /// Finds the songs to drop and place, after the playlist's ID and the
    /// number of drops, as `script` does for one, then deletes every entry
    /// of their tracks in one delete and adds the tracks to place in order,
    /// once each, at the last place a track is asked for. Placing stops at
    /// the first song it can't find, to drop or to place. Music.app's
    /// scripting can't delete a list of entries or match a list of IDs, so
    /// the delete names each of `count` tracks, padded with 0, which no track
    /// has; only the count is in the source.
    static func updateScript(count: Int) -> String {
        let condition = (1...max(count, 1)).map { "database ID is (item \($0) of doomed)" }.joined(separator: " or ")
        return """
            on run argv
                set playlistID to item 1 of argv
                set dropCount to (item 2 of argv) as integer
                set songCount to ((count of argv) - 2) div 3
                tell application "Music"
                    set found to (every user playlist whose persistent ID is playlistID)
                    if (count of found) is not 1 then return "no-playlist"
                    set target to item 1 of found
                    set outcomes to {}
                    set doomed to {}
                    set additions to {}
                    set additionIDs to {}
                    set additionIndexes to {}
                    set halted to false
                    repeat with i from 1 to songCount
                        set songName to item (3 * i) of argv
                        set songArtist to item (3 * i + 1) of argv
                        set songAlbum to item (3 * i + 2) of argv
                        if halted and i > dropCount then
                            set end of outcomes to "skipped"
                        else
                            set entries to (every track of target whose name is songName and artist is songArtist)
                            if i ≤ dropCount then
                                if (count of entries) is 0 then
                                    set end of outcomes to "not-found"
                                    set halted to true
                                else
                                    set end of doomed to database ID of item 1 of entries
                                    set end of outcomes to "dropped"
                                end if
                            else
                                if (count of entries) > 0 then
                                    set entryID to database ID of item 1 of entries
                                    set libraryTracks to (every track of library playlist 1 whose database ID is entryID)
                                else
                                    set libraryTracks to (every track of library playlist 1 whose name is songName and artist is songArtist and album is songAlbum)
                                    if (count of libraryTracks) is 0 then
                                        set libraryTracks to (every track of library playlist 1 whose name is songName and artist is songArtist)
                                    end if
                                end if
                                if (count of libraryTracks) is 0 then
                                    set end of outcomes to "not-found"
                                    set halted to true
                                else
                                    set libraryTrack to item 1 of libraryTracks
                                    set songID to database ID of libraryTrack
                                    if (count of entries) > 0 then set end of doomed to songID
                                    set end of additions to libraryTrack
                                    set end of additionIDs to songID
                                    set end of additionIndexes to i
                                    set end of outcomes to "placed"
                                end if
                            end if
                        end if
                    end repeat
                    if (count of doomed) > 0 then
                        repeat while (count of doomed) < songCount
                            set end of doomed to 0
                        end repeat
                        delete (every track of target whose \(condition))
                    end if
                    repeat with k from 1 to count of additions
                        set placedLater to false
                        if k < (count of additionIDs) then
                            set placedLater to (items (k + 1) thru -1 of additionIDs) contains (item k of additionIDs)
                        end if
                        if not placedLater then
                            try
                                duplicate (item k of additions) to target
                            on error
                                set item (item k of additionIndexes) of outcomes to "removed"
                            end try
                        end if
                    end repeat
                end tell
                set AppleScript's text item delimiters to " "
                return outcomes as text
            end run
            """
    }

    /// Asks for each property of every library track at once, about a
    /// second for 4,278 tracks on 2026-10-20, then joins them track by
    /// track.
    static let listensScript = """
        on run
            tell application "Music"
                set trackNames to name of every track of library playlist 1
                set trackArtists to artist of every track of library playlist 1
                set trackPlays to played count of every track of library playlist 1
                set trackSkips to skipped count of every track of library playlist 1
                set trackFavorites to favorited of every track of library playlist 1
                set trackDislikes to disliked of every track of library playlist 1
            end tell
            set trackCount to count of trackNames
            if (count of trackArtists) is not trackCount or (count of trackPlays) is not trackCount ¬
                or (count of trackSkips) is not trackCount or (count of trackFavorites) is not trackCount ¬
                or (count of trackDislikes) is not trackCount then error "The library changed while Radio read it."
            set fieldMark to character id 31
            set trackLines to {}
            repeat with i from 1 to trackCount
                set end of trackLines to (item i of trackNames) & fieldMark & (item i of trackArtists) & fieldMark ¬
                    & ((item i of trackPlays) as text) & fieldMark & ((item i of trackSkips) as text) & fieldMark ¬
                    & ((item i of trackFavorites) as text) & fieldMark & ((item i of trackDislikes) as text)
            end repeat
            set AppleScript's text item delimiters to character id 30
            return trackLines as text
        end run
        """
}
