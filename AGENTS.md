# Project instructions

<!-- project-starter:begin -->
Project Starter manages this block; add project rules after it. Project rules
take precedence over this block and the foundation pages wherever they differ.

- Keep durable guidance and non-derivable context in [memory](memory/README.md),
  and designs, decisions, and research in [docs](docs/README.md). Before
  non-trivial work or writing memory, look up its topic with
  `bin/knowledge query "question" --no-rerank`, or an exact name with
  `bin/knowledge search "name"`, which finds only pages that hold every word.
  Then read results with `bin/knowledge get <path> -l 80`. Markdown sources are
  authoritative.
- If configured QMD fails, follow `~/AGENTS.md` for a failed knowledge search,
  repairing it as
  [search failures](docs/foundation/knowledge-search.md#search-failures)
  describes.
- Follow the [engineering policy](docs/foundation/engineering-policy.md):
  fewer dependencies, red-green tests for behavior changes, cohesive files and
  pages, checkout-isolated validation, and the latest stable toolchains.
- Run [checks](docs/foundation/engineering-policy.md#checks) by change:
  `bin/check --documents-only` for text, the relevant checks while editing
  code, and `bin/check --full` before merging or releasing production code
  unless an enforced CI gate runs it. Reuse passing results.
- Keep accepted decisions separate from proposals, and keep generated caches
  out of Git. Keep secrets out of public repositories only; a private one may
  commit them.
- Run `bin/setup` after cloning, `bin/doctor` to diagnose setup, and
  `bin/qmd-index` after uncommitted knowledge edits. Managed files listed in
  `.project-starter.json` change only through Project Starter or a recorded
  override with its reason.
<!-- project-starter:end -->

## Project

- Radio follows radio stations and builds Apple Music playlists from the
  songs they play. It is a dependency-free Swift package whose commands,
  versions, and deployment are in
  [development workflow](docs/development-workflow.md).
- Deliver each finished change without asking, production code included:
  once its checks pass, commit it straight to `main`, not through a pull
  request. Pushing deploys it, so rehearse a schema change first, as the
  [development workflow](docs/development-workflow.md#deployment) says. CI
  can't run the macOS-only `bin/check-application`, so production code always
  needs a local `bin/check --full`.
- Run the CLI from a checkout with `RADIO_HOME` set to a scratch directory and
  `RADIO_ENV_FILE=/dev/null`, so it never touches the live database or sends
  alerts.
