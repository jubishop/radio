---
status: current
---

# Radio design

Radio logs each song its stations play, starting with Alt 102.1 (WRXL,
Richmond). It keeps the 100 most recently played in an Apple Music playlist
named "Radio", the 100 newest releases in "Radio (New)", 100 recently played
that the user hasn't played much in "Radio (Unplayed)", and the 10,000 most
recently played in "Radio Archive". This page records the accepted
decisions, the constraints they rest on, and the questions still open. Feed details are in
[Audacy now-playing feed](audacy-now-playing-feed.md),
[iHeartRadio track history](iheart-track-history.md), and
[Hubbard Radio listen-live cues](hubbard-listen-live-cues.md).

## Constraints

- **Runs on the user's primary Mac, `jubi.local`.** The user set this
  requirement on 2026-10-13. On that date, the machine's `pmset` sleep setting
  was `0` (it never sleeps) and it had been up for 13 days.
- **Audacy's feed keeps only the last 50 plays,** about four hours, and
  older plays can't be fetched. If the logger stops for longer than that,
  those plays are lost. iHeartRadio's feed returns up to 200 plays, about 18
  hours, and Hubbard Radio's up to 300, about 21 hours.
- **Apple publishes no playlist size limit.** Apple's
  [Music guide](https://support.apple.com/guide/music/access-to-your-music-library-musa3dd5209/mac)
  caps the cloud library at 100,000 songs, not counting iTunes Store
  purchases. It doesn't say whether a playlist has a limit or what happens
  past one (checked 2026-10-13). In a 2022
  [Apple Community thread](https://discussions.apple.com/thread/253717041),
  a user reported that a playlist stopped at 50,000 songs: songs added past
  that appeared at first, then disappeared without an error. Apple hasn't
  confirmed this. "Radio" holds at most 100 songs and "Radio Archive" at
  most 10,000, but songs they drop stay in the library, so the library grows
  with every new song a station plays. On 2026-10-13, the library held 3,787
  songs, and Radio's first five hours on one station logged 66 plays of 64
  songs.
- **Music.app overwrites a playlist it edits.** After Music.app changes a
  playlist, it uploads its own copy, which replaces Apple's. Songs the web
  API added that hadn't reached the Mac yet are lost, though the API reported
  success. Apple doesn't document this. On 2026-10-13, by 7:30 PM PDT,
  Apple's copy of "Radio" held 35 songs while Radio's database listed 100,
  and "Radio Archive" held 94 of 166. Syncs that edited a playlist through
  Music.app lost nearly every song the API added in that sync, and syncs
  that didn't use Music.app lost none.
- **Music's playlists can't show more columns.** In Music 1.7 on macOS
  27.0.1, a playlist has no column options, and its View menu offers only a
  fixed "Sort By" list without comments. The Songs view has column options,
  including Comments. The user reported this on 2026-10-13. A comment
  belongs to the library track, so it shows wherever the song does, and
  changing it edits no playlist. On 2026-10-13, Music.app's scripting set the
  comment of an Apple Music track in "Radio", and the comment was still there
  three minutes later. None of the library's 3,846 tracks had a comment.
- **An unseen Music.app alert can keep it from taking in library changes.**
  On 2026-10-25 at 9:12 AM PDT, opening Music showed "The Music Library file
  cannot be saved. A duplicate file name was specified." People have reported
  this alert since 2021, and Apple hasn't said what causes it. Music.app had
  stopped applying the library's changes at 11:28 PM the night before, right
  after one of Radio's syncs, most likely when the save failed. Like any
  alert from an app in the background, it waited for Music to be opened, and
  dismissing it at 9:13 AM let Music.app catch up on about 3,600 changes at
  once. In between, Radio's edits through Music.app still reached the
  library and were saved, but Music.app couldn't find a song the web API
  added at 12:13 AM until it caught up. With each of those edits, the
  library agent (`AMPLibraryAgent`) logged that Music.app "sent change using
  non-current revision". It logged none in the day before. Nothing was lost,
  and "Radio", "Radio (New)", and "Radio (Unplayed)" each held 100 songs
  afterward.
- **Music.app's memory grows until it's reopened.** The user reported on
  2026-12-04 that they had to kill and reopen Music.app by hand as its
  memory kept growing. Two minutes after they reopened it at 8:32 AM PST
  that day, `proc_pid_rusage` reported a 387 MB physical footprint, the
  figure in Activity Monitor's Memory column, and 661 MB resident. On
  2026-12-06 at 5:27 PM PST, the same process's footprint was 7.1 GB and
  its resident size 1.5 GB, an average growth of about 2.8 GB a day.
  Between Radio's restarts from 2026-12-07 to 2026-12-13, while Music was
  stopped or paused, it grew 2.7 to 3.0 GB a day. The next item explains
  most of it. In the week after Radio
  [kept one entry per track](#keep-one-entry-per-track-in-each-playlist)
  and [deleted a playlist's entries at once](#delete-a-playlists-entries-at-once),
  it grew about 0.03 GB a day.
- **Music.app keeps two copies of a playlist's entries each time it deletes
  any of them.** Each copy takes about 56 bytes an entry, and Music keeps it
  until it quits. One delete keeps two however many entries it removes, and
  adding a track keeps none, as a
  [scratch playlist showed](#delete-a-playlists-entries-at-once) later on
  2026-12-13. Until then, Radio deleted each song it dropped or moved on its
  own, so while it added as many songs as it dropped, its copies came to one
  for each song added or dropped and two for each moved, counted below as
  changes. On 2026-12-13, 30 hours after a restart, `heap` found 3,834
  blocks of 912 KB in Music, 3.4 GB of its 4.0 GB footprint, about one for
  each change to "Radio", which held 16,515 entries, as a later item
  describes. It found 3,840 blocks of 96 to 112 KB, about one for each
  change to "Radio Archive", with 1,758. A run that day made 22 changes to
  each of the two and added exactly 22 blocks of 912 KB and 22 of 112 KB.
  Charging each
  run's changes at those sizes predicts the growth until the next run,
  31.6 MB against 32.8 MB on average over 116 runs from 2026-12-07 on, and
  a line fitted to those runs leaves about 4 MB a run, 0.35 GB a day, that
  changes don't explain. Reading keeps nothing: 20 of the searches an edit
  makes, 5 reads of every track's listens, and 20 reads of the player
  state, each in its own `osascript` process or all in one, added no block
  and under 0.2 MB. Without changes, Music grew under 1 MB in each of two
  quiet stretches of 10 and 15 minutes between runs.
- **Something copies a whole playlist's entries again.** On 2026-12-13,
  "Radio" held the 99 songs Radio had placed plus "Flower In A Hurricane
  [From GTAVI: Original Score]" 16,384 times and blink-182's "ONE MORE TIME"
  32 times, as 32 runs of 512 copies of the first, each followed by one of
  the second. That fits a playlist appended to itself 14 times, with Radio's
  edits clearing the copies of the songs it holds, since placing and
  dropping delete every entry of a track. Radio held neither song there:
  Apple had renamed the first's catalog song, and its library track with it,
  from the "Flower In A Hurricane [from GTAVI]" Radio had stored, so Radio
  couldn't find its entry to drop it. What copies the entries isn't known;
  the other three playlists held no copies.
- **Music.app finds a song only by title and artist.** Two catalog songs with
  the same title and artist, such as "STAY" on an album and on its single,
  are one entry to Music.app's scripting, which compares them ignoring case.
  On 2026-10-25, stations' different spellings of four songs had matched
  such pairs, so "Radio Archive" held 836 songs while Radio counted 840.
- **Apple renames catalog songs, and their library tracks follow.** On
  2026-11-02, after Radio commented its 1:32 PM PST play and before its next
  play at 8:33 PM, "Flower In A Hurricane [from GTAVI]" became "Flower In A
  Hurricane [From GTAVI: Original Score]", in Apple's catalog and in Music.
  Radio had stored the old title when it matched the song, so it couldn't
  find the song through 2026-12-13, though stations played it 510 times
  since. That day, Apple's public catalog lookup gave another title or
  artist than Radio had stored for 4 of Radio's 1,758 catalog songs.

## Decisions

### Read the Audacy JSON feed, not the audio stream

Accepted 2026-10-13. The user's plan said to use a JSON now-playing feed if one
existed, and one does. It already has the artist, title, start time, and a
play ID, so the logger doesn't need the stream URL, ICY metadata, HLS ID3
tags, or AVFoundation.

The user's plan ruled out a cloud scheduled task because hourly runs would
miss songs. With a four-hour feed window, an hourly run would catch every
play, so that reason no longer applies. The logger stays on the primary Mac
because the user requires it.

### Keep the playlist up to date

Accepted 2026-10-13. The logger runs indefinitely, and a scheduled sync adds
newly heard songs to the playlist. This replaces the plan's one-time playlist
built after one or two weeks. The user accepted the recommendation, whose
reason was that a poll every 15 minutes costs almost nothing. The tradeoff is
that playlist creation must be automated, so pasting the list into a web
service by hand isn't enough.

### Add every unique song the first time it plays

Accepted 2026-10-13. Every song a station plays goes into the playlist,
added the first time it's heard. Its order was first-heard order until a
[later decision](#move-a-re-played-song-to-the-end-of-the-playlist) the same
day ordered it by most recent play. The playlist only grew until
[another decision](#keep-only-the-100-most-recently-played-songs) that day
capped it at 100 songs. The user accepted the recommendation, whose reasons were that it
matches the goal of logging every song and that the public Apple Music API
seems to support only adding tracks to library playlists. Apple said in its
developer forums that it couldn't offer removal, and developers report that
DELETE and PUT now return 403. No official Apple documentation was found that
supports removing tracks (searched 2026-10-13). The tradeoff is that one-off
songs from specialty shows, such as the Sunday "Underexposed" local-music
show, are included.

### Move a re-played song to the end of the playlist

Accepted 2026-10-13. This replaces the first-heard order in the decision
above. When a song already in the playlist plays again on any station, Radio
moves its entry to the end. The playlist is therefore ordered by most recent
play,
and sorting it in reverse (newest first) shows re-played songs at the top. The
user asked for re-played songs to return to the top and chose the recommended
approach.

No Apple interface Radio can use reorders a playlist:

- The web API only adds tracks.
- The macOS 27 SDK marks every MusicKit library write (`createPlaylist`,
  `add`, `edit`) as `@available(macOS, unavailable)`, checked 2026-10-13.
- Music.app's scripting `move` command applies only to playlists.

Radio therefore moves the song through Music.app on the primary Mac: it
copies the entry to the end of the same playlist, then deletes the original.
New songs were still added through the web API until a
[later decision](#change-the-playlists-only-through-musicapp) the same day.
Costs:

- Music.app on the primary Mac must stay signed in with Sync Library on.
- The user approves "radio wants to control Music" once.
- `bin/deploy` signs the binary with the user's Apple Development identity,
  so that approval survives updates.
- If Music.app can't move a song, it stays where it is. The move stays
  pending and is retried on each later sync until Music.app succeeds. A song
  whose track still isn't in the library an hour after Radio asked Apple to
  add it stays where it is.

The rejected alternatives were rebuilding the playlist newest-first on every
sync, which rewrites the whole playlist and risks iCloud sync conflicts, and
keeping first-heard order.

### Sync through the Apple Music REST API from a headless CLI

Accepted 2026-10-13. A command that launchd runs uses the Apple Music REST API
to search the catalog and add songs to the library. Until a
[later decision](#change-the-playlists-only-through-musicapp) the same day, it
also created the playlists and added songs to them. On each
run it signs its own developer token with a MusicKit `.p8` key from the user's
paid Apple Developer team, `34TKMKM889`. The membership was confirmed from
App Store provisioning profiles on this Mac. A local browser page uses
MusicKit JS for a one-time sign-in that gets the Music User Token. The user
accepted the recommendation, whose reason was that a plain CLI is the
simplest thing for launchd to run headless.

The rejected alternative was a signed macOS app using the MusicKit framework,
which has no user token to renew but needs an Xcode project, code signing,
and a running app. The tradeoffs of the CLI:

- The Music User Token reportedly expires after about six months, and then
  the user must sign in again. The sync must fail clearly and notify the user
  when that happens.
- The user must create the MusicKit key in their developer account.
- TuneMyMusic and Soundiiz are ruled out, because keeping the playlist up to
  date needs automated syncs.

### Write it as a Swift package with no dependencies

Accepted 2026-10-13. The tool is a Swift package that builds one executable.
It uses URLSession for HTTP and JSON, CryptoKit P256 to sign the ES256
developer token, and Swift Testing for tests. The user accepted the
recommendation, whose reasons were that Swift 6.4 is already installed, the
user works in Swift, the platform frameworks cover everything with no
third-party packages, and launchd can run a single compiled binary.

Python and Ruby were rejected. Both would need either a dependency or a
hand-written DER-to-raw signature conversion for the JWT, and launchd would
have to depend on a user-managed interpreter.

### Store plays and sync state in SQLite outside the repository

Accepted 2026-10-13. The tool keeps its state in
`~/Library/Application Support/Radio/radio.sqlite` and reads it through
macOS's built-in SQLite3 C library. The database records each play, keyed by
the feed's play ID, along with each song's Apple Music match and whether it
has been added to the playlist. A `radio export` command writes the CSV the
user's plan described. The user accepted the recommendation, whose reasons
were that sync state needs safe updates and has no dependency cost, and that
data outside the checkout survives clones and deleted worktrees. This replaces
the plan's CSV-only log, so the data can't be opened directly in a
spreadsheet without running the export.

### Keep Apple credentials in owner-only files

Accepted 2026-10-13. The MusicKit key (`AuthKey_<KEYID>.p8`) and a
`credentials.json` file with the key ID, team ID, and Music User Token live in
`~/Library/Application Support/Radio`, with mode `0600`. The tool refuses to
use a credential file that other users can read. The user accepted the
recommendation, whose reasons were that it works headless under launchd with
no prompts and matches the user's plaintext `~/.env` setup for other API keys.
The tradeoff is that the secrets aren't encrypted at rest.

The macOS Keychain was rejected because access depends on the binary's code
signature, and an approval dialog would block headless runs. 1Password was
rejected because the user's Git workflow notes say to avoid 1Password prompts
in automated work.

### Send Pushover alerts for failures only

Accepted 2026-10-13. The user authorized Radio to send Pushover alerts in two
cases: when Apple Music rejects the Music User Token, and when the feed has
failed for more than two hours. The second case matters because plays older
than the feed's window of about four hours are lost. A problem sends at most
one alert until it recovers. On 2026-10-13 the sign-in alert gained a one-hour
delay, so it fires only when rejection persists. The reason: a newly created
MusicKit key answered 401 intermittently for several minutes while Apple
rolled it out, and one 401 had sent a false alert. Radio reads `PUSHOVER_USER_KEY` and
`PUSHOVER_API_KEY` from `~/.env` at run time, so `~/.env` remains their only
copy. Both names were present there, in an owner-only file, on 2026-10-13.
The user accepted the recommendation, whose reason was that a lapsed token or
a dead feed is otherwise invisible until the playlist stops growing. Radio
sends no alerts for new songs. A third case,
[Music.app falling behind its library](#alert-when-musicapp-falls-behind-its-library),
came on 2026-10-25.

### Alert when Music.app falls behind its library

Accepted 2026-10-25. After an unseen Music.app alert
[kept it from taking in library changes](#constraints) for nearly ten hours,
the user chose the recommended Pushover alert over a dashboard notice alone
or no change. Radio can't prevent the alert, which is Music.app's, so it
makes the stall visible:

- **Detection:** after each scheduled run's sync, Radio asks the unified log
  (`log show`) whether `AMPLibraryAgent` logged "sent change using
  non-current revision" since the run began, and whether Music.app then took
  in the library's revision that the note names, such as `library:11092`.
  Music.app logs "Starting applying 2 changes from library at revision:
  11093." and then "Applied 2 changes from library" when it does. A run with
  a note that Music.app hasn't caught up to marks Music as behind, a run
  without one clears the mark, and a run that can't read the log changes
  nothing. This needs no new permission and took about 1.4 seconds on
  2026-10-25.
- **Healthy notes:** a working Music.app also sends a change one revision
  behind now and then, when another change reaches the library just before
  its own, and takes in that change within seconds. On 2026-11-09 it did
  this 15 times between 2 and 7 PM PST, each time one revision behind.
  Radio first counted any note as behind, so runs in a row that each found
  one sent a false alert that evening. Music.app caught up after every one
  of those notes, so the revision check finds none of those runs behind.
- **Alert:** once Music has been behind for 30 minutes, one Pushover alert
  says to open Music on the primary Mac, and links to the dashboard. It can
  alert again only after Music catches up. The dashboard and `radio status`
  show the problem as soon as a run finds it.

The rejected signals:

- **Music's windows:** a waiting alert has no window until Music is opened.
  Two test dialogs on 2026-10-25 showed none until the user clicked Music in
  the Dock.
- **A song that doesn't reach Music.app:** Music.app also misses some songs
  for other reasons. "Black Stars" waited about 14 hours on 2026-10-23,
  including after Music was reopened, so this would send false alerts.

The tradeoffs:

- The alert comes 30 to 45 minutes after Music stalls, since runs are about
  15 minutes apart.
- It depends on log text Apple doesn't document. If Apple changes the
  library agent's note, the alert stops firing. If Apple changes Music.app's
  "Starting applying" or "Applied" text, or a note no longer names the
  library's revision, every note counts as behind again, and healthy notes
  in runs in a row can send false alerts.
- A run whose sync made no Music.app edits finds no note and clears the mark.

### Restart Music.app when its memory passes 4 GB while nothing plays

Accepted 2026-12-04. Music.app's memory
[grows until it's reopened](#constraints), so the user chose a guard that
ends the manual restarts whatever the cause turns out to be, and whose run
log gives the search for that cause its data:

- **Measure:** in each `radio run`, after polling and before the run's
  first Music.app call, Radio reads Music's physical footprint
  (`ri_phys_footprint` from `proc_pid_rusage`), which needs no permission
  for a process running as the same user. It then asks Music for its
  player state and whether it's the frontmost app. The run log records
  both, such as `Music: 1.2 GB, paused`, and the log and its rotated copy
  hold weeks of runs: the rotated copy's 1 MB held the 22 days from
  2026-11-05 to 2026-11-27.
- **Restart:** when the footprint is over 4 GB and Music is stopped, or has
  been paused in every run for the last 30 minutes, three runs in a row,
  Radio quits Music and reopens it hidden in the background, as
  `open -g -j -a Music` does, and logs `Restarted Music at 4.3 GB`. Playing,
  fast forwarding, and rewinding count as playing, and Radio never restarts
  Music while it's the frontmost app. Radio keeps when a run first found
  Music paused, as `music.paused_since`, and clears it when a run finds any
  other state; 29 minutes count as 30, so a run that starts a little early
  still counts as the third.
- **Quit, never kill:** Radio asks Music to quit through AppleScript's
  `quit`, so it saves its library, and waits up to a minute for it to exit.
  It never sends Music a signal: a hard kill risks the library file, which
  Music has [already once failed to save](#constraints). If Music is still
  running after the wait, a prompt nobody can see may be holding it, so
  Radio leaves it, logs that, and doesn't try again for 24 hours. A restart
  that fails any other way waits 24 hours too.
- **Reopen once LaunchServices lets go:** the first live restart, at
  5:42 PM PST on 2026-12-06, quit Music, but `open` failed with error -600.
  LaunchServices still listed the old Music for about 0.1 seconds after its
  process exited, so `open` sent that process a reopen event. The run's
  sync reopened Music about half a second later, but Radio had already
  counted the restart as failed. So, within the quit's one-minute
  deadline, Radio also waits until `lsappinfo` no longer lists Music before
  running `open`. It retries `open` a few times, half a second apart, while
  it answers -600, and counts the restart as done when a Music that
  something outside Radio opened is running even though `open` failed.
- **When:** before the run's first edit, so the previous run's playlist
  edits have had 15 minutes to upload, since Music.app
  [uploads its whole copy of a playlist it changed](#constraints). Songs
  that haven't reached Music after the restart wait for the library as they
  do now. The restart holds the sync lock, so it can't quit Music during a
  manual sync.
- **Scope:** a Radio that isn't signed in to Apple Music leaves Music alone,
  so a run from a development checkout's scratch home never touches the
  live Music.app.

The tradeoffs:

- Music can stay over 4 GB while it plays; Radio waits until it stops or
  stays paused.
- It treats the symptom. The logged footprints showed that Music grows with
  each of Radio's playlist changes, by the size of the playlist it changed
  ([constraints](#constraints)), so Radio also
  [keeps one entry per track](#keep-one-entry-per-track-in-each-playlist).

### Keep one entry per track in each playlist

Adopted 2026-12-13 for jubishop/radio#10, whose decisions call for changing
the scripting behind a meaningful share of Music's growth. Music.app
[keeps copies of a playlist's entries](#constraints) each time it deletes
any of them, and copies of two songs had swollen "Radio" to 16,515 entries,
so changes to it made up 85% of Music's footprint 30 hours after a restart:

- **Check:** before a sync edits a playlist, Music.app lists the database
  ID of each of its entries. That took about a third of a second for
  16,515, and only the first read of a playlist added to Music's footprint,
  under 7 MB.
- **Fix:** for each track listed more than once, up to 100 a sync, Music.app
  deletes all of its entries and adds its library track back, the way
  placing moves a song, since script positions follow the playlist's view
  sort and can't pick out the extra entries. The run log's `Sync:` line
  counts them, such as `Radio: removed duplicates 16414`.
- **Scope:** any repeated track keeps one entry, whether Radio placed it or
  not, and an entry Radio doesn't hold stays, as a song added by hand
  would.

The tradeoffs:

- A repeated song moves to the end of the playlist until Radio places it
  again. Radio placed neither of the two repeated on 2026-12-13; it
  [now finds](#take-apples-new-title-when-musicapp-cant-find-a-song) the
  one Apple renamed.
- Radio can't stop whatever copies the entries, only clear the copies at
  its next sync, at a cost of two changes per repeated track.

Removing the copies was expected to cut Music's growth from about 2.8 GB to
about 0.5 GB a day, with "Radio Archive"'s changes, about 0.3 GB a day at
1,758 entries, the largest share until
[deleting a playlist's entries at once](#delete-a-playlists-entries-at-once)
cut them, as it did 5 hours 20 minutes later. jubishop/radio#13 measured
both together, over a week without a restart: from the first sync that
removed the copies, at 9:59 AM PST on 2026-12-13, to 9:09 AM on
2026-12-20, Music grew from 262 MB to 611 MB in 651 runs, 0.05 GB a day,
and a line fitted to those runs rises 0.03 GB a day, against 2.7 to 3.0 GB
a day before. At that rate, it would pass 4 GB in over three months. The
archive's two copies in each sync that moved its songs come to about
20 MB a day of it, so the 0.35 GB a day that changes didn't explain is
gone too. That first sync removed 16,414 entries, no later one removed
any, and on 2026-12-20 "Radio" held 101 entries, each a different track:
Radio's 100 and blink-182's "ONE MORE TIME", which Radio doesn't hold.

### Take Apple's new title when Music.app can't find a song

Adopted 2026-12-13 for jubishop/radio#15, which asks Radio to place, move,
and drop a song whose library track's title no longer matches what Radio
stored. Music.app [finds a song only by title and artist](#constraints),
and [Apple renamed one](#constraints) after Radio matched it, so it stayed
out of "Radio" and "Radio (Unplayed)", and Radio forgot its entry in
"Radio" when it fell out, leaving it there:

- **Check:** when Music.app can't find a song to place, move, drop, or
  comment, Radio asks Apple's API for the song's current title, artist, and
  album, once a sync for each song. If Apple changed them, Radio records
  them for every match of that catalog song and asks Music.app again with
  them. The run log's `Sync:` line counts the renamed songs, such as
  `updated 1 song Apple renamed`.
- **Forgetting:** an entry to drop that Music.app can't find by Radio's
  title and artist or by Apple's current ones was removed by hand as far as
  Radio can tell, so Radio forgets it, as it did before. Music.app's
  scripting can find an entry only by title and artist, so keeping it would
  retry every sync with nothing new to try, and since a playlist's drops
  stop at an entry Music.app can't remove, it would stop every later drop
  there. A song removed by hand is placed again on its next play. When
  Apple's API fails, the sync stops and the entry stays tracked for the
  next one.

The tradeoffs:

- A song whose library track has another title than Apple's catalog for
  another reason, such as one renamed by hand in Music, still can't be
  found. The run log counts it as waiting for the library, and Radio
  forgets its entry when dropping it.
- A song waiting for its library track to reach the Mac is a miss too, so
  it costs one more API request a sync while it waits.

### Delete a playlist's entries at once

Adopted 2026-12-13 for jubishop/radio#14, whose first step was fewer Apple
Events per playlist. Music.app [keeps two copies](#constraints) of a
playlist's entries each time it deletes any, so each song "Radio Archive"
moved to its end kept two, 112 KB each at 1,758 songs. That came to about
31 copies a run and 0.3 GB a day, growing with the archive to about 1.6 GB
a day at 10,000 songs:

- **Update:** each sync, one script drops a playlist's songs and places its
  new and re-played ones: it finds each song as placing or dropping it alone
  would, deletes every entry of all their tracks in one delete, then adds
  the tracks to place at the end in play order. A playlist then keeps two
  copies a sync rather than two for each song it drops or moves.
- **Songs it can't find:** the update stops at the first song Music.app
  can't find by the title and artist Radio stored, leaving the later ones as
  they were. Radio handles that song alone, as before: it asks Apple for a
  new title, and a song whose library track hasn't reached the Mac holds
  back the songs played after it. The next update takes the rest. A song to
  drop that Music.app can't find stops the placing too, so drops still
  finish first.
- **Size:** one update names at most 100 songs, so its delete names at
  most 100 tracks.

A scratch playlist of about 4,400 entries in the live library, which the
user allowed for this, showed the rule above. Its copies took about 240 KB,
a size none of Radio's playlists has, and `heap` counted blocks of that size
before and after each step while Radio's sync lock held its syncs back:

- Thirty adds, each its own Apple Event, kept no copy, and neither did a
  delete that matched no entry.
- One delete kept two copies, whether it removed 1, 15, 30, 100, or 200
  entries, chosen by position, by track, or by entry. Deleting 200 took
  0.36 seconds.
- Ten moves the old way, each a delete and an add, kept 20.
- The update script dropped 5 songs and placed 15, 10 moves among 5 adds, in
  1.5 seconds. It kept two copies and left the 15 at the end in play order,
  once each.

Radio's own runs kept two copies a sync too. After `bin/deploy` installed
the update at 3:19 PM on 2026-12-13, `heap` counted Music's blocks of 96
and 112 KB that evening, before and after each of six runs that moved 3 to
24 songs to the end of "Radio Archive", which held 1,758 entries at first:

- Each run kept two copies, where the old way kept about 31 a run, and
  their sizes fit the archive's entries from before its delete and after
  it. At about 56 bytes an entry, 96 KB holds up to 1,755 entries: the five
  runs that moved 4 to 24 songs each added one block of 112 KB and one of
  96 KB, and the one that moved 3 of 1,762, leaving 1,759, added two of
  112 KB.
- Three runs had songs waiting for the library, which hold back the songs
  played after them, and two of them also added songs to the archive.
  Each kept two copies.
- Neither count changed between runs.

The rejected alternatives:

- One `duplicate` for all the songs to place, as the issue first proposed:
  Music.app's scripting refuses a list of tracks, and one `duplicate` of the
  tracks a condition matches adds them in library order, not play order.
  Adds keep no copies anyway.
- Adding each song first and then deleting its earlier entries by their
  entry IDs, which needs no update script: within 30 seconds of an edit,
  Music.app swapped the IDs of a track's two entries, probably as it synced
  the playlist with iCloud, so the delete took the new entry and undid the
  move.
- Moving a re-played song to the end of "Radio Archive" at most once a day,
  the user's choice if fewer Apple Events didn't cut the copies: it cuts
  about 72% where this cuts about 94%, and leaves the archive in play order
  only to within a day.

The tradeoffs:

- A song Music.app can't find splits that sync's update in two, and a song
  Apple renamed that Music.app then moves or drops alone costs a delete of
  its own.
- Taking songs out for review and dropping rejected matches still delete one
  song at a time, since they're rare.

### Support many stations

Accepted 2026-10-13. Radio polls Alt 102.1 (WRXL, Richmond) now, and the user
asked for the design to allow more stations later. At first each station had
its own playlist, named after the station, until a
[later decision](#funnel-every-station-into-one-playlist-named-radio) the same
day put every station's songs in one playlist.

- Stations are stored data, not code. `radio station add <audacy-slug>` reads
  the station's Audacy page for its feed ID (`window.STATION_ROC_ID`) and its
  name. Each run polls every station.
- Plays and feed-failure alerts are tracked per station. Apple Music matches
  are cached across stations, so a song that two stations play is searched
  only once.
- The Audacy feed reader sits behind a small source interface, so a station
  from another network can get its own reader later. An iHeartRadio reader
  came [next](#read-iheartradio-stations-starting-with-hits-1061).

### Read iHeartRadio stations, starting with Hits 106.1

Accepted 2026-10-13. The user asked to add 106.1 in Seattle. That station is
Hits 106.1 (KBKS-FM), which iHeartMedia owns and Audacy doesn't carry, so
Radio gained a second reader, for iHeartRadio's public
[track history](iheart-track-history.md). An iHeartRadio station's songs go
into the same two playlists as every other station's.

### Read Hubbard Radio stations, starting with MOViN 92.5

Accepted 2026-10-15. The user asked to add 92.5 in Seattle. That station is
MOViN 92.5 (KQMV), which Hubbard Broadcasting owns and neither Audacy nor
iHeartRadio carries, so Radio gained a third reader, for the public
[cue history](hubbard-listen-live-cues.md) behind Hubbard Radio's listen-live
player. Its songs go into the same two playlists as every other station's.

### Funnel every station into one playlist named "Radio"

Accepted 2026-10-13. This replaces the per-station playlists in the decision
above. The user asked to rename the playlist to something like "Radio" so
that every station feeds a single playlist. Radio creates the playlist on its
first sync and then tracks it by its ID. The playlist holds
each song once, however many stations play it, ordered by the song's most
recent play on any station.

### Keep only the 100 most recently played songs

Accepted 2026-10-13. This replaces the ever-growing playlist in the decisions
above. The user asked to limit the playlist to 100 songs and drop the oldest
when a new one arrives, so that shuffling it plays songs the stations played
recently. The oldest song is the one least recently played on any station,
so a re-played song stays. Radio drops songs through Music.app, the same way
it moves them, and a dropped song returns when a station plays it again.
Dropped songs stay in the library. For one afternoon on 2026-10-20,
[the song the user played most](#push-the-song-you-played-most-out-of-radio)
left first, until that rule
[moved to "Radio (New)"](#split-off-radio-new-for-songs-the-user-hasnt-played-much).

### Push the song you played most out of "Radio"

Accepted 2026-10-20. This changes which song leaves "Radio" in the decision
above. [Later that day](#split-off-radio-new-for-songs-the-user-hasnt-played-much),
the rule moved to "Radio (New)", and "Radio" went back to the most recently
played songs. The user asked Radio to read how often they had played each song in
Music, and for a new song to push out the one they had played most, the
oldest among ties. Asked about the details, the user chose:

- **Only "Radio".** "Radio Archive" still drops the least recently played
  song, so it stays a record of what the stations played.
- **Lifetime plays and skips.** The count is Music's Plays plus Skips,
  summed over every library track with the song's title and artist, such as
  its clean and explicit copies. Apple doesn't document either column. In
  community testing (checked 2026-10-20), a play counts when a song plays to
  the end, and a skip when it's skipped about 2 to 20 seconds in. The user
  chose to count skips as plays.
- **Ties go to the least recently played** on any station, the old rule.
  While no song in "Radio" has plays or skips, it works as before.
- **Every song entering "Radio" competes.** A new song, one already in the
  library, and a dropped song a station plays again all get in only if a
  song in "Radio" has more plays and skips, and that song leaves. Otherwise
  the song goes only to the archive. This keeps a song from bouncing in and
  out on each sync.
- **The playlist pages show it.** Both list each song's plays and skips, and
  the "Radio" page marks the song that leaves next.

Each sync reads every library track's plays and skips from Music.app in one
script, about a second for the 4,278 tracks on 2026-10-20. Radio remembers
the songs it chose for "Radio", and the latest play at which each other song
left or stayed out. A song contends again only when a station plays it
again, so playing the songs in "Radio" never brings a dropped one back.
Songs contend in play order. The first sync after the upgrade chooses the
songs "Radio" already holds, so nothing changes until a new song arrives. A
rehearsal on a copy of the live database on 2026-10-20 chose the same 100
songs, and "Espresso" (35 plays, 4 skips) would have left first.

The tradeoffs:

- Plays on other devices count once Music on the primary Mac has them through
  Sync Library.
- Titles match as placing does, so another song with the same title and
  artist adds its plays.
- A song the user played a lot may never return while every song in
  "Radio" has fewer plays.
- When Music.app can't be read, the sync skips Music.app, as for any
  failure, and choices use the counts last read.

### Split off "Radio (New)" for songs the user hasn't played much

Accepted 2026-10-20. This replaces the playlist that the
[decision above](#push-the-song-you-played-most-out-of-radio) changed. The
user asked for three playlists:

- **"Radio"** keeps the 100 most recently played songs and drops the least
  recently played, as it did before that decision.
- **"Radio (New)"** keeps 100 songs by the rules in that decision, so it
  holds songs the user hasn't already heard much.
- **"Radio Archive"** doesn't change.

The user chose the recommendation to keep their Music playlist "Radio",
whose name carries any pin, download, or place in the sidebar. It went back
to the most recently played songs, which returned the few songs the new rule
had pushed out that afternoon. "Radio (New)" is a new playlist that
Music.app makes on the next sync and fills with the songs Radio had chosen
for "Radio", one Music.app call per song. Its page, `/playlists/new`, marks
the song that leaves next, and the dashboard links to it beside the other
two. The dashboard's "in Radio" badges and "Just added to Radio" lists
still follow "Radio". "Radio" and "Radio (New)" each keep 100 songs. On
2026-10-22 this playlist
[became "Radio (Unplayed)"](#add-radio-new-for-the-newest-releases), and a
new "Radio (New)" took its name.

### Add "Radio (New)" for the newest releases

Accepted 2026-10-22. The user asked to rename "Radio (New)" to
"Radio (Unplayed)" and to give the name to a new playlist of 100 songs, in
which a new song pushes out the one with the oldest release date. The
playlists are now:

- **"Radio"** keeps the 100 most recently played songs.
- **"Radio (New)"** keeps the 100 newest releases the stations played.
- **"Radio (Unplayed)"** is the playlist the
  [decision above](#split-off-radio-new-for-songs-the-user-hasnt-played-much)
  added, renamed, with the same rules.
- **"Radio Archive"** doesn't change.

A song's release date is the `releaseDate` the Apple Music API gives its
catalog song, such as `2026-10-02`, or a year alone when that's all Apple
knows. A song keeps its original date on reissues and compilations: checked
on 2026-10-22 through the public iTunes Search API, "Mr. Brightside" is
2003 on *Hot Fuss*, *Direct Hits*, and *Rebel Diamonds*, and "Smells Like
Teen Spirit" is 1991 on the 30th-anniversary *Nevermind*. A live recording
has its own date, but Radio avoids matching those. Radio looks up each
matched song's date once, and records none when Apple has none.

Asked whether a song should also leave once the stations stop playing it,
the user chose the recommendation that it shouldn't, so the playlist holds
the 100 newest releases any station has played. A new song older than every
song there stays out, and a song that leaves can't come back, since only a
newer release can get in. The first sync fills it from every logged play.
The user accepted these defaults without asking for changes:

- **A song with no date leaves first,** and a year alone counts as earlier
  than every day of that year.
- **Ties go to the least recently played** on any station, as in the other
  playlists.
- **It's in play order,** ending with the most recent play, like the other
  playlists. Music.app can only append songs, so keeping release order would
  move every newer song whenever an older one arrived. Music's Year column
  sorts it by release.

Music.app renames the old playlist through its persistent ID on the first
sync after the upgrade, so it keeps its songs, pins, and downloads, and
nothing else touches Music.app until that works. Otherwise Music.app would
find that playlist by name for the new "Radio (New)". Its page moved to
`/playlists/unplayed`, and `/playlists/new` lists the new playlist with each
song's release date and marks the song that leaves next.

A preview on 2026-10-22, against a copy of the live database with dates from
the iTunes Search API, found a date for all 823 matched songs. The 100
newest were all released in 2026, from "Black Stars" by The Hunger Games &
The Smashing Pumpkins (2026-10-16) to "Fabulous" by MEEK (2026-01-30), which
would leave first.

### Let favorites and Suggest Less leave "Radio (Unplayed)" first

Accepted 2026-10-29. This changes which song leaves "Radio (Unplayed)"
first, under the rules [above](#push-the-song-you-played-most-out-of-radio).
The user asked whether every song they play counts as a play or a skip. It
doesn't: Music.app counts a play when a song plays to the end and a skip when
it's skipped about 2 to 20 seconds in, so a song left after that counts as
neither, and Radio read only those two counts. The user listens on the
primary Mac and on other devices, including CarPlay, and chose:

- **Favorites and Suggest Less leave first.** A song favorited or marked
  Suggest Less in Music leaves before every other song, whatever its plays
  and skips. Among the rest, the song with the most plays and skips, summed,
  leaves first, then the one the stations played longest ago, as before.
  CarPlay has a Suggest Less button, and Siri's "I don't like this song" and
  "Favorite this song" work there too. Both marks reach Music.app on the
  primary Mac through Sync Library: on 2026-10-29 it held 474 favorites, and a
  Suggest Less the user set on their iPhone arrived within a minute.
- **Earlier favorites count.** On 2026-10-29, 101 of Radio's 981 songs were
  favorited, 6 of them in "Radio (Unplayed)" with no plays or skips. The user
  chose to count them, so those 6 leave at the next syncs and the rest stay
  out. The stations play about 500 songs a day, so a song first in line
  leaves at the next sync.
- **Only "Radio (Unplayed)".** "Radio" and "Radio (New)" ignore both marks,
  so a Suggest Less song can still play there, and "Radio Archive" stays a
  record of what the stations played. The user chose to keep the change to
  the playlist they asked about.

A song left after about 20 seconds without a mark still counts as nothing.

Ruled out on 2026-10-29:

- **Timing playback on the primary Mac.** Music.app announces each play,
  pause, and track change to other processes, so a third LaunchAgent could time
  each song there and count one left partway through. The user chose not to
  take on that complexity, since marks cover the gap on every device.
- **Apple Music's listening history.** The API's recently played tracks have
  no play times and list a song once however often it repeats. Developers on
  Apple's forums report that since about 2026-08-05 it omits songs in the
  library, and every song in "Radio (Unplayed)" is in the library.
- **An iPhone app watching playback.** iOS suspends background apps, so it
  would miss plays unless the app stayed open.

### Add a larger "Radio Archive" playlist

Accepted 2026-10-13. The user asked for a second playlist, "Radio Archive",
that grows until it reaches Apple's size limit, until a
[later decision](#cap-radio-archive-at-10000-songs) the same day capped it.
It holds each song once, and a re-played song moves to its end, as in
"Radio". Radio syncs "Radio" first, so trouble in the archive can't stop it
from updating.

The user also considered removing the cap from "Radio" and building a smart
playlist of its 100 most recently added songs, and chose the archive instead.
A smart playlist's "most recently added" uses the date a song entered the
library, according to user reports; no Apple documentation was found
(searched 2026-10-13). Moving a re-played song wouldn't change that date, and
a song already in the library before Radio added it would never count as
recent.

### Cap "Radio Archive" at 10,000 songs

Accepted 2026-10-13. This replaces the archive's growth to Apple's limit.
After learning that the library held 3,787 of its 100,000 songs, the user
asked to cap the archive at 10,000. It drops its least recently played songs
the same way "Radio" does.

### Change the playlists only through Music.app

Accepted 2026-10-13. This replaces adding songs through the web API in the
decisions above. Music.app
[overwrites a playlist it edits](#constraints), which had wiped out most of
the songs the API added. The user accepted the recommendation to make
Music.app the only thing that changes the playlists:

- The web API asks Apple to add each new song to the library
  (`POST /v1/me/library?ids[songs]=…`, which answers 202 Accepted).
- Once the song's library track reaches the Mac, Music.app puts it at the end
  of the playlist, the same way it moves a re-played song. Music.app finds
  the track by title and artist, preferring the matched album.
- Songs are placed in play order. A song whose track hasn't reached the Mac
  holds back the songs played after it for up to an hour, and then they go
  ahead without it.
- Music.app also makes the playlists. If Radio's playlist is gone, Music.app
  makes a new one, and the next sync fills it in play order.
- Upgrading to this release places every entry again, in play order, which
  restores the songs that were wiped out.

The tradeoffs:

- A new song usually appears one sync later, about 15 minutes, while its
  library track reaches the Mac.
- Nothing changes while Music.app isn't working.
- Music.app can pick another version of a song with the same title, artist,
  and album, such as the clean one.

The rejected alternatives were to keep adding through the API and re-add
lost songs, which Music.app's next upload would wipe out again, and to avoid
Music.app edits just after API adds, which still races because Music.app
uploads at times Radio can't see.

### Give each title and artist one match

Accepted 2026-10-25. Music.app
[finds a song only by title and artist](#constraints), so Radio counted
songs its playlists didn't hold. The user asked to fix it. When a song
matches a catalog song with the title and artist of an earlier match,
ignoring case, it takes the earlier match's catalog song instead, whether
matching, Jev, or the user chose it. Its plays then count toward that song,
and it shares that song's entry, comment, and release date.

Upgrading merges the four pairs matched before this, each into its earlier
match. Each playlist's entry keeps the earlier of the two times it was added
and the later of the two placings, which is where Music.app's one entry
sits, so nothing moves. A rehearsal on a copy of the live database on
2026-10-25 left "Radio Archive" at 836 songs, the count in Music, and no
merged song due to move.

The tradeoff is that a song the user matched by hand to one release can
show another release with the same title and artist. Music.app plays one
track for both anyway.

### Prefer explicit versions

Accepted 2026-10-13. When Apple Music has both explicit and clean versions of
a song, Radio adds the explicit one, and uses the clean one only when no
explicit version exists. The user accepted the recommendation, whose reason
was that the album version is usually the explicit one, even though the
station plays clean edits.

### Match strictly and hold back uncertain songs for review

Accepted 2026-10-13. Radio adds a song automatically only when its normalized
artist and title both match an Apple Music catalog song. Normalization ignores
a leading "The", treats "&" and "and" alike, and handles featured artists and
"A / B" credits. Live, Acoustic, Remix, and Karaoke versions are avoided unless
the station played one. Any other song is held back for review on the
[review page](#review-held-back-songs-on-a-home-network-web-page). The page
lists each held-back song with its station, play count, last play time, and
Apple Music's top three candidates with links. From the page you can pick a
candidate, paste any Apple Music song link, or ignore the song for good. A
choice is remembered for that song across every station. A song Apple Music
has nothing for is [ignored](#ignore-songs-apple-music-doesnt-have) instead.

The user chose strict matching because the API can't remove a wrong track,
so a bad match would stay in the playlist until it's deleted by hand in Music.

On 2026-10-15 the user approved fixing gaps that held back songs Apple Music
credits differently. The artists now match when either credit's
lead artist appears anywhere in the other, so "21 Savage, Metro Boomin, The
Weeknd" matches "Metro Boomin, The Weeknd & 21 Savage". Matching also splits
"BEYONCE/JAY-Z" and "Usher f/ Pitbull" into two artists, and ignores a
featured credit at the end of a title, as in "Rein Me In Ft. Olivia Dean".
Song identity doesn't split or drop these, because doing so would also split
names like "HUNTR/X" and change the keys of logged songs. Each sync now
rechecks held songs against their stored candidates as well. Replayed against
the live database that day, the fix rejected none of the 539 automatic
matches, cleared five of the nine held songs, and would have matched four of
the 15 earlier manual picks.

### Ignore songs Apple Music doesn't have

Accepted 2026-12-26. The user asked Radio to ignore a song, without telling
them, when nothing in Apple Music matches it at all, like the
"2026-12-23 19:43:06 – Mu4c005" they had just dismissed. Radio ignores a song
only when its search returns no songs. One with candidates still goes to Jev
and then to review, however low Jev scores them, because the user had matched
songs Jev scored as low as 0.02.

An empty search doesn't prove that Apple lacks the song. By that day, 31
searches had found nothing, and the user had matched 3 of those songs by link.
Repeating the 31 searches showed two causes, and Radio handles both:

- **The credit differs.** Apple finds nothing for "Sera Cahoon And Tomo
  Nakayama Crows", since it spells the first name "Cahoone", but finds the
  song for "Sera Cahoon Crows". So before ignoring a song, Radio searches once
  more with the lead artist alone, leaving out featured credits and notes in
  parentheses, even ones the station cut off. That found something for all 3 songs the user matched,
  and the right song for 4 of the 28 they had ignored.
- **Apple finds it later.** The same search now finds 6 more of those 28.
  So when a song Radio ignored plays again, Radio searches again. One that
  never plays again stays ignored even if Apple adds it.

The review page and `radio reviewed` list these songs among past decisions, so
one can be undone, but they never count as waiting for review. A song the user
ignored stays ignored however often it plays.

### Let Jev resolve held-back songs

Accepted 2026-10-15. Each sync asks TypeSafe's Jev about every
held song it hasn't judged, with one Choice question: which of these
recordings did the station play, or none of them? Held songs now keep the
top ten Apple Music candidates instead of three. The review page shows three
and folds the rest away.

Before asking, Radio collapses copies of one recording into a single option,
since search results often list a recording on its album, its single, and
compilations. Copies share an ISRC, or have the same title and artist with
lengths within three seconds, which also pairs a clean edit, whose ISRC
differs, with its explicit original. A live or remixed copy must match the
full title too, so a live take and a remix stay apart.

- **Probability 0.6 or higher:** Radio adds that recording, as matched by
  Jev, using its explicit copy, or else its first in Apple's search order,
  which is usually the original release.
- **Below 0.6, or "none":** the song waits for review as before.

Jev judges each held song once per model. Radio learns which model answered
from each answer, and when that changes, it asks about every held song judged
by an older model once more, leaving out songs the user sent back. So held
songs meet a new model after the next song is held. The user agreed to this
on 2026-10-15, since Radio follows the newest model and a newer one may be
sure where an older one wasn't. Songs held before candidates had ISRCs and
lengths were searched and judged again once, on upgrading to schema 9, at
the user's request the same day. When a request fails, the song waits for the
next sync and the dashboard shows the error. Without `JEV_API_KEY` in the env
file, Radio doesn't ask Jev.

After seeing the [evaluation](jev-matching-evaluation.md), the user chose the
newest model, jev-1.14.0, with the 0.9 bar, then set the suggestion bar to
0.6. Radio first asked one yes/no question per candidate, the design that
scored best before copies were collapsed. Its first live pick, Usher's "DJ Got
Us Fallin' In Love", went to a trimmed copy on a compilation instead of the
EP, because copies of one recording scored about the same. The user preferred
a Choice question, which fits picking one recording, and asked to give Jev
only the options it needs. With copies collapsed, the Choice question added
80 of 102 right recordings at the 0.9 bar against 86 for the yes/no design,
added no wrong song or trap in either, and used about a third of the tokens.
The user chose it on 2026-10-15.

Changed 2026-11-21. The user asked for Jev's suggestions to apply on their
own, so the daily reminder covers only songs Jev can't place. Radio now adds
what it once suggested, from 0.6 up to 0.9, and no longer suggests. The live
record supported it: the user had matched all 11 songs Jev suggested by then
to Jev's recording, one to another copy of it on the original album. The
tradeoff is the evaluation's: on jev-1.14.0 the highest wrong option in a
trap case scored 0.66, so Radio can now add a song when no candidate is
right, and it announces no addition. The review page lists each one with an
undo.

The user also asked Radio to always use the newest model instead of a pinned
version, so Radio sends `jev-preview`, TypeSafe's alias for its newest
release, official or preview. `jev-latest`, the newest official release, was
jev-1.13.0 then. The tradeoff is that scores can shift when the alias moves,
with no change to Radio, while the bars were measured on jev-1.14.0. Radio
records the model that answered with each verdict, and the review page shows
it.

Strict matching was chosen because a wrong track couldn't be removed. Radio
now removes tracks through Music.app, and any Jev pick can be undone from the
review page.

### Review everything Jev or the user decided

Accepted 2026-10-15. The user asked the review page to show everything Jev or
they decided, so any of it can be undone, with what needs them at the top.
From top to bottom, the page lists songs needing review, then every song
Jev or the user matched, newest decision first. Songs the user ignored,
meaning never add and never ask again, are in that list too, so an ignore can
be undone without Terminal, and so are those
[Radio ignored](#ignore-songs-apple-music-doesnt-have). The user agreed to this the same day. Automatic
matches aren't listed, since there were 539 of them.

Undo puts a song back at the top of the page at once. When the song was
matched, the next sync removes its track from the playlists, unless another
matched song still uses it. Neither the matching rules nor Jev match a song
the user sent back, so it waits for the user. `radio reviewed` and
`radio undo` do the same in Terminal.

### Review held-back songs on a home-network web page

Accepted 2026-10-13. An always-running LaunchAgent serves the review page at
`http://jubi.local:8102`, and any device on the home network can open it. The
page has no login or secret token, because the user said the information
isn't sensitive, so anyone on the home network can match or ignore songs. The
user chose a web page over the recommended terminal-only review. Later the
same day, the user asked to keep terminal commands as well: `radio unmatched`,
`radio match`, and `radio ignore` do the same work as the page.

On 2026-10-15, before making the repository public, the user asked the server
to refuse a POST whose `Origin` header names another site. Without that check,
a page on any website could match or ignore songs, or post a sign-in token,
through the browser of someone on the home network. Clients that send no
`Origin`, such as curl, are still accepted.

The same day, the user asked to close DNS rebinding as well, where a site
points its own domain at the Mac so a browser treats the dashboard as that
site's own. Radio now serves only requests whose `Host` is a `.local` name,
`localhost`, or an IP address, which no outside site can claim. Any other
name gets a 403. [Tailscale names](#open-the-dashboard-over-tailscale) were
added later.

The macOS application firewall was off on 2026-10-13, and port 8102 was free.

### Open the dashboard over Tailscale

Accepted 2026-10-19. The user asked to open the dashboard from their phone
away from home, over Tailscale. Radio now also serves requests whose `Host`
ends in `.ts.net`. Only Tailscale assigns and resolves those names, so no
outside site can claim one for this Mac. A short MagicDNS name, such as
`http://primary-mac:8102`, still gets a 403, so use the full `.ts.net` name or
the Mac's Tailscale IP address. Chromium's HSTS preload list didn't include
`ts.net` on 2026-10-19, so browsers don't force those names to HTTPS.

The server also listens on IPv4 alone. On 2026-10-19, under macOS 27, a
Network framework listener that took both IPv4 and IPv6 never answered IPv4
connections that arrived over Tailscale, while an IPv4-only listener and a
plain BSD socket did. A client that tries IPv6 first, such as a browser
opening `localhost` or `jubi.local`, is refused at once and falls back to
IPv4.

Changed 2026-10-19. The user asked for alert links to use the Tailscale name,
kept in a file in the checkout that Git ignores. `bin/deploy` reads
`RADIO_DASHBOARD_URL` from the checkout's `.env` and sets it in both
LaunchAgents' environment. Without it, links fall back to
`http://jubi.local:8102`. The review email no longer says its link opens only
on the home network.

Changed 2026-12-08. The user asked for Apple Music sign-in to work over
Tailscale, after an expired sign-in alert sent them to `localhost` on the
primary Mac. The sign-in page and its token post now answer connections from
Tailscale addresses, 100.64.0.0/10 and fd7a:115c:a1e0::/48, as well as this
Mac. Tailscale encrypts that traffic and admits only the user's devices, so
the developer token still never crosses the home network unencrypted, and
other devices on the home network still get a 403. The check reads the
connection's source address, not `Host`, since any device can send a `.ts.net`
`Host`. When `RADIO_DASHBOARD_URL` is a `.ts.net` name, the sign-in alert, the
dashboard, and the CLI point at its `/auth`; otherwise they keep
`http://localhost:8102/auth` on the primary Mac. On 2026-12-08, iOS Safari in
the Simulator loaded the page over plain HTTP at the `.ts.net` name, MusicKit
started, and Apple's account sign-in opened; a full sign-in wasn't tried, as it
needs the user's Apple ID.

### Make the page a home-network activity dashboard

Accepted 2026-10-13. The user asked for a live site showing what has been
happening, and chose the recommended home-network dashboard over a public
site. The page at `http://jubi.local:8102` shows, for each station, the
current and recent plays and the songs its plays just added to the playlist.
It also
shows the review queue and health: last poll, last sync, and Apple Music
sign-in status. The page refreshes itself. Public hosting was deferred
because it would add a service to deploy, secure, and keep in sync.

### Color the dashboard by meaning

Accepted 2026-10-15. The user asked for green to mean all is well, red to
mean something needs them, and other colors for everything else, with more
variety than black, white, red, and green. Green marks a connected Apple
Music and an empty review queue. Red marks songs to review, failures, and
each song waiting on the review page. Links are blue, buttons are indigo,
Jev's picks are purple, playlist links and "in Radio" are teal, and "waiting
to sync" is amber.

Each station takes one of eight colors from its ID and keeps it on every
page, as a stripe on its dashboard card and as tags on the playlist pages.
Colors from a hash of the station's name would likely have given two of the
five stations the same color.

### Show each song's stations and latest play

Accepted 2026-10-13. The user asked for each song's stations and latest play
in its Music comment, and for a way to see them without opening Get Info on
each song. Music's playlists [can't show comments](#constraints), so the user
accepted both recommendations:

- **Comments:** each sync gives every song in the playlists a comment such
  as `📻 2026-10-13 15:14 · Alt 102.1 ×3, 107.7 The End`. It has the song's
  latest play on any station, in the Mac's time zone, then every station
  that played it, most recently first, each with how often it played the
  song when that's more than once. The time comes first, to the minute
  in 24-hour form, so sorting the Songs view by Comments puts Radio's songs
  in play order. Radio replaces only empty comments and its own, which start
  with 📻, so a comment someone writes stays. It remembers the comment it
  last gave each song and asks Music.app only when the song's plays change
  it. Songs already in the playlists get comments on the first sync after
  the upgrade.
- **Dashboard pages:** `/playlists/radio`, `/playlists/new` (added
  2026-10-20 and given to the newest releases on 2026-10-22),
  `/playlists/unplayed` (since 2026-10-22), and `/playlists/archive` list
  each playlist's songs, most recently played first, with each station's play
  count and, since 2026-10-20, the user's plays and skips. The dashboard's
  playlist counts link to them.

The tradeoffs:

- Each new or re-played song costs one more Music.app call per sync.
- A song dropped from both playlists keeps its last comment.
- Music.app finds the song's track the way placing does, so a comment can
  land on another version with the same title and artist.

Changed 2026-10-20. The user asked for each station's play count in the
comment, as the playlist pages show it, such as `Hits 106.1 ×12`. A station
that played the song once shows no count. Every comment changes, so the first
sync after the upgrade rewrites the comment of every song in the playlists,
one Music.app call per song. After that, a play changes the latest time
anyway, so the counts cost no extra calls.

### Show charts and stats from every logged play

Accepted 2026-10-20. Seeing how often the stations had played each playlist
song, the user asked to keep that table viewable on the dashboard, with a top
100 of current songs and the station that played each one last, and for more
to look at. Two pages, linked from the dashboard and each other, count every
logged play:

- **Charts:** `/charts` ranks the 100 songs played most in the last 7 days,
  each with the station that played it last and when, and then the 100
  played most since logging began, each with every station's play count.
- **Stats:** `/stats` covers the last 7 days. Each station gets a card with
  its plays a day, songs, plays per song, songs no other station played, and
  its top song with how often it came back. Then come the songs rising most
  in the last 2 days over the 2 before, the songs on the most stations, and
  the top artists.

Both count every song matched to one Apple Music song as that song, as the
playlist pages do, so differently credited plays add up. They leave out
ignored songs. The week is rolling, ending now. Plays a day count
only the part of the week since a station's first logged play, and at least
a day, so a station added this week isn't undercounted.

The tradeoffs:

- Each page view counts every logged play. That was about 9,300 plays on
  2026-10-20 and grows by about 1,300 a day, so the pages may need cached or
  stored totals in time.
- A station added within the last 4 days lifts its songs into "Rising",
  since nothing was logged for the 2 days before.

### Show release dates and how old each station's songs are

Accepted 2026-10-22. Once Radio kept each song's
[release date](#add-radio-new-for-the-newest-releases), the user asked to
see release dates on the dashboard and how old the songs each station plays
are, and invited ideas for more. Asked which extras to add, the user chose
all four offered: new releases, ages by hour, decades with deep cuts, and
shared songs.

- **Release dates:** song lists show each song's release year: the
  dashboard's recent plays and "Just added", the charts, the stats page,
  and the review page's candidates. Playlist pages show the full date.
- **Song ages:** each station's card on `/stats` gives its songs' average
  age and median release year this week, and the shares under a year old and
  10 or more years old, and names its oldest song. A song's age is the time
  from its release to the play. A year alone counts from that year's middle.
- **Decades:** a 100% bar for each station, and one for every station
  together, splits the week's plays by release decade. The first decade is
  open-ended, such as "Before 1990" in the 2020s.
- **Song age by hour:** a heatmap shows how much older or newer each
  station's songs ran in each hour of the day than its weekly average, in
  the Mac's time zone. An hour needs 10 plays.
- **New releases:** songs released in the last 60 days that any station
  played, newest first, with every station's plays and which station played
  each first. A first play counts only the stations Radio was logging on the
  release day, so a station added later can't be beaten to a song by one
  Radio was already logging. A table counts each station's new releases and
  firsts.
- **Deep cuts:** the 10 oldest songs the stations played this week.
- **Shared songs:** a grid of how many songs each pair of stations both
  played this week, with each station's own count on the diagonal.

The charts follow a data-visualization method that picks each form and color
by the data's job, and every chart's values are also in a table, with each
mark's value on hover or keyboard focus. Decades are ordered, so they take
one blue ramp, darker for older decades in light mode and lighter in dark
mode. The hours show polarity around each station's own average, so they
take a diverging scale, blue for newer and orange for older, with a neutral
gray within half a year and steps at 1.5, 3, and 5 years; orange rather than
red, so older songs don't read as bad. On 2026-10-22, half the station-hours
were within a year of their average and a few were more than 3 years off.
Shared songs are exact counts in a table, lightly shaded in one blue. The
decade ramp passed the palette validator's ordinal checks in both modes
against the dashboard's card colors. The heatmap's arms passed its checks
for one hue, monotone lightness, and visible steps. Their faintest steps sit
near the gray midpoint by design, so they don't meet the contrast floor for
ordinal marks.

The first week, from 2026-10-16, showed what the pages are for. The pop
stations, Hits 106.1 and MOViN 92.5, averaged 3 to 4 years per song. The
alternative stations, Alt 102.1, 107.7 The End, and DC101, averaged about
16, and about 60% of their plays were 10 or more years old. They also ran 3
to 5 years newer in the evening. Of the 42 songs released in the 60 days
before, Alt 102.1 played 7 of the 2026-10-16 releases first, between about
10 PM and 12:45 AM Eastern on Sunday, 2026-10-18.

The tradeoffs:

- "First" can't count songs released before Radio logged any of the
  stations, so it starts thin and fills in over time.
- Hours use the Mac's time zone, not each station's.

### Send a daily review reminder by Pushover and email

Accepted 2026-10-13. Once a week, Radio sends a Pushover message if songs were
held back since the last nudge. It says how many and links to
`http://jubi.local:8102`, and it sends nothing otherwise. This is in addition
to the failure alerts. The link opens only on the home network, which the user
accepted. The user accepted the recommendation, whose reason was that nobody
would otherwise remember to check.

Changed 2026-10-19. The user asked for an email that lists every song needing
review and links to the review page. They chose to keep it weekly rather than
daily, and to send it alongside the Pushover message rather than replace it.
Later that day, they asked for both to come daily instead.

- **When:** once a day, if any song is waiting for review, however long it has
  waited. Before, a song held more than a week earlier never came up again.
  Each day starts a whole number of days after the first check, so the
  reminder keeps its time of day: a late run, or a day without runs, doesn't
  make later reminders late. A reminder more than half a day late skips the
  next one, so two don't come close together. The days are counted in fixed
  24-hour steps, so the local time moves an hour when daylight saving time
  starts or ends.
- **What:** the push gives the count. The email, sent through Resend from
  `Radio <radio@jubishop.com>` to `EMAIL_TO`, lists each song with its plays,
  stations, and latest play. Both link to the review page
  at [`RADIO_DASHBOARD_URL`](#open-the-dashboard-over-tailscale).
- **Failures:** each service counts as done for the day once it accepts its
  message. A refused email is retried on the next run without repeating the
  push, and a service whose keys are missing is skipped without holding up
  the other. `RESEND_API_KEY` and `EMAIL_TO` stay in `~/.env`, since other
  home tools use them too.

### Run application checks locally, not in CI

Accepted 2026-10-13. GitHub Actions keeps running only the document and
foundation checks (`bin/check`) on Ubuntu. The Swift build and tests need
macOS frameworks, so `bin/check --full` runs locally on the Mac before each
merge, which the [check policy](foundation/engineering-policy.md#checks)
allows when there's no enforced CI gate. The user chose this over the
recommended macOS CI job, which would have cost 10× Actions minutes on this
private repository. The tradeoff is that nothing enforces the application
checks.

### Keep each log under 1 MB

Accepted 2026-10-29. The user asked for a bound on the logs in
`~/Library/Logs/Radio`, such as about 1 MB each plus one previous copy.
Nothing rotated them: on 2026-10-29 the `run` log was 677 KB after 16 days of
runs every 15 minutes, about 15 MB a year.

- **When:** each `radio run`, which launchd starts every 15 minutes, checks
  every `.log` file in the directory `bin/deploy` passes with `--logs`. A log
  of 1 MB or more is rotated, so a log passes the limit only by what's
  written before the next run.
- **How:** Radio copies the log to its name plus `.0`, replacing the previous
  copy, then empties it in place. launchd opens each agent's log for
  appending, and `radio serve` holds its log open as long as it runs, so a
  renamed log would keep growing under its new name; emptied in place, the
  next line lands at its start, with no gap of zero bytes. A line `serve`
  writes while the log is being copied can be lost, but it writes one line
  each time it starts. `newsyslog` would need a root-owned config in
  `/etc/newsyslog.d`.
- **Failures:** a run that can't rotate a log says so in its log and exits
  with status 1, but still polls and syncs.

## Accepted implementation defaults

Accepted 2026-10-13. The user approved these proposed defaults that day,
and approved the deploys of the single "Radio" playlist and "Radio Archive".

- **Upgrading to one playlist:** the web API can't rename a playlist or
  remove its entries, so the upgrade doesn't reuse a station's playlist. The
  first sync after it creates "Radio" with the 100 most recently played
  matched songs, in order of latest play. Each station's old playlist, such
  as "Alt 102.1", stops changing and stays in Music until it's deleted by
  hand.
- **Upgrading to the archive:** the first sync after the upgrade creates
  "Radio Archive" with every matched song, in order of latest play. "Radio"
  keeps its entries.
- **Dropping songs:** for each playlist, each sync first drops, through
  Music.app, every entry for a song it shouldn't hold, and then places new
  and re-played songs. "Radio (Unplayed)" holds the songs Radio chose for
  it, "Radio (New)" its limit of the newest releases, and "Radio" and the
  archive their limits of most recently played songs.
  An entry to drop that Music.app can't find, even by
  [Apple's current title and artist](#take-apples-new-title-when-musicapp-cant-find-a-song),
  was removed by hand, and Radio forgets it.
- **Station credit:** a song added to "Radio" is credited to the station
  whose play placed it, which is its latest play at that time. The
  dashboard lists each station's credited songs as "just added".
- **Placing in practice:** Music.app finds a playlist by its persistent ID,
  then by name, and makes one if neither finds it. It finds an entry by its
  catalog title and artist, or for a new song, a library track. It deletes
  every entry for that library track and adds the track back, which appends
  it. A song removed by hand is placed again on its next play. Radio asks
  Apple to add every song it's about to place to the library, unless it
  asked within the hour; adding a song that's already there changes
  nothing.

## Proposed implementation defaults

These are conventional choices proposed on 2026-10-13. The user hasn't
explicitly approved them.

- **Package layout:** a `RadioCore` library with the logic, a thin `radio`
  executable, and Swift Testing tests. Fakes sit at the HTTP boundary, and
  tests use a real SQLite database in a temporary directory.
- **Commands:**
  - `radio station add <slug> [--source audacy|iheart|hubbard]` and
    `radio station list`
  - `radio poll` and `radio sync`
  - `radio run`, which polls, syncs, and handles alerts and the daily review reminder
  - `radio serve`
  - `radio unmatched`, `radio match`, and `radio ignore`
  - `radio credentials`
  - `radio export`
  - `radio status`
- **Schedule:** the `run` LaunchAgent fires every 15 minutes, which leaves
  most of Audacy's four-hour window as slack. The `serve` LaunchAgent stays
  running. Both use `launchctl bootstrap` in the `gui/<uid>` domain, and
  `bin/deploy` builds a release binary into `~/.local/bin/radio` and loads
  both agents. Logs go to `~/Library/Logs/Radio`.
- **Data directory:** `RADIO_HOME` overrides
  `~/Library/Application Support/Radio`, so development checkouts never touch
  the live database.
- **iHeartRadio stations:** the slug is the station's site name, such as
  `hits1061seattle` for hits1061seattle.iheart.com, the way an Audacy slug is
  the station's audacy.com path. The site's HTML gives the stream ID, and the
  station API gives the name. Each poll reads the 100 latest plays, about
  eight hours, so a long outage loses fewer. The feed has no play ID, so a
  play's start time identifies it.
- **Hubbard Radio stations:** the slug is the station site's domain, such as
  `movin925.com`, and its player's host, `live.movin925.com`, is the feed ID.
  The player's settings give the name. Each poll reads the 100 latest cues,
  about seven hours, keeps only songs, and uses each cue's ID as its play ID.
- **Song identity:** a song is its normalized primary artist plus its title
  without parenthetical suffixes. The playlist holds an Apple Music catalog
  ID at most once.
- **Rule changes apply to old matches:** each sync rechecks automatic matches
  against the current rules. Any the rules now reject are removed through
  Music.app and matched again. On 2026-10-13 the first release was found to
  have accepted four DJ-mix versions ("(Mixed)" titles from "(DJ Mix)"
  albums). The updated matcher rejects these. Music.app replaced them in
  "Alt 102.1" on 2026-10-13, once its access was approved. Each sync also
  matches any held song whose stored candidates the current rules accept.
- **Apple sign-in:** the dashboard's `/auth` page runs MusicKit JS and
  answers only this Mac and [Tailscale](#open-the-dashboard-over-tailscale)
  devices, since it receives a developer token, which shouldn't travel over
  the home network unencrypted.
- **One sync at a time:** a sync takes an exclusive lock on `sync.lock` in the
  data directory, and a sync that finds it held skips with "Another sync is
  running." The lock was added on 2026-10-13, after overlapping syncs had
  duplicated playlists, and the API can't delete a playlist.
- **Alternate versions:** a catalog candidate is rejected when its title or
  album marks an alternate version, unless the played title does too, and a
  song with only rejected candidates is held for review. Title marks are live,
  acoustic, remix, mix, mixed, karaoke, instrumental, demo, unplugged, sped
  up, slowed, and a cappella, in parentheses, brackets, or after a dash.
  Album marks add "DJ Mix", "Mixed by", "Continuous Mix", tribute, and
  live-album phrases such as "(Live)".

## Open questions

- Whether songs Radio drops from "Radio" and "Radio Archive" should also
  leave the library. Radio keeps them there for now, and the user hasn't
  decided (2026-10-13).
