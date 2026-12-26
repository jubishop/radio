import Foundation
import RadioCore
import Testing

@Suite struct AlertTests {
    @Test func aFeedFailingForTwoHoursSendsOneAlert() async throws {
        let harness = try Harness()
        _ = try await harness.radio.addStation(slug: "alt1021rva")
        harness.audacy.setFailing("101-1041", true)

        _ = try await harness.radio.run()
        harness.clock.advance(hours: 1.5)
        _ = try await harness.radio.run()
        #expect(harness.pushes.isEmpty)

        harness.clock.advance(hours: 0.5)
        _ = try await harness.radio.run()
        harness.clock.advance(hours: 0.25)
        _ = try await harness.radio.run()
        #expect(harness.pushes == ["Radio: Alt 102.1 feed is down"])
    }

    @Test func aRecoveredFeedCanAlertAgainLater() async throws {
        let harness = try Harness()
        _ = try await harness.radio.addStation(slug: "alt1021rva")
        harness.audacy.setFailing("101-1041", true)
        _ = try await harness.radio.run()
        harness.clock.advance(hours: 2)
        _ = try await harness.radio.run()

        harness.audacy.setFailing("101-1041", false)
        _ = try await harness.radio.run()
        harness.audacy.setFailing("101-1041", true)
        _ = try await harness.radio.run()
        harness.clock.advance(hours: 2)
        _ = try await harness.radio.run()

        #expect(harness.pushes.count == 2)
    }

    @Test func aRejectedSignInAlertsOnceAndShowsOnTheDashboard() async throws {
        let harness = try Harness()
        try await harness.signIn()
        _ = try await harness.radio.addStation(slug: "alt1021rva")
        harness.music.addToCatalog("Muse", "Uprising")
        harness.play("Muse", "Uprising")
        _ = try await harness.radio.poll()
        harness.music.setUserTokenStatus(403)

        _ = try await harness.radio.run()
        harness.clock.advance(hours: 1)
        _ = try await harness.radio.run()

        #expect(harness.pushes == ["Radio: Apple Music sign-in needed"])
        #expect(harness.pushLinks == ["http://localhost:8102/auth"])
        #expect(harness.pushMessages.first?.contains("To sign in again, open http://localhost:8102/auth on the primary Mac.") == true)
        guard case .rejected = try await harness.radio.appleMusicState() else {
            Issue.record("expected a rejected sign-in")
            return
        }

        harness.music.setUserTokenStatus(200)
        try await harness.radio.saveUserToken("fresh-token")
        _ = try await harness.radio.run()
        #expect(harness.music.playlists()["Radio"] == ["Uprising"])
        #expect(try await harness.radio.appleMusicState() == .connected(storefront: "us", signedInAt: harness.clock.now))
    }

    /// A new MusicKit key answers 401 intermittently for several minutes while
    /// Apple rolls it out (seen 2026-10-13), so a brief rejection isn't news.
    @Test func aBriefRejectionDoesNotAlert() async throws {
        let harness = try Harness()
        try await harness.signIn()
        _ = try await harness.radio.addStation(slug: "alt1021rva")
        harness.music.addToCatalog("Muse", "Uprising")
        harness.play("Muse", "Uprising")
        harness.music.setUserTokenStatus(401)

        _ = try await harness.radio.run()
        harness.clock.advance(hours: 0.5)
        _ = try await harness.radio.run()
        harness.music.setUserTokenStatus(200)
        harness.clock.advance(hours: 0.25)
        _ = try await harness.radio.run()

        #expect(harness.pushes.isEmpty)
        #expect(harness.music.playlists()["Radio"] == ["Uprising"])
    }

