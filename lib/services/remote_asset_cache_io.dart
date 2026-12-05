import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

Future<String?> downloadRemoteAsset({
  required String url,
  required String fileName,
}) async {
  try {
    final dir = await getApplicationSupportDirectory();
    final file = File('${dir.path}/remote_assets/$fileName');
    if (await file.exists() && await file.length() > 0) {
      return file.path;
    }
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.part');
    final resp = await http.get(Uri.parse(url));
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      debugPrint('RemoteAssetCache HTTP ${resp.statusCode} for $url');
      return null;
    }
    await tmp.writeAsBytes(resp.bodyBytes, flush: true);
    if (await file.exists()) {
      await file.delete();
    }
    await tmp.rename(file.path);
    return file.path;
  } catch (e, st) {
    debugPrint('RemoteAssetCache failed: $e\n$st');
    return null;
  }
}
