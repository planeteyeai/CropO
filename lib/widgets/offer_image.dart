import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../config/app_env.dart';
import '../services/subscription_service.dart';

/// Bytes cache for [image_url] / poster URL fetches.
/// Prefer backend [SubscriptionOffer.decodedImageBytes] when present —
/// that field may be an animated GIF sticker, not only a JPEG still.
class OfferImageCache {
  OfferImageCache._();

  static const int _maxBytes = 5 * 1024 * 1024;

  static final Map<String, Uint8List> _bytes = {};
  static final Map<String, Future<Uint8List?>> _inflight = {};

  static Uint8List? peek(String url) => _bytes[url];

  /// Drop cached bytes and Flutter's image decoder cache after the
  /// backend replaces the promo file.
  static void clear() {
    _bytes.clear();
    _inflight.clear();
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
  }

  static Future<void> preload(SubscriptionOffer offer) async {
    // Inline base64 (GIF sticker or still) needs no network.
    if (offer.decodedImageBytes != null) return;
    final url = offer.resolvedImageUrl ?? offer.resolvedPosterUrl;
    if (url != null) await load(url);
  }

  static Future<Uint8List?> load(String url) {
    final hit = _bytes[url];
    if (hit != null) return Future<Uint8List?>.value(hit);
    return _inflight.putIfAbsent(url, () async {
      try {
        for (final fetchUrl in _candidateUrls(url)) {
          final bytes = await _getBytes(fetchUrl);
          if (bytes != null) {
            _bytes[url] = bytes;
            return bytes;
          }
        }
        return null;
      } finally {
        _inflight.remove(url);
      }
    });
  }

  static Map<String, String> networkHeaders(String url) => {
        'Accept': 'image/*,*/*',
        ...AppEnv.farmerApiAuthHeaders(),
        if (AppEnv.isNgrokUrl(url) || url.contains('127.0.0.1'))
          'ngrok-skip-browser-warning': 'true',
      };

  static List<String> _candidateUrls(String displayUrl) {
    if (!kIsWeb) return [displayUrl];
    final proxied = _proxied(displayUrl);
    if (proxied != displayUrl) return [proxied, displayUrl];
    return [displayUrl];
  }

  static String _proxied(String url) {
    final parsed = Uri.tryParse(url);
    if (parsed == null || !AppEnv.isNgrokUrl(url)) return url;
    final proxy = Uri.tryParse(AppEnv.apiBaseUrl);
    if (proxy == null) return url;
    final host = proxy.host.toLowerCase();
    if (host != '127.0.0.1' && host != 'localhost') return url;
    return Uri(
      scheme: proxy.scheme,
      host: proxy.host,
      port: proxy.hasPort ? proxy.port : null,
      path: parsed.path,
      query: parsed.hasQuery ? parsed.query : null,
    ).toString();
  }

  static Future<Uint8List?> _getBytes(String url) async {
    final client = http.Client();
    try {
      final req = http.Request('GET', Uri.parse(url));
      req.headers.addAll(networkHeaders(url));
      final resp = await client.send(req).timeout(const Duration(seconds: 45));
      if (resp.statusCode != 200) return null;
      final type = resp.headers['content-type'] ?? '';
      if (type.contains('text/html')) return null;
      final announced = resp.contentLength;
      if (announced != null && announced > _maxBytes) return null;
      final bytes = await resp.stream
          .toBytes()
          .timeout(const Duration(seconds: 45));
      if (bytes.length > _maxBytes || bytes.length < 32) return null;
      return bytes;
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }
}

/// Promo image from GET /api/offers/.
///
/// 1. [image_base64] when present — may be animated GIF (`image/gif`) or
///    a still; do not assume JPEG.
/// 2. Else [image_url] via network / byte fetch.
/// 3. Else optional [image_poster_url] still.
///
/// Always [BoxFit.contain]. No local festival assets.
class OfferImage extends StatefulWidget {
  final SubscriptionOffer offer;
  final double? height;
  final BoxFit fit;
  final Alignment alignment;
  final BorderRadius? borderRadius;

