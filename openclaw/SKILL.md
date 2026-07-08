---
name: google-photo-downloader
description: "Download photos and files from Google Photos and Google Drive using the local Google Photo Downloader tool."
---

# Google Photo Downloader

Use this skill to manage backups and downloads from Google Photos and Google Drive. The tool is located at `~/GooglePhotoDownloader`.

## Tool Path
- Base Directory: `~/GooglePhotoDownloader`
- Binaries: `~/GooglePhotoDownloader/bin/degoog-*`
- Config: `~/GooglePhotoDownloader/config/local.yml`

## Workflow

### 1. Authentication
- Ensure the user is authenticated. If not, run:
  `~/GooglePhotoDownloader/bin/degoog-auth`
  (This requires browser interaction).

### 2. Google Photos Workflow
- **Selection**: Google Photos requires interactive selection via the Picker API.
  1. Run `degoog-export-ids photos --output <file>` to open the browser picker.
  2. User selects photos, clicks "Done", and the tool saves the IDs and a session file (`.session`).
  3. Download the selected photos:
     `degoog-download --ids-file <file>`
- **Single Photo**: Use `degoog-download <photo_id>` for a specific item.
- **Verification**: Use `degoog-verify-photos` to check if files are full resolution.
  - Check all: `degoog-verify-photos`
  - Check range: `degoog-verify-photos MMYYYY-MMYYYY` (e.g., `012023-062023`)
  - Check day: `degoog-verify-photos YYYY-MM-DD`

### 3. Google Drive Workflow
- **Listing**: Use `degoog-list drive` to list files.
- **ID Export**: Use `degoog-export-ids drive --output <file>` to export all Drive IDs.
- **Sourcing**: Use `degoog-download --ids-file <file>` to download files.

### 4. Maintenance & Metadata
- **Metadata**: Use `degoog-fetch <id>` to fetch metadata for a specific photo or Drive file.
- **Status**: Check progress with `degoog-status`.
- **Resume**: Use `degoog-resume` to handle stuck downloads.
- **Force**: Use `--force` with `degoog-download` to overwrite existing files.

## Constraints & Caveats
- **Interactive Picker**: Photos downloading *must* start with a browser interaction (`degoog-export-ids`).
- **Session Files**: Do not delete the `.session` file associated with an IDs file for Photos; it is required for the download.
- **URL Expiry**: Base URLs for Photos expire after 60 minutes. For very large batches, some downloads may fail.
- **Auth Token**: Tokens are stored in `~/.google_downloader_token.json` by default.