    /// Music.app's "The Music Library file cannot be saved" alert waited,
    /// unseen, for Music to be opened from 11:28 PM on 2026-10-24 to 9:13 AM
    /// the next day, and Music.app took in no library changes meanwhile.
    @Test func musicBehindItsLibraryForHalfAnHourAlertsOnceAndShowsOnTheDashboard() async throws {
        let harness = try Harness()
        try await harness.signIn()
        _ = try await harness.radio.addStation(slug: "alt1021rva")
        harness.musicApp.setBehind(true)
        let firstRun = harness.clock.now

        _ = try await harness.radio.run()
        harness.clock.advance(hours: 0.25)
        _ = try await harness.radio.run()
        #expect(harness.pushes.isEmpty)
        #expect(try await harness.radio.status().musicBehindSince == firstRun)
        let page = String(decoding: await Dashboard(radio: harness.radio).handle(
            WebRequest(method: "GET", path: "/", query: [:], headers: [:], body: Data(), isFromThisMacOrTailnet: false)
        ).body, as: UTF8.self)
        #expect(page.contains("Music stopped taking in library changes around \(displayTime(firstRun))"))
        #expect(page.contains("Open Music on the primary Mac to see it."))

        harness.clock.advance(hours: 0.25)
        _ = try await harness.radio.run()
        harness.clock.advance(hours: 0.25)
        _ = try await harness.radio.run()
        #expect(harness.pushes == ["Radio: Music needs attention"])
        #expect(harness.pushMessages.first?.hasPrefix("Music on the primary Mac stopped taking in library changes") == true)
        #expect(harness.pushLinks == ["http://jubi.local:8102"])

        harness.musicApp.setBehind(false)
        _ = try await harness.radio.run()
        #expect(try await harness.radio.status().musicBehindSince == nil)
        harness.musicApp.setBehind(true)
        _ = try await harness.radio.run()
        harness.clock.advance(hours: 0.5)
        _ = try await harness.radio.run()
        #expect(harness.pushes.count == 2)
    }

    @Test func musicCatchingUpWithinHalfAnHourDoesNotAlert() async throws {
        let harness = try Harness()
        try await harness.signIn()
        _ = try await harness.radio.addStation(slug: "alt1021rva")
        harness.musicApp.setBehind(true)
        _ = try await harness.radio.run()
        harness.clock.advance(hours: 0.25)
        harness.musicApp.setBehind(false)
        _ = try await harness.radio.run()
        harness.musicApp.setBehind(true)
        _ = try await harness.radio.run()
        harness.clock.advance(hours: 0.25)
        _ = try await harness.radio.run()

        #expect(harness.pushes.isEmpty)
    }

    /// A run that can't read the log can't tell whether Music.app caught up.
    @Test func anUnreadableLogLeavesMusicAsLastSeen() async throws {
        let harness = try Harness()
        try await harness.signIn()
        _ = try await harness.radio.addStation(slug: "alt1021rva")
        harness.musicApp.setBehind(true)
        _ = try await harness.radio.run()
        harness.musicApp.setBehind(nil)
        harness.clock.advance(hours: 0.25)
        _ = try await harness.radio.run()
        #expect(try await harness.radio.status().musicBehindSince != nil)
        harness.musicApp.setBehind(true)
        harness.clock.advance(hours: 0.25)
        _ = try await harness.radio.run()

        #expect(harness.pushes == ["Radio: Music needs attention"])
    }

