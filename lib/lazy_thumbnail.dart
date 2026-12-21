/// A photo-grid tile image that only decodes while it is on screen.
///
/// THE RULES IT ENFORCES (each one cost a crash to learn):
/// - Give it the small THUMBNAIL url only, never the full-size original. A
///   batch of full-res decodes runs iOS Safari out of memory and the page
///   reloads. When there is no thumbnail yet, pass null: the tile shows the
///   placeholder and calls [onVisibleWithoutUrl] so the app can make one.
/// - It decodes only while visible. Scrolled away, it drops back to the
///   placeholder (the url is kept, so scrolling back doesn't re-fetch), so a
///   long grid never holds more than a screenful of decoded images.
/// - It paints as a Flutter canvas texture at about [cacheWidth] pixels. A
///   per-tile HTML <img> overlay inside a scrolling grid crashes iOS Safari,
///   so [webHtmlElementStrategy] defaults to never. Use fallback only for a
///   storage bucket that has no CORS set up.
library;

import 'package:flutter/widgets.dart';
import 'package:visibility_detector/visibility_detector.dart';

class LazyThumbnail extends StatefulWidget {
  /// Stable id of the photo; tiles must be keyed by it, or async tiles show
  /// the wrong images while a grid reorders.
  final String id;

  /// Thumbnail url, or null when the photo has no thumbnail yet.
  final String? url;

  /// Shown while off screen, while loading, and when [url] is null.
  final Widget placeholder;

  /// Called whenever the tile scrolls into view and [url] is null. Only fires
  /// for tiles actually on screen, so a big grid doesn't ask for every
  /// missing thumbnail at once.
  final VoidCallback? onVisibleWithoutUrl;

  /// Built when the thumbnail fails to load (it may also kick off a repair).
  /// Defaults to [placeholder].
  final ImageErrorWidgetBuilder? errorBuilder;

  final BoxFit fit;
  final int cacheWidth;
  final WebHtmlElementStrategy webHtmlElementStrategy;

  const LazyThumbnail({
    super.key,
    required this.id,
    required this.url,
    required this.placeholder,
    this.onVisibleWithoutUrl,
    this.errorBuilder,
    this.fit = BoxFit.cover,
    this.cacheWidth = 400,
    this.webHtmlElementStrategy = WebHtmlElementStrategy.never,
  });

  @override
  State<LazyThumbnail> createState() => _LazyThumbnailState();
}

class _LazyThumbnailState extends State<LazyThumbnail> {
  bool _visible = false;

  @override
  void didUpdateWidget(covariant LazyThumbnail old) {
    super.didUpdateWidget(old);
    // A thumbnail that's still missing after the photo changed: ask again
    // while on screen (off-screen tiles ask when they next scroll in).
    final url = widget.url;
    if (_visible &&
        (url == null || url.isEmpty) &&
        (old.id != widget.id || old.url != widget.url)) {
      widget.onVisibleWithoutUrl?.call();
    }
  }

  void _onVisibility(VisibilityInfo info) {
    final v = info.visibleFraction > 0;
    if (v == _visible) return;
    _visible = v;
    final url = widget.url;
    if (v && (url == null || url.isEmpty)) widget.onVisibleWithoutUrl?.call();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final url = widget.url;
    final show = _visible && url != null && url.isNotEmpty;
    return VisibilityDetector(
      key: ValueKey('lazythumb_${widget.id}'),
      onVisibilityChanged: _onVisibility,
      child: show
          ? Image.network(
              url,
              fit: widget.fit,
              cacheWidth: widget.cacheWidth,
              webHtmlElementStrategy: widget.webHtmlElementStrategy,
              errorBuilder: widget.errorBuilder ??
                  (_, __, ___) => widget.placeholder,
            )
          : widget.placeholder,
    );
  }
}
