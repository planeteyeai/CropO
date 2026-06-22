import 'package:flutter/foundation.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_map_cancellable_tile_provider/flutter_map_cancellable_tile_provider.dart';

/// Web-optimized tile provider — cancels stale tile HTTP requests so Chrome
/// does not flood the console with flutter_map performance hints.
TileProvider cropoMapTileProvider() {
  if (kIsWeb) {
    return CancellableNetworkTileProvider();
  }
  return NetworkTileProvider();
}
