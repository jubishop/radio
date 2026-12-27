---
status: current
---

# Development workflow

This page records this project's own commands and integrations. Shared rules
are in the [foundation pages](foundation/README.md).

## Setup

```sh
bin/setup
bin/doctor
bin/check --full
```

Setup needs Git, Python 3, and QMD, plus direnv when the project has an
`.envrc`, and checks also need ShellCheck; see
[required tools](foundation/knowledge-search.md#required-tools).
Radio is a Swift package with no third-party dependencies, so it has no
`bin/setup-application`; SwiftPM builds it on first use.
Create `.envrc` only when the project needs environment settings, and review
it before running `direnv allow`; search does not need it.

## Checks

Follow the [check schedule](foundation/engineering-policy.md#checks).
`bin/check-application` builds the package and runs its Swift Testing suite:

```sh
bin/check-application   # swift build --build-tests && swift test
swift test --filter SyncTests   # one suite while iterating
```

It needs macOS, so CI runs only `bin/check`, and `bin/check --full` runs
locally before each merge. The decision is in
[Radio design](design.md#run-application-checks-locally-not-in-ci). Tests fake
the network at `HTTPClient` and use a real SQLite database in a temporary
directory, so they never touch the live database or Apple Music.

When running the CLI from a checkout, set `RADIO_HOME` to a scratch directory
and `RADIO_ENV_FILE=/dev/null` so it uses its own database and sends no
Pushover alerts or email:

```sh
RADIO_HOME=/tmp/radio-dev RADIO_ENV_FILE=/dev/null swift run radio poll
```

## Runtime and toolchain versions

Radio needs macOS 26 or later and Swift 6.2 or later, declared in
`Package.swift` (`swift-tools-version: 6.2`, `.macOS(.v26)`) and enforced by
`bin/check-application`. Use the latest stable Xcode. The foundation tools are
Git and Python 3.9 or later for `bin/setup`, plus ShellCheck for `bin/check`.
Follow the
[version policy](foundation/engineering-policy.md#runtime-and-toolchain-versions).

## Deployment

Radio runs on the primary Mac, `jubi.local`, which deploys `main` by itself
(the owner's decision, 2026-12-26). Within minutes of a push that changes a
path in [`.auto-deploy.json`](../.auto-deploy.json), which are `Package.swift`,
`Sources/`, and `bin/deploy`, the owner's `~/bin/auto-deploy` fast-forwards the
primary checkout, once that is clean and on `main`, and runs `bin/deploy`
there. That builds a release binary, installs it as `~/.local/bin/radio`, and
reloads both LaunchAgents. [Operations](operations.md) covers first-time setup
and day-to-day use.

Deploy a change you just pushed without waiting with `~/bin/auto-deploy radio`.
After three failures it alerts and gives up on that commit, until `--force` or
the next change. No commit needs a skip. Follow the
[deployment policy](foundation/engineering-policy.md#deployment-decisions).

Before pushing a schema change, rehearse it on a copy of the live database.
Copy `radio.sqlite` with SQLite's `.backup` command into an empty scratch
directory, then run a command from the new checkout, such as
`RADIO_HOME=<scratch> RADIO_ENV_FILE=/dev/null swift run radio status`, so the
copy is migrated. Check the result against the live data before pushing.
The schema 3 and 4 migrations were rehearsed this way on 2026-10-13,
schema 7 on 2026-10-15, and schemas 8 and 9 the same day.

## Project Starter

`.project-starter.json` records the installed Project Starter release and the
hashes of its managed files. Update them with Project Starter's `bin/sync`,
and record any intentional local change as an override with its reason.
