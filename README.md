# Google Photos & Drive Downloader (Degoog Tools)

A Ruby CLI for backing up Google Photos and Google Drive files to your local machine. Built for large, long-running batches — downloads resume from partial files, progress is tracked in SQLite across runs, and failed items are retried automatically with exponential backoff.

Photos are downloaded at original resolution via the Google Photos Picker API (images and videos), organized into date-based folders, and selectable through an interactive browser picker. Drive files download directly by ID. You can export ID lists for batch workflows, run concurrent transfers, inspect status, reset stuck downloads, and verify that saved photos are full-resolution originals rather than thumbnails. It also includes an [OpenClaw](https://github.com/openclaw/openclaw) skill for agent-driven automation of downloads, authentication, and status monitoring.

![OpenClaw Degoog download demo](screenshots/degoog-openclaw-dgxspark.png)

## Table of Contents

- [Setup](#setup)
  - [1. Configure Google Cloud](#1-configure-google-cloud)
  - [2. Install Dependencies](#2-install-dependencies)
  - [3. Configure the App](#3-configure-the-app)
  - [4. Authenticate](#4-authenticate)
- [Usage](#usage)
  - [Google Photos](#google-photos)
  - [Google Drive](#google-drive)
  - [Other Commands](#other-commands)
- [Downloaded Files](#downloaded-files)
- [Configuration](#configuration)
- [How Photos Downloading Works](#how-photos-downloading-works)
- [Known Limitations / TODO](#known-limitations--todo)
- [OpenClaw Skill](#openclaw-skill)
  - [Usage](#usage-1)
- [License](#license)



## Setup



### 1. Configure Google Cloud

1. Go to [Google Cloud Console](https://console.cloud.google.com/) and create a project (or select an existing one)
2. Enable the required APIs:
  - Go to **APIs & Services > Library**
  - Enable **Google Photos Picker API**
  - Enable **Google Drive API**
3. Create OAuth 2.0 credentials:
  - Go to **APIs & Services > Credentials**
  - Click **Create Credentials > OAuth client ID**
  - Choose **Desktop app** and give it a name
4. Note your **Client ID** and **Client Secret** from the created credentials



### 2. Install Dependencies

```bash
bundle install
```



### 3. Configure the App

Copy the example config and fill in your credentials:

```bash
cp config/default.yml.example config/local.yml
```

Edit `config/local.yml`:

```yaml
google_api:
  client_id: "YOUR_CLIENT_ID"
  client_secret: "YOUR_CLIENT_SECRET"
  token_file: "~/.google_downloader_token.json"

output:
  root: "./downloaded_data"        # Drive files saved here
  photos_root: "./downloaded_photos"  # Photos saved here (separate folder)
  drive_dir: "drive"
  preserve_filename: true

download:
  max_retries: 5
  retry_base_delay: 2
  download_concurrency: 3
  chunk_size: 8388608

state:
  database_path: "./.google_downloader_state.db"
```



### 4. Authenticate

```bash
./bin/degoog-auth
```

The app will try to open your browser automatically. If it doesn't, copy and paste the URL it prints. After you authorize the app, the browser will redirect to a local page and the token is saved automatically. If the redirect doesn't reach the app, you can also paste the code or full redirect URL manually.

## Usage



### Google Photos

Google Photos uses the **Picker API**, which requires you to interactively select photos in your browser each session. The app opens the picker, waits for you to click "Done", then works with your selection.

```bash
# List photos — opens Google Photos Picker in browser, then displays selected items with IDs
./bin/degoog-list photos

# Download a photo by ID (ID obtained from 'list photos' or 'export-ids photos')
./bin/degoog-download <photo_id>

# Export selected photo IDs to a file (opens Picker, saves IDs after selection)
./bin/degoog-export-ids photos --output photos_ids.txt

# Export IDs and keep the session alive for repeated downloads
./bin/degoog-export-ids photos --keep-session --output photos_ids.txt

# Download all photos from an IDs file
./bin/degoog-download --ids-file photos_ids.txt

# Re-download all photos, even ones already marked done (overwrites existing files from scratch)
./bin/degoog-download --ids-file photos_ids.txt --force
```

Photos are saved to `downloaded_photos/YYYY-MM-DD/filename.jpg` by default.

### Google Drive

```bash
# List files from Google Drive
./bin/degoog-list drive

# Download a Drive file by ID
./bin/degoog-download <drive_id>

# Export all Drive file IDs to a file
./bin/degoog-export-ids drive --output drive_ids.txt
# (omitting 'drive' also defaults to Drive for backward compatibility)
./bin/degoog-export-ids --output drive_ids.txt

# Download all files listed in an IDs file
./bin/degoog-download --ids-file drive_ids.txt
```

Drive files are saved to `downloaded_data/` by default.

### Other Commands

```bash
# Fetch metadata for a photo or Drive file
./bin/degoog-fetch <id>

# Download all pending/failed items
./bin/degoog-download

# Re-download all items including already-done ones (overwrites existing files from scratch)
./bin/degoog-download --force

# Show download status summary
./bin/degoog-status

# View and reset stuck downloads
./bin/degoog-resume

# Check downloaded photos for non-originals (thumbnails vs. full resolution)
./bin/degoog-verify-photos               # check all date folders
./bin/degoog-verify-photos 012023        # check January 2023 (MMYYYY)
./bin/degoog-verify-photos 012023-062023 # check a date range
./bin/degoog-verify-photos 2023-01-15    # check a specific day
```

After each bulk download (`download --ids-file` or `download`), a summary is printed:

```
--- Download Summary ---
Total downloaded:  142
  Photos:          138 (138 at original resolution)
  Drive files:     4
  Failed:          0
```



## Downloaded Files


| Source        | Default path           | Structure                                    |
| ------------- | ---------------------- | -------------------------------------------- |
| Google Photos | `./downloaded_photos/` | Organized by date: `YYYY-MM-DD/filename.jpg` |
| Google Drive  | `./downloaded_data/`   | Flat: `filename.ext`                         |




## Configuration


| Setting                         | Description                              | Default                           |
| ------------------------------- | ---------------------------------------- | --------------------------------- |
| `google_api.client_id`          | OAuth 2.0 client ID                      |                                   |
| `google_api.client_secret`      | OAuth 2.0 client secret                  |                                   |
| `google_api.token_file`         | Path to store OAuth tokens               | `~/.google_downloader_token.json` |
| `output.root`                   | Output directory for Drive downloads     | `./downloaded_data`               |
| `output.photos_root`            | Output directory for Photos downloads    | `./downloaded_photos`             |
| `output.drive_dir`              | Subdirectory within root for Drive files | `drive`                           |
| `output.preserve_filename`      | Use original filename vs. file ID        | `true`                            |
| `download.max_retries`          | Max retries on download failure          | `5`                               |
| `download.retry_base_delay`     | Base delay (seconds) between retries     | `2`                               |
| `download.download_concurrency` | Concurrent downloads                     | `3`                               |
| `download.chunk_size`           | HTTP chunk size in bytes                 | `8388608`                         |
| `state.database_path`           | SQLite database for download state       | `./.google_downloader_state.db`   |




## How Photos Downloading Works

The Google Photos Picker API (which replaced the deprecated Photos Library API) requires user interaction to grant access to specific photos rather than the entire library. The typical workflow is:

1. **Export IDs** — run `degoog-export-ids photos --output ids.txt`, select the photos you want in the browser picker. This saves two files:
  - `ids.txt` — the selected photo IDs
  - `ids.txt.session` — a session sidecar (**required** for downloading Photos; don't delete it)
2. **Download** — run `degoog-download --ids-file ids.txt` to download everything. The session is automatically cleaned up when the download completes.

**To download multiple times from the same IDs file**, use `--keep-session` when exporting so the session is not deleted after the first download:

```bash
./bin/degoog-export-ids photos --keep-session --output ids.txt
./bin/degoog-download --ids-file ids.txt        # run as many times as needed
rm ids.txt.session                              # clean up manually when done
```

You can also use `degoog-list photos` first to preview what you're selecting and grab individual IDs for `degoog-download <id>`.

## Known Limitations / TODO

- **60-minute URL expiry in** `--ids-file` **bulk downloads** — The session pre-fetch loads all photo `baseUrl`s into memory upfront. Per the Picker API spec, base URLs expire after 60 minutes. For large batches where the total download time exceeds 60 minutes, early-fetched URLs will expire and those downloads will fail. Fix: cache only metadata (filename, date, MIME type) from the session pre-fetch and make a live `get_picker_item` call per item at download time to get a fresh URL.
- **No video processing status check before** `=dv` **download** — The Picker API docs recommend checking `mediaMetadata.status == "READY"` before using the `=dv` parameter. Videos still being processed by Google will return an error. The current retry logic may eventually succeed if processing finishes within the retry window, but there is no explicit gate.



## OpenClaw Skill

This repository includes an [OpenClaw](https://github.com/openclaw/openclaw) skill for integration with the OpenClaw automation framework.

### Usage

The skill is located at `openclaw/SKILL.md`. To use it with OpenClaw:

1. Install OpenClaw following the [installation instructions](https://github.com/openclaw/openclaw#installation)
2. Add this skill to your OpenClaw configuration by referencing the `openclaw/SKILL.md` file
3. The skill enables OpenClaw agents to automate:
  - Google Photos and Drive downloads
  - Authentication flow management
  - Batch download operations
  - Status monitoring and verification

See `[openclaw/SKILL.md](openclaw/SKILL.md)` for detailed skill documentation.

## License

[MIT](LICENSE) © Wawi del Mundo