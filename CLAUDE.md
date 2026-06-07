# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project

Ruby CLI tool for downloading Google Photos and Google Drive files. Uses the Picker API for Photos (replaced the deprecated Library API) and the Drive API for Drive files. Features resumable downloads, SQLite-backed progress tracking, concurrent downloads, and automatic file organization.

RSpec test suite lives in `spec/`. Run with `bundle exec rspec`.

## Testing

```bash
bundle exec rspec                          # Run full suite (216 examples)
bundle exec rspec spec/state_spec.rb       # Run a single file
bundle exec rspec spec/state_spec.rb:42    # Run a single example by line number
```

Spec layout mirrors the lib/ tree under `spec/`. WebMock stubs all HTTP — no real network calls in tests.

Known behaviours documented by specs (not bugs to fix without care):
- `State#mark_pending` uses `INSERT OR REPLACE` but lacks a `UNIQUE` constraint on `(file_id, source)`, so it inserts a new row rather than resetting an existing one.
- `FileOrganizer#fallback_name` concatenates the counter suffix without a dot separator (e.g. `dup_1jpg` instead of `dup_1.jpg`).
- MIME extension regex patterns use substring matching (`/mov/`, `/avi/`, `/mkv/`), so generic types like `video/quicktime` map to `.bin`.

## Quick Start

```bash
bundle install                                                  # Install deps
./bin/degoog-auth                                               # Authenticate (saves token to ~/.google_downloader_token.json)
./bin/degoog-export-ids photos --output ids.txt                 # Select photos in browser picker, save IDs
./bin/degoog-download --ids-file ids.txt                        # Download (requires .session sidecar from export-ids)
```

## Commands

Each command is its own executable in `bin/`:

```
degoog-auth                                                     # OAuth 2.0 flow (local server on :9000)
degoog-list photos|drive                                        # List items (photos requires interactive picker)
degoog-export-ids photos|drive --output FILE                    # Export IDs to file
degoog-export-ids photos --keep-session --output FILE           # Keep session for repeated downloads
degoog-download [IDs]                                           # Download by ID(s), or with --ids-file
degoog-download --ids-file FILE [--force]                       # Download from IDs file; --force re-downloads done items
degoog-download                                                 # Download all pending/failed items in DB
degoog-download --force                                         # Re-download all items including already-done
degoog-fetch <id>                                               # Print metadata as JSON
degoog-status                                                   # Show DB summary (done/pending/failed/in_progress)
degoog-resume                                                   # View and reset stuck downloads (--force resets to pending)
degoog-verify-photos [filter] [--threshold N]                   # Check downloaded photos for non-originals; filter: MMYYYY, MMYYYY-MMYYYY, YYYY-MM-DD
```

All commands support `--help`.

## Architecture

```
bin/degoog-auth           # Entry point for OAuth authentication
bin/degoog-download       # Entry point for downloading photos/Drive files
bin/degoog-export-ids     # Entry point for exporting file IDs
bin/degoog-fetch          # Entry point for metadata lookup
bin/degoog-list           # Entry point for listing photos/Drive files
bin/degoog-resume         # Entry point for resuming stuck downloads
bin/degoog-status         # Entry point for download status summary
bin/degoog-verify-photos  # Entry point for verifying downloaded photos
bin/downloader            # Deprecated — prints redirect message
lib/downloader.rb         # Shared requires + legacy Downloader.run dispatcher
lib/downloader/cli.rb     # CLI.load_config helper used by all bin/degoog-* scripts
lib/config.rb           # YAML config with defaults (default.yml → config/local.yml override)
lib/state.rb            # SQLite3 database (WAL mode) — tracks download state, progress, retries
lib/downloader/api.rb   # API client — Picker API + Drive API, OAuth token refresh, scoped token files
lib/downloader/chunked_downloader.rb  # Resumable chunked HTTP downloader with progress bar
lib/downloader/file_organizer.rb      # Output path generation (date-based for Photos, flat for Drive)
lib/downloader/commands/
  auth.rb               # Local TCP server + OAuth redirect or manual code paste
  download.rb           # Multi-threaded parallel downloads (Concurrent::FixedThreadPool)
  export_ids.rb         # Picker session → IDs file + .session sidecar
  fetch.rb              # Metadata lookup
  list.rb               # Interactive picker or Drive listing
  resume.rb             # View/reset stuck downloads
  status.rb             # Summary from DB
  verify_photos.rb      # Scan downloaded_photos/ for non-originals (pure-Ruby JPEG/PNG header parsing)
```

## Critical: Picker Session Workflow (Google Photos)

Photos IDs are **only accessible while a Picker session is alive**. The flow is:

1. **`export-ids photos`** creates a Picker session, you select items, then saves:
   - `ids.txt` — the selected IDs
   - `ids.txt.session` — the session ID sidecar (**required** for download). When `--keep-session` is used, the content is prefixed `keep:<session_id>` so the download command knows to skip cleanup.

2. **`download --ids-file ids.txt`** reads the `.session` sidecar, bulk-loads all item metadata into `@photos_cache` via `list_picker_items`, then downloads concurrently. At completion it calls `cleanup_photos_session()` which **deletes the Google Picker session and the `.session` file** — unless the file contains the `keep:` prefix.

3. Without the `.session` file, `download --ids-file` cannot resolve Photos IDs — the Picker API and Drive API both fail for Photos IDs.

**Always use `--keep-session`** when you plan to re-run downloads from the same IDs file:
```bash
./bin/degoog-export-ids photos --keep-session --output myids.txt
# Can now run download multiple times:
./bin/degoog-download --ids-file myids.txt
# Cleanup manually when done:
rm myids.txt.session
```

## Token Handling

- `auth` saves a token file with `client_id`, `client_secret`, `refresh_token`, and `access_token`
- `api.rb` refreshes expired tokens automatically — no manual re-auth needed unless Google revokes the refresh token
- Token files are scoped by API scope: `token_<md5(scope)>.json` alongside the main token file, with fallback to the main file
- `download.rb` proactively calls `@api.refresh_token!` before starting downloads, then reads the fresh `access_token` directly from the token file to pass into `ChunkedDownloader`

## Google Photos Picker API Reference

When implementing or modifying any calls to the Picker API (media item listing, URL construction, or download), consult:

- **`docs/picker-api-media-items.md`** — covers `mediaItems.list`, base URL parameters (`=d`, `=dv`, `=w`/`=h`), the 60-minute URL expiry, required Authorization header, and the video `mediaMetadata.status` check.

Key rules from the spec that affect this codebase:
- Always append `=d` for image downloads and `=dv` for video downloads — bare `baseUrl` without a parameter is not valid and returns a thumbnail.
- Every request to a `baseUrl` must include `Authorization: Bearer <token>`.
- Base URLs expire after 60 minutes; fetch fresh URLs close to download time for large batches.
- For videos, verify `mediaMetadata.status == "READY"` before requesting `=dv`.

## Download Behavior

- **Original resolution**: Photo URLs use `=d` suffix (images) or `=dv` (videos) as required by the Picker API spec
- **Concurrent downloads**: `Concurrent::FixedThreadPool`, configurable concurrency (default 3)
- **Resumable**: `ChunkedDownloader` resumes partial downloads using `Range: bytes=N-` header; partial files are opened in append mode
- **Retry logic**: Exponential backoff (`retry_base_delay ** retries`, capped at 60s), max 5 retries
- **`--force` flag**: Skips "already downloaded" and "file exists on disk" checks, always re-downloads. When no IDs given, `--force` re-downloads all records including `done` ones (not just `pending`/`failed`)
- **Output paths**: Photos → `downloaded_photos/YYYY-MM-DD/filename.jpg`; Drive → `downloaded_data/`

## State Database

SQLite at `./.google_downloader_state.db` (WAL mode). Primary key is `(file_id, source)`. Statuses: `pending → in_progress → done | failed | skipped`. Two processes can safely write concurrently on non-overlapping IDs. `mark_pending` uses `INSERT OR REPLACE`, so re-queuing an ID resets its progress.

## Known Limitations

- **60-minute URL expiry for large `--ids-file` batches** — `download --ids-file` pre-fetches all photo `baseUrl`s into `@photos_cache` upfront via `list_picker_items`. Per the Picker API spec, base URLs expire after 60 minutes, so items whose URLs were fetched early in a long batch will fail. Fix: cache only metadata (filename, date, MIME type) at pre-fetch time and call `get_picker_item` per item at download time to get a fresh URL.
- **No video processing status gate before `=dv`** — The Picker API recommends checking `mediaMetadata.status == "READY"` before using `=dv`. Videos still being processed by Google will error; the current retry logic may eventually succeed but there is no explicit pre-check.

## Config

Defaults in `lib/config.rb:DEFAULTS`. Override by creating `config/local.yml` (gitignored). Key paths:
- `google_api.token_file` — OAuth token storage (default `~/.google_downloader_token.json`)
- `output.photos_root` — where Photos go (default `./downloaded_photos`)
- `output.root` — where Drive goes (default `./downloaded_data`)
- `state.database_path` — SQLite DB location
- `download.download_concurrency` — parallel download threads (default 3)
- `download.chunk_size` — HTTP read chunk size in bytes (default 8 MB)
