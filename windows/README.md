# Kotoba Windows Client

**[Kotoba 0.3.0 for Windows 11 x64](https://github.com/icytail176/Kotoba/releases/tag/v0.3.0)** · [Download the unsigned installer](https://github.com/icytail176/Kotoba/releases/download/v0.3.0/Kotoba-0.3.0-Windows-x64-setup.exe)

Launch **Kotoba** from the Start menu. 设置 → 关于 Kotoba shows Windows 0.3.0. The application identifier stays unchanged so existing profiles in `%APPDATA%\com.fumi.kotoba.windows.preview` remain accessible. Debug builds use the `development` subdirectory.

Before updating, export a Windows JSON backup, quit the app and copy the entire data directory to a safe location. Run the EXE and accept the default installation location. An older installation may have a separate shortcut. Open only **Kotoba** to avoid running two versions against the same profile. Setup may need internet access for [WebView2](https://v2.tauri.app/distribute/windows-installer/#webview2-installation-options). The bundled vocabulary works offline. Windows and macOS have separate backup formats. Use CSV to transfer vocabulary.

The [Windows release checks](https://github.com/icytail176/Kotoba/actions/runs/52093032730) verify the installed executable, window title in the launch log, Start menu shortcut and uninstall entry. The hosted smoke test recreates the W2 database from commit `40b9f6e` and tests migration, WebView2 startup, backup recovery, reinstall and uninstall on a disposable Windows runner. Windows 11 desktop interaction, display scaling and Microsoft IME still require hands-on checks.

The client uses Tauri 2, Svelte 5, TypeScript and Rust. SvelteKit uses the static adapter and Vite.

## Today's plan

On 今日学习, press Enter to follow the recommendation. A paused group takes priority, including one from another book. Otherwise Kotoba offers due reviews, then new words within today's goal. Press R for reviews, L for new words or Ctrl+F to search. The dashboard refreshes at the next timed learning step and at local midnight.

Use 调整学习计划 or 设置 to change the daily new-word goal (20 by default) and group sizes (10 new words, 20 reviews). These preferences apply to every book. Each book tracks its own progress. With 15 of 20 learned and no reviews due, the next group contains up to 5 words. After reaching the goal or turning it off, choose the number of new words each time. The choice leaves the defaults unchanged.

New words count distinct words first rated from the new state today. Reviews count formal ratings on previously studied words. Due counts words available now. Today's forecast also includes later timed steps. The streak spans all books and requires a rating today. Practice and retry rounds leave the counts unchanged.

## Resume a study session

Press Esc during study to pause. Closing the window also preserves the last committed step. Choose **继续学习** on 今日学习 to resume the same group, including card side, retry order, spelling questions, hints and submitted answers. Unsubmitted text and IME composition are never stored. Starting another group requires confirmation. Discarding a paused group keeps its committed ratings.

One group can be active per local database. Each rating updates the schedule, review log and position in one transaction. Resuming in another window invalidates older commands. A changed word, progress record or review log can invalidate the group after an edit or restore. The home screen offers to clear the invalid checkpoint.

## Mistake practice

On 今日学习, use 错词强化 for mistakes in the selected book today or over the last seven local calendar days. The study summary uses only the completed group's log IDs. On 学习统计, the 练习 button beside a frequently forgotten word uses that word's full history.

Choose a mixed set or focus on meaning, spelling or kana. Each group contains up to ten distinct words. An incorrect answer or a hint adds one automatic retry. At the end, choose to practice the remaining words again. Practice stays in memory and leaves the formal schedule, history, backup state and paused study group unchanged.

## Local automatic backups

Before upgrading from W2 or earlier, export a Windows backup, close the app and copy the data directory. W2 cannot open a schema 5 database. Windows v2 JSON still carries the schema 3 vocabulary and study entities. Paused groups stay on the device and are excluded from manual and automatic backups.

Automatic backups are enabled by default. Committed edits schedule a snapshot after 30 seconds of inactivity or 120 seconds of continuous changes. The pending state survives restarts. Import and restore commits exclude the backup worker. The app checks each candidate against the source snapshot before publishing it in `automatic-backups/index.json`. It keeps the latest verified copy for up to seven distinct local dates. Files saved separately are outside rotation. These are local, unencrypted JSON files limited to 256 MiB each.

In 设置 → 自动备份, choose a history entry to export or review. Select merge, skip existing, or overwrite and check the counts before confirming. If the local records change during preview, refresh the preview. Backup history and the on/off preference are local to the profile and are not imported.

## Product UI

The Simplified Chinese sidebar contains 今日学习、单词管理、词书、学习统计、五十音图、设置. The client supports flashcards, two spelling rounds, statistics, kana, CSV and local backups.

Browse all 10,609 built-in words or one of five JLPT books, 50 words per page. Search expression, reading or Chinese meaning through SQLite, with a 250 ms debounce and stale-response protection. Clearing search returns to initial browsing. Details show existing lexical content and optional examples, tags and permitted loanword sources. Chinese-origin source metadata remains stored but hidden in the UI, matching the current Mac presentation policy.

The native window starts at 1100 × 760, with a 720 × 560 minimum. Wide windows display list and detail together; narrow windows replace the list with detail. CSS semantic tokens follow the system light/dark preference, and system fonts provide Japanese fallback. Buttons support keyboard focus, Enter activation and Escape detail/back navigation.

## Development on macOS

Prerequisites: Node.js/npm, Rust/Cargo and Xcode command line tools. Node 26 is used by CI and the dependency-free frontend state tests.

```sh
cd windows
npm ci
npm run tauri dev
```

Running `tauri dev` on macOS verifies the shared application stack and macOS WebView layout. Physical Windows UI runtime remains **NOT TESTED**. Regular pushes to `feature/windows-0.3` run the native tests, compile with `--no-bundle` and check the embedded dictionary. A candidate commit starting with `[windows-rc] ` on that branch also runs the W1 comparison, builds NSIS and MSI installers and uploads the outputs after NSIS lifecycle checks pass. Signing is not configured. Releases are published separately.

To repeat the comparison, use a full checkout that includes W1 commit `81ec276`. Run `cargo test --locked` in `src-tauri` to populate the dependency cache, then run `python tools/compare-performance.py --output performance.json` in `windows`. The probe uses temporary copies of both source trees, full embedded dictionaries and 120,000 synthetic reviews. It measures data operations in optimized builds, excluding WebView startup, UI rendering and file dialogs. The Windows run records both JSON summaries in the workflow log.

## Validation

```sh
npm run check -- --fail-on-warnings
npm run test:ui
npm run build
python3 tools/vocabulary_manifest.py validate
python3 -m unittest discover -s tools -p 'test_*.py'
cd src-tauri
cargo fmt --check
cargo check --locked
cargo clippy --locked --all-targets -- -D warnings
cargo test --locked
```

Lockfiles retain reproducible dependency resolution. The Rust checkpoint integration test also uses Node to run the TypeScript controller against a temporary SQLite file. Generated output and local dependencies are ignored. Frontend state tests use Node's built-in test runner and TypeScript stripping, without an added test framework.

## Data and services

The Rust backend upgrades the local SQLite store to schema 5 in a transaction. Make a backup before using a test build. Earlier clients cannot open an upgraded store. The embedded dictionary is checked by identity on launch. Local edits are compared with the previous dictionary on a content upgrade. Confirmed deletions are tracked separately from missing rows. Older stores cannot distinguish previous deletions from accidental gaps.

Windows backup v2 includes built-in deletion markers. This client also accepts Windows v1 backups. Import and export share a 256 MiB backup limit. CSV files have a separate 64 MiB limit. A merge keeps locally deleted words and can restore edits onto a fresh install. A backup deletion cannot remove local edits, favorites, progress or history. Explicit overwrite can bring back a locally deleted word.

`src/lib/services/vocabulary.ts` centralizes typed IPC. Product-facing `browse_books`, `browse_words`, `browse_search` and `word_detail` use dedicated camelCase DTOs. IDs remain internal references for reads and are not displayed. Bounded list/search queries join book labels directly, with one count and one page query. Missing detail returns `null`; transient errors show safe Chinese messages and retry. Internal `database_info` diagnostics remain available but are absent from the product UI. Phase 3 database read methods and their contracts/tests remain intact.

Canonical identity is **READY** and Windows mapping is **IMPLEMENTED**; Mac mapping is **NOT IMPLEMENTED**. See [shared identity rules](../shared/vocabulary/README.md), [the data contract](docs/CROSS_PLATFORM_DATA_CONTRACT.md), [Phase 3 report](PHASE_3_REPORT.md) and [Phase 4 report](PHASE_4_REPORT.md).

Phase 5 supplies the pure scheduler and atomic review/mastery service. Phase 6 adds typed study IPC, native OS timezone providers, a session controller, separate L/new and R/review entry points, session-only reinforcement, two-stage spelling, favorite persistence, original-log enrichment and an exactly-once summary. Schema remains 2 and all earlier tests are retained. See [SRS parity](docs/SRS_PARITY_SPEC.md), [study parity](docs/STUDY_SESSION_PARITY_SPEC.md) and [Phase 6 report](PHASE_6_REPORT.md).

For mutation audits, development builds accept an explicit absolute `KOTOBA_TEST_APP_DATA` directory; release builds always use normal app data:

```sh
KOTOBA_TEST_APP_DATA=/private/tmp/kotoba-study-audit npm run tauri dev
```

See the [Phase 7 report](PHASE_7_REPORT.md) for the earlier Windows validation results. This client works offline and does not import Mac backup files.
