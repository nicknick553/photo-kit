/// Release the memory a browser `blob:` object URL pins (web only; a no-op on
/// native).
///
/// On web a picked XFile's path is a `blob:` URL that keeps the whole file
/// resident in WebKit until revoked. Revoke each one as its upload finishes,
/// or a bulk upload holds every picked photo in memory at once and iOS Safari
/// reloads the page around 100 photos.
library;

export 'src/blob_url_stub.dart'
    if (dart.library.js_interop) 'src/blob_url_web.dart';
