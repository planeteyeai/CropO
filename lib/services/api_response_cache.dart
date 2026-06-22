/// In-memory cache + in-flight deduplication for HTTP API calls.
/// Same [key] → one network request; result reused until TTL expires or [invalidate].
class ApiResponseCache {
  ApiResponseCache._();

  static final Map<String, _CacheEntry> _store = {};
  static final Map<String, Future<Object?>> _inflight = {};

  static T? peek<T>(String key) {
    final entry = _store[key];
    if (entry == null || entry.isExpired) return null;
    final v = entry.value;
    if (v is T) return v as T;
    return null;
  }

  static bool contains(String key) {
    final entry = _store[key];
    return entry != null && !entry.isExpired;
  }

  /// [ttl] — when set, entry is refreshed after this duration (e.g. ET every 30 min).
  /// When null, cached until [invalidate] / [clearAll] (plot switch, logout).
  static Future<T> getOrFetch<T>(
    String key,
    Future<T> Function() fetch, {
    Duration? ttl,
    bool force = false,
  }) async {
    if (!force) {
      final hit = peek<T>(key);
      if (hit != null) return hit;
      final pending = _inflight[key];
      if (pending != null) return await pending as T;
    } else {
      _store.remove(key);
      _inflight.remove(key);
    }

    final future = fetch();
    _inflight[key] = future.then<Object?>((v) {
      _store[key] = _CacheEntry(
        v as Object,
        expiresAt: ttl != null ? DateTime.now().add(ttl) : null,
      );
      return v;
    });

    try {
      return await future;
    } finally {
      _inflight.remove(key);
    }
  }

  static void invalidate(String key) {
    _store.remove(key);
    _inflight.remove(key);
  }

  static void invalidatePrefix(String prefix) {
    _store.removeWhere((k, _) => k.startsWith(prefix));
    _inflight.removeWhere((k, _) => k.startsWith(prefix));
  }

  static void invalidateWhere(bool Function(String key) test) {
    _store.removeWhere((k, _) => test(k));
    _inflight.removeWhere((k, _) => test(k));
  }

  static void clearAll() {
    _store.clear();
    _inflight.clear();
  }
}

class _CacheEntry {
  final Object value;
  final DateTime? expiresAt;

  const _CacheEntry(this.value, {this.expiresAt});

  bool get isExpired =>
      expiresAt != null && DateTime.now().isAfter(expiresAt!);
}
