import Foundation
import RadioCore
import Testing

/// Music.app's memory kept growing until the user reopened it by hand,
/// reported on 2026-12-04, so each run logs Music's footprint and player
/// state and restarts Music when it's over 4 GB while nothing plays.
@Suite struct MusicMemoryTests {
    static let gigabyte: UInt64 = 1 << 30

    func signedInHarness() async throws -> Harness {
        let harness = try Harness()
        try await harness.signIn()
        return harness
    }

    func setMusic(_ harness: Harness, gigabytes: Double, _ player: MusicPlayerState, frontmost: Bool = false) {
        harness.musicApp.update {
            $0.footprint = UInt64(gigabytes * Double(Self.gigabyte))
            $0.activity = MusicAppActivity(player: player, frontmost: frontmost)
        }
    }

    @Test func eachRunLogsMusicsFootprintAndPlayerState() async throws {
        let harness = try await signedInHarness()
        setMusic(harness, gigabytes: 1.2, .paused)
        #expect(try await harness.radio.run().music?.logLines == ["Music: 1.2 GB, paused"])

        harness.musicApp.update {
            $0.footprint = 387 << 20
            $0.activity = MusicAppActivity(player: .fastForwarding, frontmost: true)
        }
        #expect(try await harness.radio.run().music?.logLines == ["Music: 387 MB, fast forwarding, frontmost"])

        harness.musicApp.update { $0.footprint = nil }
        #expect(try await harness.radio.run().music?.logLines == ["Music: not running"])
        #expect(harness.musicApp.restarts.isEmpty)
    }

    /// The restart comes before the run's first edit, so the last run's
    /// edits have had 15 minutes to upload.
    @Test func musicOver4GBAndStoppedIsRestartedBeforeTheRunsEdits() async throws {
        let harness = try await harnessWithSongs(["A", "B", "C"])
        setMusic(harness, gigabytes: 4.3, .stopped)
        let callsBefore = harness.musicApp.calls
        harness.clock.advance(hours: 1)
        harness.play("Band", "A")

        let music = try await harness.radio.run().music

        #expect(music?.logLines == ["Music: 4.3 GB, stopped", "Restarted Music at 4.3 GB"])
        #expect(harness.musicApp.restarts == [callsBefore])
        #expect(harness.musicApp.calls > callsBefore)
        #expect(harness.music.playlists()["Radio"] == ["B", "C", "A"])

        harness.clock.advance(hours: 0.25)
        #expect(try await harness.radio.run().music?.logLines == ["Music: 300 MB, stopped"])
        #expect(harness.musicApp.restarts.count == 1)
    }

    @Test func musicIsntRestartedAtOrUnder4GB() async throws {
        let harness = try await signedInHarness()
        harness.musicApp.update { $0.footprint = 4 << 30 }
        _ = try await harness.radio.run()
        #expect(harness.musicApp.restarts.isEmpty)
    }

    @Test func musicIsNeverRestartedWhilePlayingOrFrontmost() async throws {
        let harness = try await signedInHarness()
        for player in [MusicPlayerState.playing, .fastForwarding, .rewinding] {
            setMusic(harness, gigabytes: 6, player)
            for _ in 0..<4 {
                _ = try await harness.radio.run()
                harness.clock.advance(hours: 0.25)
            }
        }
        setMusic(harness, gigabytes: 6, .stopped, frontmost: true)
        _ = try await harness.radio.run()
        setMusic(harness, gigabytes: 6, .paused, frontmost: true)
        for _ in 0..<4 {
            harness.clock.advance(hours: 0.25)
            _ = try await harness.radio.run()
        }
        #expect(harness.musicApp.restarts.isEmpty)

        setMusic(harness, gigabytes: 6, .paused)
        _ = try await harness.radio.run()
        #expect(harness.musicApp.restarts.count == 1)
    }

