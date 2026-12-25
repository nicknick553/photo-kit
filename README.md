# photo_kit

Shared photo handling for Flutter apps. Fix a photo bug here once, then bump
the version each app points at.

Each app keeps its own backend, storage paths and access rules. This package
only holds the parts that don't depend on any of that.

## What's inside

| Library | Works on | What it does |
| --- | --- | --- |
| `package:photo_kit/photo_meta.dart` | web + native | When and where a photo was taken, from its EXIF |
| `package:photo_kit/web_image.dart` | web only | HEIC to JPEG, downscaling, video poster frames, one-click download |
| `package:photo_kit/lazy_thumbnail.dart` | web + native | Grid tile image that only decodes while on screen |
| `package:photo_kit/upload_helpers.dart` | web + native | Retry with backoff; Flutter-codec PNG fallback |
| `package:photo_kit/blob_url.dart` | web (no-op on native) | Free the memory a picked file's `blob:` url pins |

Each library's header comment lists the rules it enforces. The big one: **a
photo grid never decodes a full-size original.** Thumbnails only.

## Using it in an app

`pubspec.yaml`:

```yaml
dependencies:
  photo_kit:
    git:
      url: <this repository's git URL>
      ref: <commit of the release you want>
```

Web apps that convert HEIC in the browser load the bundled converter in
`web/index.html`:

```html
<script src="assets/packages/photo_kit/assets/heic2any.min.js" defer></script>
```

## Releasing a fix

1. Change the code here, run `flutter analyze` and `flutter test`.
2. Add a line to `CHANGELOG.md` and bump `version` in `pubspec.yaml`, then
   merge to `main`.
3. In each app, change `ref:` to that commit and run
   `flutter pub upgrade photo_kit`.

Apps pin an exact commit on purpose: a change here never reaches an app
until that app is updated on its own.

## Third-party code

`assets/heic2any.min.js` is the heic2any library (https://github.com/alexcorvi/heic2any),
MIT licensed, bundled unchanged.

`assets/heic-to.js` is the browser build of heic-to 1.6.7
(https://github.com/hoppergee/heic-to), LGPL-3.0, bundled unchanged and loaded
as its own file. Its license is in `assets/heic-to.LICENSE.txt`.
