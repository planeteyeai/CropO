Future<String?> downloadRemoteAsset({
  required String url,
  required String fileName,
}) async {
  // Web uses bundled assets — no filesystem cache.
  return null;
}
