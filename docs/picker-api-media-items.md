# List and retrieve media items

Once a user has selected media items using the Picker API, you can retrieve
information about them and access their content. This guide outlines the process
of listing and retrieving media items.

## Before you start

- **Understand the flow:** Review [get started with the Picker API](https://developers.google.com/photos/picker/guides/get-started-picker) for an overview of the entire photo selection process.
- **Complete media item selection:** Make sure the user has successfully selected media items from their session. Refer to the [guide on
  sessions](https://developers.google.com/photos/picker/guides/sessions) for more details.
- **Review required authorization scopes** : Working with sessions requires the `photospicker.mediaitems.readonly` scope. For more information on scopes, see [Authorization scopes](https://developers.google.com/photos/overview/authorization).

## List picked media items

1. Use the `mediaItems.list` endpoint: Make a GET request to
   https://photospicker.googleapis.com/v1/mediaItems, providing the `sessionId`
   as a query parameter.

2. Handle pagination (if necessary):

   If the user selects a large number of items, the response might be
   paginated. Use the `nextPageToken` in the response to retrieve subsequent
   pages of results.
3. Process the media items: The response will contain an array of
   `PickedMediaItem` objects, each representing a selected media item. These
   objects include essential details like:

   - `id`: The unique identifier for the media item.
   - `baseUrl`: The base URL from which you can construct URLs to access the media item's content at various resolutions.
   - `mimeType`: The MIME type of the media item (e.g., image/jpeg, video/mp4).

## Retrieve picked media items

Ensure you have a valid OAuth 2.0 access token with the
`https://www.googleapis.com/auth/photospicker.mediaitems.readonly` scope to
authorize your requests.

- **Construct the content URL:** Use the `baseUrl` from the `PickedMediaItem`
  object. Append the resolution or file format to the baseUrl. See the
  [section on base urls](https://developers.google.com/photos/picker/guides/media-items#base-urls) for more details.

- **Fetch the content:** Make a GET request to the media item's base URL. The
  response will contain the bytes of the media item (image or video). There
  are a number of [different baseURL options](https://developers.google.com/photos/picker/guides/media-items#base-urls) available.

## Base URLs

Base URLs in the Google Photos APIs provide access to the raw bytes of media
items, enabling your app to download or display them. These URLs are included in
responses when listing albums (Library API) or accessing media items (both
Library and Picker APIs). Remember, base URLs require
additional parameters to function correctly.

**For the Picker API:**

All [`PickedMediaItem.mediaFile`](https://developers.google.com/photos/picker/reference/rest/v1/mediaItems)
objects include a `baseUrl`.

Base URLs remain **active** for 60 minutes, but can expire sooner if the user
revokes your app's permissions through their Google Account settings.

> **Note:** Requests to a `PickedMediaItem.mediaFile` baseUrl must include an Authorization header with a valid OAuth 2.0 bearer token.

**For the Library API:**

Base URLs remain **active** for 60 minutes.

The various base URLs are:

- `baseUrl`: Directly access photo, thumbnail for a video or download video bytes.
- `coverPhotoBaseUrl`: Directly access the cover photo for the album.
- `profilePictureBaseUrl`: Directly access the profile photo of the owner of a `mediaItem`.

> **Warning:** If you use the base URL you must specify a download parameter, or both the maximum width and the maximum height.

### Image base URLs

| Parameter | Description |
|---|---|
| `w`, `h` | Width and height parameters. To access an image media item you must specify the dimensions (so that the image can be scaled into these dimensions while preserving the aspect ratio). Example: `=w2048-h1024` |
| `c` | Crop parameter. Crops the image to the exact `w` and `h` dimensions. Must be used with `w` and `h`. Size range: [1, 16383] px. Example: `=w256-h256-c` |
| `d` | Download parameter. Downloads the image retaining all Exif metadata **except location metadata**. Example: `=d` → `https://lh3.googleusercontent.com/p/Az....XabC=d` |

### Video base URLs

| Parameter | Description |
|---|---|
| `dv` | Downloads a high quality, transcoded version of the original video. Not compatible with `w`/`h`. **Check `mediaMetadata.status == "READY"` before use** — unprocessed videos will return an error. Example: `=dv` → `https://lh3.googleusercontent.com/p/AF....BsdZ=dv` |
| `w`, `h`, `c`, `d` | Access the video thumbnail using image base URL parameters. By default includes a playback button overlay. |
| `no` | Removes the playback button overlay from a video thumbnail. Must be used with at least one image parameter. Example: `=w1280-h720-no` |

### Motion photo base URLs

Motion photos contain both photo and video elements:

| Parameter | Description |
|---|---|
| `dv` | Retrieves the video element of the motion photo (same as video base URLs). |
| `w`, `h`, `c`, `d` | Retrieves the photo element (same as image base URLs). |