    @Test func theDailyReminderCoversEverySongWaitingForReview() async throws {
        let harness = try Harness()
        try await harness.signIn()
        _ = try await harness.radio.addStation(slug: "alt1021rva")
        _ = try await harness.radio.run()

        harness.clock.advance(hours: 12)
        harness.playHeld("Unknown Band", "First")
        harness.playHeld("Unknown Band", "Second", minutesAgo: 1)
        _ = try await harness.radio.run()
        #expect(harness.pushes.isEmpty)
        #expect(harness.emails.isEmpty)

        harness.clock.advance(hours: 12)
        _ = try await harness.radio.run()
        #expect(harness.pushes == ["Radio: songs to review"])
        let message = String(decoding: try #require(harness.http.requests("POST https://api.pushover.net/").last?.body), as: UTF8.self)
        #expect(message.contains("2%20songs%20need"))
        #expect(harness.emails.map { $0["subject"] as? String } == ["Radio: 2 songs to review"])

        // Songs left waiting come up again the next day.
        harness.clock.advance(days: 1)
        _ = try await harness.radio.run()
        #expect(harness.pushes.count == 2)
        #expect(harness.emails.count == 2)

        for song in try await harness.radio.heldSongs() {
            try await harness.radio.ignore(songID: song.id)
        }
        harness.clock.advance(days: 1)
        _ = try await harness.radio.run()
        #expect(harness.pushes.count == 2)
        #expect(harness.emails.count == 2)
    }

    /// A late run, or a day without runs, doesn't make later reminders late.
    @Test func theDailyReminderKeepsItsTimeOfDay() async throws {
        let harness = try Harness()
        try await harness.signIn()
        _ = try await harness.radio.addStation(slug: "alt1021rva")
        harness.playHeld("Unknown Band", "First")
        _ = try await harness.radio.run()

        harness.clock.advance(hours: 24.25)
        _ = try await harness.radio.run()
        #expect(harness.pushes.count == 1)
        harness.clock.advance(hours: 23.75)
        _ = try await harness.radio.run()
        #expect(harness.pushes.count == 2)

        harness.clock.advance(days: 2.25)
        _ = try await harness.radio.run()
        harness.clock.advance(hours: 0.25)
        _ = try await harness.radio.run()
        #expect(harness.pushes.count == 3)
        harness.clock.advance(hours: 17.75)
        _ = try await harness.radio.run()
        #expect(harness.pushes.count == 4)
    }

    /// A reminder more than half a day late skips the next day's, so two
    /// don't come close together.
    @Test func aVeryLateReminderSkipsTheNextOne() async throws {
        let harness = try Harness()
        try await harness.signIn()
        _ = try await harness.radio.addStation(slug: "alt1021rva")
        harness.playHeld("Unknown Band", "First")
        _ = try await harness.radio.run()

        harness.clock.advance(days: 1.75)
        _ = try await harness.radio.run()
        #expect(harness.pushes.count == 1)
        harness.clock.advance(hours: 6)
        _ = try await harness.radio.run()
        #expect(harness.pushes.count == 1)
        harness.clock.advance(days: 1)
        _ = try await harness.radio.run()
        #expect(harness.pushes.count == 2)
    }

    /// The user asked on 2026-11-21 to hear only about songs Jev didn't add.
    @Test func theReviewEmailListsEachSongJevDidNotAddAndLinksToTheReviewPage() async throws {
        let harness = try Harness()
        try await harness.signIn()
        _ = try await harness.radio.addStation(slug: "alt1021rva")
        harness.music.addToCatalog("Nirvana", "Lake of Fire (Live Acoustic)", album: "MTV Unplugged In New York")
        harness.jev.score("Lake of Fire (Live Acoustic)", 0.6)
        harness.play("Nirvana", "Lake Of Fire", minutesAgo: 5)
        harness.playHeld("Simon & <Unknown>", "Nobody Knows")
        _ = try await harness.radio.run()
        harness.clock.advance(days: 1)
        _ = try await harness.radio.run()

        let email = try #require(harness.emails.first)
        #expect(email["from"] as? String == "Radio <radio@jubishop.com>")
        #expect(email["to"] as? [String] == ["me@example.com"])
        #expect(email["subject"] as? String == "Radio: 1 song to review")
        #expect(harness.http.requests("POST https://api.resend.com/emails").first?.headers["Authorization"] == "Bearer resend-key")
        let text = try #require(email["text"] as? String)
        #expect(text.contains("http://jubi.local:8102/review"))
        #expect(text.contains("Simon & <Unknown> – Nobody Knows\n  1 play on Alt 102.1 · last "))
        #expect(!text.contains("Lake Of Fire"))
        let html = try #require(email["html"] as? String)
        #expect(html.contains("href=\"http://jubi.local:8102/review\""))
        #expect(html.contains("Simon &amp; &lt;Unknown&gt; – Nobody Knows"))
        #expect(!html.contains("<Unknown>"))
    }

    /// Sign-in works over Tailscale, so with a Tailscale dashboard the alert
    /// links where any of the user's devices can sign in.
    @Test func theSignInAlertLinksToATailscaleDashboard() async throws {
        let dashboard = "http://primary-mac.tail1234.ts.net:8102"
        let harness = try Harness(dashboardURL: dashboard)
        try await harness.signIn()
        _ = try await harness.radio.addStation(slug: "alt1021rva")
        harness.music.addToCatalog("Muse", "Uprising")
        harness.play("Muse", "Uprising")
        _ = try await harness.radio.poll()
        harness.music.setUserTokenStatus(403)
        _ = try await harness.radio.run()
        harness.clock.advance(hours: 1)
        _ = try await harness.radio.run()

        #expect(harness.pushLinks == ["\(dashboard)/auth"])
        #expect(harness.pushMessages.first?.hasSuffix("To sign in again, open \(dashboard)/auth.") == true)
        #expect(harness.pushMessages.first?.contains("primary Mac") == false)
    }

    @Test func alertsLinkToTheConfiguredDashboard() async throws {
        let dashboard = "http://primary-mac.tail1234.ts.net:8102"
        let harness = try Harness(dashboardURL: dashboard)
        try await harness.signIn()
        _ = try await harness.radio.addStation(slug: "alt1021rva")
        harness.playHeld("Unknown Band", "First")
        _ = try await harness.radio.run()
        harness.audacy.setFailing("101-1041", true)
        harness.clock.advance(hours: 2)
        _ = try await harness.radio.run()
        harness.clock.advance(hours: 22)
        _ = try await harness.radio.run()

        #expect(harness.pushes == ["Radio: Alt 102.1 feed is down", "Radio: songs to review"])
        #expect(harness.pushLinks == [dashboard, "\(dashboard)/review"])
        let email = try #require(harness.emails.first)
        #expect((email["text"] as? String)?.contains("Review it at \(dashboard)/review.\n") == true)
        #expect((email["html"] as? String)?.contains("href=\"\(dashboard)/review\"") == true)
    }

    @Test func aFailedEmailIsRetriedWithoutRepeatingThePush() async throws {
        let harness = try Harness()
        try await harness.signIn()
        _ = try await harness.radio.addStation(slug: "alt1021rva")
        harness.playHeld("Unknown Band", "First")
        _ = try await harness.radio.run()

        harness.http.on("POST https://api.resend.com/") { _ in json(["message": "unavailable"], status: 500) }
        harness.clock.advance(days: 1)
        await #expect(throws: (any Error).self) { try await harness.radio.run() }

        harness.http.on("POST https://api.resend.com/") { _ in json(["id": "email-2"]) }
        harness.clock.advance(hours: 0.25)
        _ = try await harness.radio.run()
        _ = try await harness.radio.run()
        #expect(harness.pushes.count == 1)
        #expect(harness.emails.count == 2)
    }

    /// Without one service's keys, the other still reminds once a day.
    @Test(arguments: [true, false]) func eitherReminderWorksAlone(pushover: Bool) async throws {
        let harness = try Harness(pushover: pushover, email: !pushover)
        try await harness.signIn()
        _ = try await harness.radio.addStation(slug: "alt1021rva")
        harness.playHeld("Unknown Band", "First")
        _ = try await harness.radio.run()

        harness.clock.advance(days: 1)
        _ = try await harness.radio.run()
        harness.clock.advance(hours: 0.25)
        _ = try await harness.radio.run()
        harness.clock.advance(days: 1)
        _ = try await harness.radio.run()

        #expect(harness.http.requests("POST https://api.pushover.net/").count == (pushover ? 2 : 0))
        #expect(harness.emails.count == (pushover ? 0 : 2))
    }

    @Test func noAlertsAreSentWithoutPushoverKeys() async throws {
        let harness = try Harness(pushover: false)
        _ = try await harness.radio.addStation(slug: "alt1021rva")
        harness.audacy.setFailing("101-1041", true)
        _ = try await harness.radio.run()
        harness.clock.advance(hours: 3)
        _ = try await harness.radio.run()
        #expect(harness.http.requests("POST https://api.pushover.net/").isEmpty)
    }
}
