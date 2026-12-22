import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';

/// A connector's printed QR sticker encodes `https://eplug.mn/c/K7M4Q2`.
///
/// When the driver scans it with the phone's own camera and the app is
/// installed, Android App Links / iOS Universal Links open the app with that
/// URL instead of the browser. Without the app, the same link opens the
/// website, which resolves the code itself. Nothing on the sticker changes.
///
/// [pending] carries the sticker code until the app frame opens the scanner
/// sheet on it and calls [consume].
class ConnectorLink {
  ConnectorLink._();

  static const Set<String> _hosts = <String>{'eplug.mn', 'www.eplug.mn'};

  static final ValueNotifier<String?> pending = ValueNotifier<String?>(null);

  static StreamSubscription<Uri>? _sub;

  static void start() {
    if (_sub != null) return;
    final AppLinks links = AppLinks();
    // A cold start delivers the link once through getInitialLink, a warm one
    // through the stream.
    unawaited(
      links
          .getInitialLink()
          .then((Uri? uri) {
            if (uri != null) _handle(uri);
          })
          .catchError((Object _) {}),
    );
    _sub = links.uriLinkStream.listen(_handle, onError: (Object _) {});
  }

  /// Takes the waiting code, if any, so it is opened exactly once.
  static String? consume() {
    final String? code = pending.value;
    pending.value = null;
    return code;
  }

  @visibleForTesting
  static String? codeFrom(Uri uri) {
    final bool web =
        (uri.scheme == 'https' || uri.scheme == 'http') &&
        _hosts.contains(uri.host.toLowerCase());
    // eplug://c/K7M4Q2 too, for links shared from inside the app.
    final bool custom = uri.scheme == 'eplug' && uri.host == 'c';
    if (web) {
      final List<String> seg = uri.pathSegments;
      if (seg.length == 2 && seg[0] == 'c' && seg[1].isNotEmpty) return seg[1];
    } else if (custom) {
      final List<String> seg = uri.pathSegments;
      if (seg.length == 1 && seg[0].isNotEmpty) return seg[0];
    }
    return null;
  }

  static void _handle(Uri uri) {
    final String? code = codeFrom(uri);
    if (code == null) return;
    // Re-set even if equal, so scanning the same sticker twice reopens it.
    pending.value = null;
    pending.value = code;
  }
}
