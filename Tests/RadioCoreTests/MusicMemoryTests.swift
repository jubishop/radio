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

    @Test func restartingQuitsMusicAndReopensItHidden() async throws {
        let directory = try scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let standInMusic = try startStandInMusic()
        defer { if standInMusic.isRunning { standInMusic.terminate() } }
        let pid = standInMusic.processIdentifier
        try "\(pid)".write(to: directory.appendingPathComponent("pid"), atomically: true, encoding: .utf8)
        // Music exits by itself once asked to quit.
        let osascript = try standIn("osascript", in: directory, """
            printf '%s\\n' "$@" > "$here/osascript-arguments"
            kill "$(cat "$here/pid")"
            """)
        let open = try standIn("open", in: directory, #"printf '%s\n' "$@" > "$here/open-arguments""#)
        let music = ScriptedMusicApp(timeout: 10, osascript: osascript, open: open, quitWait: 10, musicProcess: { pid })

        #expect(try await music.restart())

        let quit = try String(contentsOf: directory.appendingPathComponent("osascript-arguments"), encoding: .utf8)
        #expect(quit.contains("ignoring application responses"))
        #expect(quit.contains("tell application \"Music\" to quit"))
        let reopen = try String(contentsOf: directory.appendingPathComponent("open-arguments"), encoding: .utf8)
        #expect(reopen == "-g\n-j\n-a\nMusic\n")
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
}
