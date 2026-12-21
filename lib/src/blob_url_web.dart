import 'package:web/web.dart' as web;

/// Revoke a `blob:` object URL. Safe with any string: only real blob URLs are
/// revoked, and an already-revoked one is ignored.
void revokeBlobUrl(String? url) {
  if (url == null || !url.startsWith('blob:')) return;
  try {
    web.URL.revokeObjectURL(url);
  } catch (_) {/* already revoked or invalid, fine */}
}