    /// Paused counts as idle once three runs in a row, 30 minutes, have
    /// found it paused; any other state starts the count over.
    @Test func pausedMusicIsRestartedOnceItsBeenPausedFor30Minutes() async throws {
        let harness = try await signedInHarness()
        setMusic(harness, gigabytes: 5, .paused)
        _ = try await harness.radio.run()
        harness.clock.advance(hours: 0.25)
        _ = try await harness.radio.run()
        setMusic(harness, gigabytes: 5, .playing)
        harness.clock.advance(hours: 0.25)
        _ = try await harness.radio.run()
        setMusic(harness, gigabytes: 5, .paused)
        harness.clock.advance(hours: 0.25)
        _ = try await harness.radio.run()
        harness.clock.advance(hours: 0.25)
        _ = try await harness.radio.run()
        #expect(harness.musicApp.restarts.isEmpty)

        // launchd can start a run a little early.
        harness.clock.advance(hours: 0.25 - 10.0 / 3600)
        let music = try await harness.radio.run().music
        #expect(music?.restart == .restarted)
        #expect(harness.musicApp.restarts.count == 1)
    }

    @Test func aQuitThatDoesntFinishLeavesMusicRunningAndIsntTriedAgainForADay() async throws {
        let harness = try await signedInHarness()
        setMusic(harness, gigabytes: 5, .stopped)
        harness.musicApp.update { $0.quits = false }
        let retryAfter = harness.clock.now.addingTimeInterval(24 * 60 * 60)

        let first = try await harness.radio.run().music
        #expect(first?.restart == .didNotQuit(retryAfter: retryAfter))
        #expect(first?.logLines == [
            "Music: 5.0 GB, stopped",
            "Music didn't quit when asked, so it's still running at 5.0 GB; a prompt nobody can see may be holding it. "
                + "Radio won't try again until \(displayTime(retryAfter)).",
        ])

        harness.musicApp.update { $0.quits = true }
        harness.clock.advance(hours: 0.25)
        let held = try await harness.radio.run().music
        #expect(held?.logLines == [
            "Music: 5.0 GB, stopped",
            "Music is idle at 5.0 GB, but Radio won't restart it until \(displayTime(retryAfter)), since its last restart failed.",
        ])
        harness.clock.advance(hours: 23.5)
        _ = try await harness.radio.run()
        #expect(harness.musicApp.restarts.count == 1)

        harness.clock.advance(hours: 0.25)
        #expect(try await harness.radio.run().music?.restart == .restarted)
        #expect(harness.musicApp.restarts.count == 2)
    }

    @Test func aRestartThatFailsIsntTriedAgainForADay() async throws {
        let harness = try await signedInHarness()
        setMusic(harness, gigabytes: 5, .stopped)
        harness.musicApp.update { $0.quits = nil }
        let retryAfter = harness.clock.now.addingTimeInterval(24 * 60 * 60)

        let music = try await harness.radio.run().music
        #expect(music?.restart == .failed("Music couldn't quit", retryAfter: retryAfter))
        #expect(music?.logLines.last == "Couldn't restart Music at 5.0 GB: Music couldn't quit. "
            + "Radio won't try again until \(displayTime(retryAfter)).")
        harness.clock.advance(hours: 0.25)
        #expect(try await harness.radio.run().music?.restart == .heldUntil(retryAfter))
        #expect(harness.musicApp.restarts.count == 1)
    }

    /// The first live restart's error ended in a period, and its log line
    /// read "error -600.. Radio won't try again" on 2026-12-06.
    @Test func aRestartErrorThatEndsASentenceIsLoggedWithOnePeriod() async throws {
        let harness = try await signedInHarness()
        setMusic(harness, gigabytes: 7.1, .stopped)
        harness.musicApp.update {
            $0.quits = nil
            $0.restartError = "Couldn't reopen Music: open failed with error -600."
        }
        let retryAfter = harness.clock.now.addingTimeInterval(24 * 60 * 60)

        let music = try await harness.radio.run().music

        #expect(music?.logLines.last == "Couldn't restart Music at 7.1 GB: Couldn't reopen Music: open failed with error -600. "
            + "Radio won't try again until \(displayTime(retryAfter)).")
    }

    @Test func musicIsLeftAloneWhenItsStateCantBeRead() async throws {
        let harness = try await signedInHarness()
        setMusic(harness, gigabytes: 5, .stopped)
        harness.musicApp.update { $0.activityError = "Music didn't respond within 120 seconds" }

        let music = try await harness.radio.run().music

        #expect(music?.logLines == ["Music: 5.0 GB; couldn't read its state: Music didn't respond within 120 seconds"])
        #expect(harness.musicApp.restarts.isEmpty)
    }

    /// A run from a development checkout's scratch home has no sign-in, and
    /// must not touch the live Music.app.
    @Test func aRadioThatIsntSignedInLeavesMusicAlone() async throws {
        let harness = try Harness()
        setMusic(harness, gigabytes: 5, .stopped)
        #expect(try await harness.radio.run().music == nil)
        #expect(harness.musicApp.restarts.isEmpty)
    }

    /// Music mustn't quit under a manual `radio sync`'s edits, so a run
    /// that finds the sync lock held leaves Music for the next run.
    @Test func musicIsntRestartedWhileAnotherSyncHoldsTheLock() async throws {
        let harness = try await signedInHarness()
        setMusic(harness, gigabytes: 5, .stopped)
        let lock = open(harness.home.directory.appendingPathComponent("sync.lock").path, O_CREAT | O_RDWR, 0o600)
        try #require(lock >= 0)
        try #require(flock(lock, LOCK_EX | LOCK_NB) == 0)

        _ = try await harness.radio.run()
        #expect(harness.musicApp.restarts.isEmpty)

        close(lock)
        harness.clock.advance(hours: 0.25)
        #expect(try await harness.radio.run().music?.restart == .restarted)
    }

    // MARK: Duplicate entries

    /// Something outside Radio copied every entry of "Radio" again and
    /// again until, on 2026-12-13, Music.app held one song there 16,384
    /// times. Music.app keeps two copies of a playlist's entries each time
    /// it deletes any, so each of Radio's deletes there held on to another
    /// 1.8 MB.
    @Test func aPlaylistWhoseEntriesWereCopiedKeepsOneEntryPerSong() async throws {
        let harness = try await harnessWithSongs(["A", "B", "C"])
        harness.music.doublePlaylist("Radio")
        harness.music.doublePlaylist("Radio")
        harness.clock.advance(hours: 0.25)

        let sync = try await harness.radio.run().sync

        #expect(harness.music.playlists()["Radio"] == ["A", "B", "C"])
        #expect(sync.playlists["Radio"]?.duplicatesRemoved == 9)
        #expect(sync.playlists["Radio Archive"]?.duplicatesRemoved == 0)
    }

    /// Of the songs held 16,384 and 32 times on 2026-12-13, Radio held
    /// neither, since it couldn't find one after Apple renamed its track.
    /// Radio leaves one entry, as it would a song added by hand.
    @Test func aSongRadioDoesntHoldKeepsOneEntry() async throws {
        let harness = try await harnessWithSongs(["A", "B"])
        harness.music.addToCatalog("Other", "X")
        harness.music.addByHand("X", to: "Radio")
        harness.music.addByHand("X", to: "Radio")
        harness.clock.advance(hours: 0.25)

        let sync = try await harness.radio.run().sync

        #expect(harness.music.playlists()["Radio"] == ["A", "B", "X"])
        #expect(sync.playlists["Radio"]?.duplicatesRemoved == 1)
    }

    // MARK: Deletes

    /// Music.app keeps two copies of a playlist's entries each time it
    /// deletes any of them, however many, and none when it adds one, as a
    /// scratch playlist showed on 2026-12-13 (jubishop/radio#14). Each
    /// replayed song in "Radio Archive" cost two, 112 KB each at 1,758
    /// songs, so a sync deletes a playlist's moved and dropped entries at
    /// once, after placing its songs in play order.
    @Test func aSyncDeletesAPlaylistsMovedAndDroppedEntriesAtOnce() async throws {
        let harness = try await harnessWithSongs(["A", "B", "C", "D", "E"], playlistLimit: 3, archiveLimit: 5)
        harness.music.addToCatalog("Band", "F")
        harness.music.addToCatalog("Band", "G")
        harness.clock.advance(hours: 1)
        harness.play("Band", "B", minutesAgo: 4)
        harness.play("Band", "F", minutesAgo: 3)
        harness.play("Band", "A", minutesAgo: 2)
        harness.play("Band", "G", minutesAgo: 1)
        let before = harness.music.deletes

        let sync = try await harness.radio.run().sync

        #expect(harness.music.playlists()["Radio Archive"] == ["E", "B", "F", "A", "G"])
        #expect(harness.music.playlists()["Radio"] == ["F", "A", "G"])
        let archive = sync.playlists["Radio Archive"]
        #expect([archive?.added, archive?.moved, archive?.dropped] == [2, 2, 2])
        #expect(sync.playlists["Radio"]?.dropped == 3)
        let deletes = harness.music.deletes
        #expect(deletes["Radio Archive", default: 0] - before["Radio Archive", default: 0] == 1)
        #expect(deletes["Radio", default: 0] - before["Radio", default: 0] == 1)
        let status = try await harness.radio.status()
        #expect((status.playlistCount, status.archiveCount) == (3, 5))
    }

    /// A replay that more recent plays leave out of a playlist is dropped,
    /// not placed again.
    @Test func aReplayPastThePlaylistsLimitIsDroppedNotPlaced() async throws {
        let harness = try await harnessWithSongs(["A", "B"], playlistLimit: 2)
        harness.music.addToCatalog("Band", "C")
        harness.music.addToCatalog("Band", "D")
        harness.clock.advance(hours: 1)
        harness.play("Band", "A", minutesAgo: 3)
        harness.play("Band", "C", minutesAgo: 2)
        harness.play("Band", "D", minutesAgo: 1)

        let sync = try await harness.radio.run().sync

        #expect(harness.music.playlists()["Radio"] == ["C", "D"])
        #expect(harness.music.playlists()["Radio Archive"] == ["B", "A", "C", "D"])
        let radio = sync.playlists["Radio"]
        #expect([radio?.added, radio?.moved, radio?.dropped] == [2, 0, 2])
    }

    /// A song Music.app can't find by the title Radio stored is placed on
    /// its own, once Apple gives its new title, between the songs played
    /// before and after it.
    @Test func aSongMusicCantFindIsPlacedInPlayOrder() async throws {
        let harness = try await harnessWithSongs(["A", "B", "C", "D"])
        harness.music.renameInCatalog("B", to: "B [Remastered]")
        harness.clock.advance(hours: 1)
        harness.play("Band", "A", minutesAgo: 3)
        harness.play("Band", "B", minutesAgo: 2)
        harness.play("Band", "C", minutesAgo: 1)

        let sync = try await harness.radio.run().sync

        #expect(harness.music.playlists()["Radio"] == ["D", "A", "B [Remastered]", "C"])
        #expect(harness.music.playlists()["Radio Archive"] == ["D", "A", "B [Remastered]", "C"])
        #expect(sync.playlists["Radio"]?.moved == 3)
        #expect(sync.renamed == 1)
    }

    // MARK: Commands

    /// Writes an executable stand-in for a command.
    func standIn(_ name: String, in directory: URL, _ body: String) throws -> String {
        let url = directory.appendingPathComponent(name)
        try "#!/bin/sh\nhere=$(dirname \"$0\")\n\(body)\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url.path
    }

    func scratchDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("music-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// A process standing in for Music.app.
    func startStandInMusic() throws -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["30"]
        try process.run()
        return process
    }

    @Test func musicsFootprintIsReadFromItsProcess() async throws {
        let music = try startStandInMusic()
        defer { music.terminate() }
        let pid = music.processIdentifier

        #expect(ScriptedMusicApp.processIDs(at: "/bin/sleep").contains(pid))
        #expect(ScriptedMusicApp.processIDs(at: "/nonexistent/Music").isEmpty)
        let footprint = try #require(try ScriptedMusicApp(musicProcess: { pid }).footprint())
        #expect((1...(100 << 20)).contains(footprint))
        #expect(try ScriptedMusicApp(musicProcess: { nil }).footprint() == nil)
    }

    @Test func musicsPlayerStateIsReadFromItsReply() async throws {
        let directory = try scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let osascript = try standIn("osascript", in: directory, """
            printf '%s\\n' "$@" > "$here/arguments"
            cat "$here/reply"
            """)
        let music = ScriptedMusicApp(timeout: 10, osascript: osascript)
        func reply(_ text: String) throws {
            try text.write(to: directory.appendingPathComponent("reply"), atomically: true, encoding: .utf8)
        }

        try reply("false paused\n")
        #expect(try await music.activity() == MusicAppActivity(player: .paused, frontmost: false))
        let arguments = try String(contentsOf: directory.appendingPathComponent("arguments"), encoding: .utf8)
        #expect(arguments.contains("if application \"Music\" is not running then return \"not-running\""))
        #expect(arguments.contains("player state"))
        try reply("true fast forwarding")
        #expect(try await music.activity() == MusicAppActivity(player: .fastForwarding, frontmost: true))
        try reply("not-running")
        #expect(try await music.activity() == nil)
        try reply("false unknown")
        await #expect(throws: RadioError.self) { try await music.activity() }
    }

    /// What `open` said when LaunchServices still listed the Music that had
    /// just quit, on 2026-12-06.
    static let launchServicesBusy =
        "_LSOpenURLsWithCompletionHandler() failed for the application /System/Applications/Music.app with error -600."

    /// A stand-in osascript that records its arguments and makes the
    /// stand-in Music exit, as Music does once asked to quit.
    func quittingOSAScript(in directory: URL, music: Process) throws -> String {
        try "\(music.processIdentifier)".write(to: directory.appendingPathComponent("pid"), atomically: true, encoding: .utf8)
        return try standIn("osascript", in: directory, """
            printf '%s\\n' "$@" > "$here/osascript-arguments"
            kill "$(cat "$here/pid")"
            touch "$here/quit"
            """)
    }

    /// A stand-in's first line: counts its calls in `<name>-calls`, leaving
    /// this call's number in `$calls`.
    static let countCalls = #"calls=$(( $(cat "$0-calls" 2>/dev/null || echo 0) + 1 )); echo $calls > "$0-calls""#

    func calls(_ standIn: String) -> Int {
        (try? String(contentsOfFile: standIn + "-calls", encoding: .utf8))
            .flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 0
    }

    @Test func restartingQuitsMusicAndReopensItHidden() async throws {
        let directory = try scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let standInMusic = try startStandInMusic()
        defer { if standInMusic.isRunning { standInMusic.terminate() } }
        let pid = standInMusic.processIdentifier
        let osascript = try quittingOSAScript(in: directory, music: standInMusic)
        let lsappinfo = try standIn("lsappinfo", in: directory, #"printf '%s\n' "$@" > "$here/lsappinfo-arguments"; echo"#)
        let open = try standIn("open", in: directory, #"printf '%s\n' "$@" > "$here/open-arguments""#)
        let music = ScriptedMusicApp(timeout: 10, osascript: osascript, lsappinfo: lsappinfo, open: open, quitWait: 10,
                                     musicProcess: { pid })

        #expect(try await music.restart())

        let quit = try String(contentsOf: directory.appendingPathComponent("osascript-arguments"), encoding: .utf8)
        #expect(quit.contains("ignoring application responses"))
        #expect(quit.contains("tell application \"Music\" to quit"))
        let listed = try String(contentsOf: directory.appendingPathComponent("lsappinfo-arguments"), encoding: .utf8)
        #expect(listed == "find\nbundleid=com.apple.Music\n")
        let reopen = try String(contentsOf: directory.appendingPathComponent("open-arguments"), encoding: .utf8)
        #expect(reopen == "-g\n-j\n-a\nMusic\n")
    }

    /// On 2026-12-06, LaunchServices let go of the Music that quit about 0.1
    /// seconds after its process exited. `open` ran in between, sent the old
    /// process a reopen event, and failed with -600.
    @Test func musicIsReopenedOnlyOnceLaunchServicesLetsGoOfTheOneThatQuit() async throws {
        let directory = try scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let standInMusic = try startStandInMusic()
        defer { if standInMusic.isRunning { standInMusic.terminate() } }
        let pid = standInMusic.processIdentifier
        let osascript = try quittingOSAScript(in: directory, music: standInMusic)
        let lsappinfo = try standIn("lsappinfo", in: directory, """
            \(Self.countCalls)
            if [ $calls -lt 3 ]; then echo 'ASN:0x0-0x418ce88d-"Music":'; else echo; touch "$here/released"; fi
            """)
        let open = try standIn("open", in: directory, """
            [ -f "$here/released" ] || { echo '\(Self.launchServicesBusy)' >&2; exit 1; }
            touch "$here/opened"
            """)
        let music = ScriptedMusicApp(timeout: 10, osascript: osascript, lsappinfo: lsappinfo, open: open, quitWait: 10,
                                     musicProcess: { pid })

        #expect(try await music.restart())

        #expect(calls(lsappinfo) == 3)
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("opened").path))
    }

    @Test func aReopenLaunchServicesRefusesIsRetried() async throws {
        let directory = try scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let standInMusic = try startStandInMusic()
        defer { if standInMusic.isRunning { standInMusic.terminate() } }
        let pid = standInMusic.processIdentifier
        let osascript = try quittingOSAScript(in: directory, music: standInMusic)
        let lsappinfo = try standIn("lsappinfo", in: directory, "echo")
        let open = try standIn("open", in: directory, """
            \(Self.countCalls)
            [ $calls -lt 2 ] && { echo '\(Self.launchServicesBusy)' >&2; exit 1; }
            exit 0
            """)
        let music = ScriptedMusicApp(timeout: 10, osascript: osascript, lsappinfo: lsappinfo, open: open, quitWait: 10,
                                     musicProcess: { pid })

        #expect(try await music.restart())

        #expect(calls(open) == 2)
    }

    /// A Music that something outside Radio opened, such as the user, means
    /// the restart worked even though `open` failed.
    @Test func aReopenThatFailsWhileANewMusicRunsCountsAsARestart() async throws {
        let directory = try scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let oldMusic = try startStandInMusic()
        defer { if oldMusic.isRunning { oldMusic.terminate() } }
        let newMusic = try startStandInMusic()
        defer { newMusic.terminate() }
        let oldPID = oldMusic.processIdentifier, newPID = newMusic.processIdentifier
        let quit = directory.appendingPathComponent("quit").path
        let osascript = try quittingOSAScript(in: directory, music: oldMusic)
        let lsappinfo = try standIn("lsappinfo", in: directory, "echo")
        let open = try standIn("open", in: directory, """
            \(Self.countCalls)
            echo '\(Self.launchServicesBusy)' >&2
            exit 1
            """)
        let music = ScriptedMusicApp(timeout: 10, osascript: osascript, lsappinfo: lsappinfo, open: open, quitWait: 10,
                                     musicProcess: { access(quit, F_OK) == 0 ? newPID : oldPID })

        #expect(try await music.restart())

        #expect(calls(open) == 1)
    }

    @Test func aReopenThatKeepsFailingIsReportedWithoutOpensTrailingNewline() async throws {
        let directory = try scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let standInMusic = try startStandInMusic()
        defer { if standInMusic.isRunning { standInMusic.terminate() } }
        let pid = standInMusic.processIdentifier
        let osascript = try quittingOSAScript(in: directory, music: standInMusic)
        let lsappinfo = try standIn("lsappinfo", in: directory, "echo")
        let open = try standIn("open", in: directory, """
            \(Self.countCalls)
            echo '\(Self.launchServicesBusy)' >&2
            exit 1
            """)
        let music = ScriptedMusicApp(timeout: 10, osascript: osascript, lsappinfo: lsappinfo, open: open, quitWait: 10,
                                     musicProcess: { pid })

        let error = await #expect(throws: RadioError.self) { try await music.restart() }

        #expect(error?.description == "Couldn't reopen Music: \(Self.launchServicesBusy)")
        #expect(calls(open) == 5)
    }

    /// Waiting for LaunchServices shares the quit's deadline; `open` then
    /// goes ahead.
    @Test func waitingForLaunchServicesEndsAtTheQuitDeadline() async throws {
        let directory = try scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let standInMusic = try startStandInMusic()
        defer { if standInMusic.isRunning { standInMusic.terminate() } }
        let pid = standInMusic.processIdentifier
        let osascript = try quittingOSAScript(in: directory, music: standInMusic)
        let lsappinfo = try standIn("lsappinfo", in: directory, #"echo 'ASN:0x0-0x418ce88d-"Music":'"#)
        let open = try standIn("open", in: directory, #"touch "$here/opened""#)
        let music = ScriptedMusicApp(timeout: 10, osascript: osascript, lsappinfo: lsappinfo, open: open, quitWait: 1,
                                     musicProcess: { pid })

        #expect(try await music.restart())

        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("opened").path))
    }

    @Test func musicThatDoesntQuitIsLeftRunning() async throws {
        let directory = try scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let standInMusic = try startStandInMusic()
        defer { standInMusic.terminate() }
        let pid = standInMusic.processIdentifier
        let osascript = try standIn("osascript", in: directory, "exit 0")
        let open = try standIn("open", in: directory, #"touch "$here/opened""#)
        let music = ScriptedMusicApp(timeout: 10, osascript: osascript, open: open, quitWait: 1, musicProcess: { pid })

        #expect(try await !music.restart())

        #expect(standInMusic.isRunning)
        #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("opened").path))
    }

    /// Reading a playlist's tracks doesn't change it, so Music.app is asked
    /// to remove entries only for the tracks it lists more than once.
    @Test func entriesAreRemovedOnlyForTracksListedMoreThanOnce() async throws {
        let directory = try scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let osascript = try standIn("osascript", in: directory, """
            case "$2" in
            *"database ID of every track of"*) cat "$here/tracks" ;;
            *) shift 2; printf '%s\\n' "$@" > "$here/removed"; echo "removed 4" ;;
            esac
            """)
        let music = ScriptedMusicApp(timeout: 10, osascript: osascript)
        let removed = directory.appendingPathComponent("removed")
        func tracks(_ text: String) throws {
            try text.write(to: directory.appendingPathComponent("tracks"), atomically: true, encoding: .utf8)
        }

        try tracks("tracks 7 5 7 9 5 7\n")
        #expect(try await music.removeDuplicates(inPlaylist: "F4CE42B85D1F6855") == 4)
        #expect(try String(contentsOf: removed, encoding: .utf8) == "F4CE42B85D1F6855\n7\n5\n")

        try FileManager.default.removeItem(at: removed)
        for reply in ["tracks 7 5 9", "tracks ", "no-playlist"] {
            try tracks(reply)
            #expect(try await music.removeDuplicates(inPlaylist: "F4CE42B85D1F6855") == 0)
        }
        #expect(!FileManager.default.fileExists(atPath: removed.path))
        try tracks("Music got confused")
        await #expect(throws: RadioError.self) { try await music.removeDuplicates(inPlaylist: "F4CE42B85D1F6855") }
    }

    /// Each call sends the playlist's ID, how many of its songs to drop, and
    /// each song's title, artist, and album, and names each of its tracks in
    /// the one delete.
    @Test func anUpdateAsksAboutAtMostAHundredSongsAtATime() async throws {
        let directory = try scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let osascript = try standIn("osascript", in: directory, """
            n=$(( $(cat "$here/calls" 2>/dev/null || echo 0) + 1 ))
            echo "$n" > "$here/calls"
            printf '%s' "$2" > "$here/script$n"
            shift 2
            printf '%s\\n' "$@" > "$here/arguments$n"
            cat "$here/reply$n"
            """)
        let music = ScriptedMusicApp(timeout: 10, osascript: osascript)
        func file(_ name: String) throws -> String {
            try String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8)
        }
        func reply(_ replies: String...) throws {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent("calls"))
            for (index, text) in replies.enumerated() {
                try text.write(to: directory.appendingPathComponent("reply\(index + 1)"), atomically: true, encoding: .utf8)
            }
        }
        let drops = (1...2).map { MusicAppSong(name: "Old \($0)", artist: "Band", album: "Album") }
        let places = (1...150).map { MusicAppSong(name: "New \($0)", artist: "Band", album: "Album") }
        let words = { (word: String, count: Int) in Array(repeating: word, count: count).joined(separator: " ") }

        try reply("dropped dropped " + words("placed", 98), words("placed", 52))
        let outcomes = try await music.update(playlist: "F4CE42B85D1F6855", dropping: drops, placing: places)
        #expect(outcomes == [.dropped, .dropped] + Array(repeating: .placed, count: 150))
        #expect(try file("calls") == "2\n")
        let first = try file("arguments1").split(separator: "\n")
        #expect(first.prefix(8) == ["F4CE42B85D1F6855", "2", "Old 1", "Band", "Album", "Old 2", "Band", "Album"])
        #expect(first.count == 2 + 3 * 100)
        #expect(try file("arguments2").split(separator: "\n").prefix(3) == ["F4CE42B85D1F6855", "0", "New 99"])
        #expect(try file("script1").contains("database ID is (item 100 of doomed))"))
        #expect(try file("script2").contains("database ID is (item 52 of doomed))"))

        // Music.app couldn't find a song to drop, so the update stops there.
        try reply("dropped not-found " + words("skipped", 98), words("placed", 52))
        let stopped = try await music.update(playlist: "F4CE42B85D1F6855", dropping: drops, placing: places)
        #expect(stopped == [.dropped, .notFound] + Array(repeating: .skipped, count: 150))
        #expect(try file("calls") == "1\n")

        try reply("no-playlist")
        #expect(try await music.update(playlist: "F4CE42B85D1F6855", dropping: drops, placing: places) == nil)
        for confused in ["dropped dropped", "dropped dropped " + words("moved", 98)] {
            try reply(confused)
            await #expect(throws: RadioError.self) {
                try await music.update(playlist: "F4CE42B85D1F6855", dropping: drops, placing: places)
            }
        }
    }
}
