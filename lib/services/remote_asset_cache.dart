import 'package:flutter/foundation.dart';

import '../config/app_env.dart';
import 'remote_asset_cache_io.dart'
    if (dart.library.html) 'remote_asset_cache_web.dart' as impl;

/// Downloads large hero/onboarding clips once and caches them on disk.
/// Keeps full quality out of the base APK / store listing size.
/// On web, always falls back to the bundled asset (no dart:io).
class RemoteAssetCache {
  RemoteAssetCache._();

  static final Map<String, Future<String?>> _inflight = {};

  /// Onboarding hero (CropO animated WebP). Empty URL → bundled asset only.
  static String get cropoHeroUrl => AppEnv.cropoHeroUrl;

  static const String cropoHeroFileName = 'cropo_hero.webp';
  static const String cropoHeroPlaceholder = 'assets/images/cropo_logo.png';
  static const String cropoHeroBundledFallback =
      'assets/images/CropO GIF.webp';

  /// Local filesystem path for [url], or null on web / failure.
  static Future<String?> getLocalPath({
    required String url,
    required String fileName,
  }) {
    if (kIsWeb || url.trim().isEmpty) {
      return Future<String?>.value(null);
    }
    return _inflight.putIfAbsent(
      fileName,
      () => impl.downloadRemoteAsset(
        url: url.trim(),
        fileName: fileName,
      ).then((path) {
        if (path == null) _inflight.remove(fileName);
        return path;
      }),
    );
  }

  /// Prefetch hero in the background (safe to call from main / splash).
  static void prefetchCropoHero() {
    final url = cropoHeroUrl;
    if (url.isEmpty || kIsWeb) return;
    // ignore: discarded_futures
    getLocalPath(url: url, fileName: cropoHeroFileName);
  }
}
