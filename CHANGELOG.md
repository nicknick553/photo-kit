# Changelog

## 1.1.0

- `web_image`: photos from newer iPhones that heic2any can't read now go to a
  second converter (heic-to), fetched only when one is needed. No converter
  gets more than 90 seconds, so one odd file can't hold up a batch.
- `photo_meta`: iPhone photos labelled "heix", "mif1" and the like keep their
  date and place.

## 1.0.0

- First release.
- `web_image`: HEIC to JPEG via heic2any, browser downscaling with eager
  memory release, video poster frames, and a one-click download that works
  on iPhone (opens before any wait), keeps big files in the browser, fixes
  download names to the real image type and revokes its blob late.
- `photo_meta`: EXIF capture time (wall clock, sanity checked) and GPS read
  from the raw EXIF numbers. Reading the printed text instead loses whole
  numbers, which turns most phone GPS into 0,0.
- `lazy_thumbnail`: grid tile that decodes only while on screen.
- `upload_helpers`: retry with backoff; Flutter-codec PNG fallback.
- `blob_url`: release picked-file blobs after upload.
