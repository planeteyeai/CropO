import 'package:flutter/material.dart';

import '../services/remote_asset_cache.dart';

/// Hero/clip image: uses CDN [url] when set, else the bundled [assetFallback].
class CachedRemoteImage extends StatelessWidget {
  final String url;
  final String assetFallback;
  final String? placeholderAsset;
  final BoxFit fit;

  const CachedRemoteImage({
    super.key,
    required this.url,
    required this.assetFallback,
    this.placeholderAsset,
    this.fit = BoxFit.cover,
  });

  factory CachedRemoteImage.cropoHero({Key? key, BoxFit fit = BoxFit.cover}) {
    return CachedRemoteImage(
      key: key,
      url: RemoteAssetCache.cropoHeroUrl,
      assetFallback: RemoteAssetCache.cropoHeroBundledFallback,
      placeholderAsset: RemoteAssetCache.cropoHeroPlaceholder,
      fit: fit,
    );
  }

  Widget _placeholder() {
    final ph = placeholderAsset;
    if (ph != null) return Image.asset(ph, fit: fit);
    return const ColoredBox(color: Color(0xFF1B5E20));
  }

  Widget _bundled() {
    return Image.asset(
      assetFallback,
      fit: fit,
      errorBuilder: (_, __, ___) => _placeholder(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final remote = url.trim();
    if (remote.isEmpty) return _bundled();

    return Image.network(
      remote,
      fit: fit,
      gaplessPlayback: true,
      errorBuilder: (_, __, ___) => _bundled(),
      loadingBuilder: (context, child, progress) {
        if (progress == null) return child;
        return _placeholder();
      },
    );
  }
}