  const OfferImage({
    super.key,
    required this.offer,
    this.height,
    this.fit = BoxFit.contain,
    this.alignment = Alignment.center,
    this.borderRadius,
  });

  @override
  State<OfferImage> createState() => _OfferImageState();
}

class _OfferImageState extends State<OfferImage> {
  Uint8List? _networkBytes;
  bool _loading = false;
  Object? _loadToken;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(OfferImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.offer.resolvedPosterUrl != widget.offer.resolvedPosterUrl ||
        oldWidget.offer.resolvedImageUrl != widget.offer.resolvedImageUrl ||
        oldWidget.offer.imageBase64 != widget.offer.imageBase64 ||
        oldWidget.offer.imageMime != widget.offer.imageMime) {
      _resolve();
    }
  }

  void _resolve() {
    // Prefer inline bytes (Happy Diwali sticker GIF arrives here).
    if (widget.offer.decodedImageBytes != null) {
      _networkBytes = null;
      _loading = false;
      _loadToken = null;
      return;
    }

    final url =
        widget.offer.resolvedImageUrl ?? widget.offer.resolvedPosterUrl;
    if (url == null) {
      _networkBytes = null;
      _loading = false;
      return;
    }

    final cached = OfferImageCache.peek(url);
    if (cached != null) {
      _networkBytes = cached;
      _loading = false;
      return;
    }

    _networkBytes = null;
    _loading = true;
    final token = Object();
    _loadToken = token;
    OfferImageCache.load(url).then((bytes) {
      if (!mounted || !identical(_loadToken, token)) return;
      setState(() {
        _networkBytes = bytes;
        _loading = false;
      });
    });
  }

  Widget _image(Uint8List bytes) {
    return Image.memory(
      bytes,
      fit: widget.fit,
      alignment: widget.alignment,
      width: double.infinity,
      height: widget.height,
      gaplessPlayback: true,
      errorBuilder: (_, __, ___) => const SizedBox.shrink(),
    );
  }

  Widget _networkFallback(String url) {
    if (kIsWeb) {
      // Image.network + ngrok header fails CORS on Chrome; bytes path above.
      return const ColoredBox(color: Color(0xFFF7F4EE));
    }
    return Image.network(
      url,
      fit: widget.fit,
      alignment: widget.alignment,
      width: double.infinity,
      height: widget.height,
      gaplessPlayback: true,
      headers: OfferImageCache.networkHeaders(url),
      errorBuilder: (_, __, ___) => const SizedBox.shrink(),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.offer.hasOfferImage) return const SizedBox.shrink();

    Widget child;
    final inline = widget.offer.decodedImageBytes;
    if (inline != null) {
      child = _image(inline);
    } else if (_networkBytes != null) {
      child = _image(_networkBytes!);
    } else if (_loading) {
      final url = widget.offer.resolvedImageUrl;
      child = url != null && !kIsWeb
          ? _networkFallback(url)
          : ColoredBox(
              color: const Color(0xFFF7F4EE),
              child: widget.height == null
                  ? const SizedBox.expand()
                  : SizedBox(width: double.infinity, height: widget.height),
            );
    } else {
      final url =
          widget.offer.resolvedImageUrl ?? widget.offer.resolvedPosterUrl;
      if (url != null && !kIsWeb) {
        child = _networkFallback(url);
      } else {
        return const SizedBox.shrink();
      }
    }

    if (widget.height != null) {
      child = SizedBox(
        width: double.infinity,
        height: widget.height,
        child: child,
      );
    } else {
      child = SizedBox.expand(child: child);
    }

    if (widget.borderRadius != null) {
      child = ClipRRect(borderRadius: widget.borderRadius!, child: child);
    }
    return child;
  }
}
