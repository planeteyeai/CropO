import 'dart:async';
import 'dart:convert';
import 'dart:developer' as dev;
import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';
import '../config/app_env.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  CHAT SERVICE  —  /api/chat/
//
//  Real-time-ish chat between a farmer and a warehouse manager, scoped to
//  one accepted WarehouseRackBooking. The room is auto-created server-side
//  the moment that booking's status becomes "accepted" — there is nothing
//  to trigger from the app beyond calling `getRoomByBooking`.
//
//  Auth: the caller supplies its own auth headers. Farmer-side callers pass
//  a header map built from ApiService.accessToken; warehouse-manager-side
//  callers pass WarehouseManagerService.authHeaders. This service doesn't
//  know or care which side is calling it — that keeps it from having to
//  duplicate either service's token-refresh logic (which differ: the
//  farmer side auto-refreshes on 401, the warehouse-manager side doesn't).
//
//  Transport: REST + polling only for v1 (per discussion — matches every
//  other real-time-ish feature already in this app, e.g. the 45s
//  notification poll in warehouse_manager_screen.dart). The backend also
//  exposes a WebSocket (ws://<host>/ws/chat/<room_id>/?token=<access_token>)
//  for instant delivery, but per the backend's own note it needs an ASGI
//  server (Daphne) and the deployed environment may only be running
//  Gunicorn (REST-only) — so that's a later upgrade, not wired up here.
//  The message/room shapes below are identical either way, so swapping the
//  transport later shouldn't require touching these models.
//
//  Response envelope for every endpoint here is {"success", "data", ...} —
//  matches the shape used throughout the rest of this app's services.
// ═══════════════════════════════════════════════════════════════════════════

class ChatRoom {
  final int id;
  final int bookingId;
  final String bookingStatus;
  final String farmerName;
  final String farmerRole;
  final String warehouseName;
  final String warehouseRole;
  final DateTime? createdAt;

  const ChatRoom({
    required this.id,
    required this.bookingId,
    required this.bookingStatus,
    required this.farmerName,
    required this.farmerRole,
    required this.warehouseName,
    required this.warehouseRole,
    this.createdAt,
  });

  factory ChatRoom.fromJson(Map<String, dynamic> j) => ChatRoom(
        id: int.tryParse((j['id'] ?? j['room_id'] ?? '').toString()) ?? 0,
        bookingId: int.tryParse(
                (j['booking_id'] ?? j['booking'] ?? '').toString()) ??
            0,
        bookingStatus: j['booking_status']?.toString() ?? '',
        farmerName: j['farmer_name']?.toString() ?? '',
        farmerRole: j['farmer_role']?.toString() ?? 'farmer',
        warehouseName: j['warehouse_name']?.toString() ?? '',
        warehouseRole: j['warehouse_role']?.toString() ?? 'warehouse',
        createdAt: DateTime.tryParse(j['created_at']?.toString() ?? ''),
      );
}

/// Never includes phone_number — the backend's own privacy rule, and this
/// app must not try to backfill one from elsewhere (e.g. the booking
/// object) even if such a field happens to be present there.
class ChatMessage {
  final int id;
  final String content;
  final DateTime? createdAt;
  final int senderId;
  final String senderName;
  final String senderRole; // "farmer" | "warehouse"

  const ChatMessage({
    required this.id,
    required this.content,
    this.createdAt,
    required this.senderId,
    required this.senderName,
    required this.senderRole,
  });

  factory ChatMessage.fromJson(Map<String, dynamic> j) => ChatMessage(
        id: (j['id'] as num?)?.toInt() ?? 0,
        content: j['content']?.toString() ?? '',
        createdAt: DateTime.tryParse(j['created_at']?.toString() ?? ''),
        senderId: (j['sender_id'] as num?)?.toInt() ?? 0,
        senderName: j['sender_name']?.toString() ?? '',
        senderRole: j['sender_role']?.toString() ?? '',
      );
}

class ChatMessagePage {
  final List<ChatMessage> messages; // oldest → newest, exactly as returned
  final int count;
  const ChatMessagePage({required this.messages, required this.count});
}

/// Result of resolving a booking's chat room. `error` is only set for a
/// Backend outcomes stay distinct: 404 is no room, 403 is forbidden, and
/// 409 means the booking has not been accepted yet.
class RoomLookupResult {
  final ChatRoom? room;
  final String? error;
  const RoomLookupResult({this.room, this.error});
}

/// Result of sending a message — mirrors this app's existing pattern
/// (e.g. PhotoUploadService's UploadResult) of surfacing the real backend
/// error message instead of throwing, so callers can show it inline.
class SendMessageResult {
  final ChatMessage? message;
  final String? error;
  const SendMessageResult({this.message, this.error});
  bool get ok => message != null;
}

class ChatService {
  static String get _base => AppEnv.apiBaseUrl;

  /// Flutter Web requests to the ngrok tunnel must carry this on the actual
  /// request as well as preflight, otherwise ngrok may return its warning page.
  static Map<String, String> _requestHeaders(Map<String, String> headers) => {
        ...headers,
        if (_base.contains('ngrok-free.dev') || _base.contains('ngrok.io'))
          'ngrok-skip-browser-warning': 'true',
      };

  static Map<String, dynamic>? _tryDecode(http.Response r) {
    final body = r.body.trim();
    if (body.isEmpty) return null;
    try {
      final j = jsonDecode(body);
      return j is Map<String, dynamic> ? j : null;
    } catch (_) {
      return null;
    }
  }

  // API deployments have used both the standard {data: {...}} envelope and
  // a direct room object (or {room: {...}}). Normalize these shapes at the
  // boundary so the UI does not turn a successful HTTP 200 into a fake
  // connection error.
  static Map<String, dynamic>? _roomPayload(Map<String, dynamic>? json) {
    if (json == null) return null;
    for (final key in ['data', 'room', 'result']) {
      final value = json[key];
      if (value is Map) return Map<String, dynamic>.from(value);
    }
    if (json.containsKey('id') || json.containsKey('room_id')) return json;
    return null;
  }

  /// GET /api/chat/rooms/?page=&page_size=
  static Future<List<ChatRoom>> getRooms({
    required Map<String, String> authHeaders,
    int page = 1,
    int pageSize = 20,
  }) async {
    try {
      final uri = Uri.parse('$_base/api/chat/rooms/').replace(
          queryParameters: {'page': '$page', 'page_size': '$pageSize'});
      final r = await http
          .get(uri, headers: _requestHeaders(authHeaders))
          .timeout(const Duration(seconds: 20));
      final j = _tryDecode(r);
      if (r.statusCode != 200 || j == null) return [];
      final data = j['data'] ?? j['results'] ?? j['rooms'];
      if (data is! List) return [];
      return data
          .whereType<Map>()
          .map((e) => ChatRoom.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (e) {
      dev.log('💬 getRooms threw: $e');
      return [];
    }
  }

  /// GET /api/chat/rooms/by-booking/<booking_id>/
  /// Call this right after a booking becomes "accepted" to get the room_id
  /// for that booking. See [RoomLookupResult] for how 404 is handled.
  static Future<RoomLookupResult> getRoomByBooking({
    required int bookingId,
    required Map<String, String> authHeaders,
  }) async {
    try {
      final uri = Uri.parse('$_base/api/chat/rooms/by-booking/$bookingId/');
      final r = await http
          .get(uri, headers: _requestHeaders(authHeaders))
          // Farmer dashboard startup can overlap this request with many API
          // calls; allow time for a cold backend response behind ngrok.
          .timeout(const Duration(seconds: 60));
      if (r.statusCode == 404) {
        return const RoomLookupResult(error: 'Chat room not found for this booking.');
      }
      if (r.statusCode == 403) {
        return const RoomLookupResult(error: 'You are not allowed to access this booking chat.');
      }
      if (r.statusCode == 409) {
        return const RoomLookupResult(error: 'Chat is available after the warehouse accepts the booking.');
      }
      final j = _tryDecode(r);
      final room = _roomPayload(j);
      if (r.statusCode == 200 && room != null) {
        return RoomLookupResult(room: ChatRoom.fromJson(room));
      }
      final msg = j?['message']?.toString();
      return RoomLookupResult(
          error: msg ?? 'Could not open chat (HTTP ${r.statusCode}).');
    } catch (e) {
      dev.log('💬 getRoomByBooking threw: $e');
      return const RoomLookupResult(
          error: 'Could not open chat. Check your connection.');
    }
  }

  /// GET /api/chat/rooms/<room_id>/
  static Future<ChatRoom?> getRoomById({
    required int roomId,
    required Map<String, String> authHeaders,
  }) async {
    try {
      final uri = Uri.parse('$_base/api/chat/rooms/$roomId/');
      final r = await http
          .get(uri, headers: _requestHeaders(authHeaders))
          .timeout(const Duration(seconds: 20));
      final j = _tryDecode(r);
      final room = _roomPayload(j);
      if (r.statusCode != 200 || room == null) return null;
      return ChatRoom.fromJson(room);
    } catch (e) {
      dev.log('💬 getRoomById threw: $e');
      return null;
    }
  }

  /// GET /api/chat/rooms/<room_id>/messages/?page=&page_size=
  /// Oldest → newest, exactly as the backend returns them. Since the API
  /// only supports page/page_size (no "since"/"after" filter), polling
  /// simply asks for a page_size comfortably larger than the known total
  /// (see ChatThreadScreen), so page 1 IS the whole conversation — this
  /// avoids needing to merge/dedupe pages on every poll tick.
  static Future<ChatMessagePage> getMessages({
    required int roomId,
    required Map<String, String> authHeaders,
    int page = 1,
    int pageSize = 100,
  }) async {
    try {
      final uri = Uri.parse('$_base/api/chat/rooms/$roomId/messages/')
          .replace(queryParameters: {'page': '$page', 'page_size': '$pageSize'});
      final r = await http
          .get(uri, headers: _requestHeaders(authHeaders))
          .timeout(const Duration(seconds: 20));
      final j = _tryDecode(r);
      if (r.statusCode != 200 || j == null) {
        return const ChatMessagePage(messages: [], count: 0);
      }
      final data = j['data'] ?? j['results'] ?? j['messages'];
      final count = (j['count'] as num?)?.toInt() ?? 0;
      if (data is! List) return ChatMessagePage(messages: const [], count: count);
      final messages = data
          .whereType<Map>()
          .map((e) => ChatMessage.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      return ChatMessagePage(messages: messages, count: count);
    } catch (e) {
      dev.log('💬 getMessages threw: $e');
      return const ChatMessagePage(messages: [], count: 0);
    }
  }

  /// POST /api/chat/rooms/<room_id>/messages/  { "content": "..." }
  /// REST fallback / the only send path for v1 (no WebSocket yet).
  static Future<SendMessageResult> sendMessage({
    required int roomId,
    required String content,
    required Map<String, String> authHeaders,
  }) async {
    try {
      final uri = Uri.parse('$_base/api/chat/rooms/$roomId/messages/');
      final r = await http
          .post(uri,
              headers: _requestHeaders(
                  {...authHeaders, 'Content-Type': 'application/json'}),
              body: jsonEncode({'content': content}))
          .timeout(const Duration(seconds: 20));
      final j = _tryDecode(r);
      if (r.statusCode == 201 && j != null && j['data'] is Map) {
        return SendMessageResult(
            message: ChatMessage.fromJson(
                Map<String, dynamic>.from(j['data'] as Map)));
      }
      // The backend's `message` field can be either a plain string or a
      // field-errors map like {"content": ["This field may not be blank."]}
      // — surface whichever is present rather than a generic fallback.
      String? msg;
      final rawMsg = j?['message'];
      if (rawMsg is String) {
        msg = rawMsg;
      } else if (rawMsg is Map &&
          rawMsg['content'] is List &&
          (rawMsg['content'] as List).isNotEmpty) {
        msg = (rawMsg['content'] as List).first.toString();
      }
      return SendMessageResult(
          error: msg ?? 'Message failed to send (HTTP ${r.statusCode}).');
    } catch (e) {
      dev.log('💬 sendMessage threw: $e');
      return const SendMessageResult(
          error: 'Message failed to send. Check your connection.');
    }
  }

  /// GET /api/chat/notifications/?page=&page_size=&is_read=
  /// Pass isRead: false to get only unread ones (used for badge counts).
  static Future<List<ChatNotification>> getNotifications({
    required Map<String, String> authHeaders,
    int page = 1,
    int pageSize = 20,
    bool? isRead,
  }) async {
    try {
      final uri = Uri.parse('$_base/api/chat/notifications/').replace(
          queryParameters: {
            'page': '$page',
            'page_size': '$pageSize',
            if (isRead != null) 'is_read': '$isRead',
          });
      final r = await http
          .get(uri, headers: _requestHeaders(authHeaders))
          .timeout(const Duration(seconds: 20));
      final j = _tryDecode(r);
      if (r.statusCode != 200 || j == null || j['data'] is! List) return [];
      return (j['data'] as List)
          .whereType<Map>()
          .map((e) => ChatNotification.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (e) {
      dev.log('💬 getNotifications threw: $e');
      return [];
    }
  }

  /// POST /api/chat/notifications/<id>/read/
  static Future<bool> markNotificationRead({
    required int notificationId,
    required Map<String, String> authHeaders,
  }) async {
    try {
      final uri = Uri.parse('$_base/api/chat/notifications/$notificationId/read/');
      final r = await http
        .post(uri,
            headers: _requestHeaders(
                {...authHeaders, 'Content-Type': 'application/json'}),
            body: '{}')
          .timeout(const Duration(seconds: 20));
      return r.statusCode == 200;
    } catch (e) {
      dev.log('💬 markNotificationRead threw: $e');
      return false;
    }
  }

  /// Convenience: mark every unread notification for one room as read (e.g.
  /// when the farmer/warehouse manager opens that chat thread). There's no
  /// documented "mark room as read" endpoint, so this fetches the unread
  /// list and marks each matching one individually.
  static Future<void> markRoomNotificationsRead({
    required int roomId,
    required Map<String, String> authHeaders,
  }) async {
    final unread = await getNotifications(
        authHeaders: authHeaders, pageSize: 100, isRead: false);
    final mine = unread.where((n) => n.roomId == roomId);
    for (final n in mine) {
      await markNotificationRead(notificationId: n.id, authHeaders: authHeaders);
    }
  }
}

/// One chat notification — a new-message alert, independent of whether the
/// thread itself is currently open. Used for unread badges (e.g. on a
/// booking's "Chat with X" button).
class ChatNotification {
  final int id;
  final int roomId;
  final int bookingId;
  final int messageId;
  final String preview;
  final String senderName;
  final String senderRole;
  final bool isRead;
  final DateTime? createdAt;

  const ChatNotification({
    required this.id,
    required this.roomId,
    required this.bookingId,
    required this.messageId,
    required this.preview,
    required this.senderName,
    required this.senderRole,
    required this.isRead,
    this.createdAt,
  });

  factory ChatNotification.fromJson(Map<String, dynamic> j) => ChatNotification(
        id: (j['id'] as num?)?.toInt() ?? 0,
        roomId: (j['room_id'] as num?)?.toInt() ?? 0,
        bookingId: (j['booking_id'] as num?)?.toInt() ?? 0,
        messageId: (j['message_id'] as num?)?.toInt() ?? 0,
        preview: j['preview']?.toString() ?? '',
        senderName: j['sender_name']?.toString() ?? '',
        senderRole: j['sender_role']?.toString() ?? '',
        isRead: j['is_read'] == true,
        createdAt: DateTime.tryParse(j['created_at']?.toString() ?? ''),
      );
}

// ═══════════════════════════════════════════════════════════════════════════
//  CHAT SOCKET  —  ws://<host>/ws/chat/<room_id>/?token=<access_token>
//
//  The ONLY thing this app uses a WebSocket for — per backend, the typing
//  indicator has no REST equivalent at all ("No REST endpoints. Nothing
//  stored in the database."), so there's no polling-based way to build it.
//  Message send/history still go through the REST endpoints in ChatService
//  above (unchanged) — but since this socket is open anyway for typing, it
//  also surfaces incoming chat.message events for instant delivery,
//  with the existing REST poll in ChatThreadScreen kept as a fallback in
//  case the socket drops (auto-reconnect is NOT implemented here — a
//  dropped socket just silently falls back to poll-only until the screen
//  is reopened).
// ═══════════════════════════════════════════════════════════════════════════
class ChatSocket {
  final int roomId;
  final String token;
  final void Function(ChatMessage message)? onMessage;
  final void Function(String userName, bool typing)? onTyping;
  final void Function()? onDisconnected;

  WebSocketChannel? _channel;
  Timer? _typingIdleTimer;
  bool _iAmTyping = false;
  bool _closedByUs = false;

  ChatSocket({
    required this.roomId,
    required this.token,
    this.onMessage,
    this.onTyping,
    this.onDisconnected,
  });

  void connect() {
    try {
      final httpBase = AppEnv.apiBaseUrl;
      final wsBase = httpBase
          .replaceFirst('https://', 'wss://')
          .replaceFirst('http://', 'ws://');
      final uri = Uri.parse('$wsBase/ws/chat/$roomId/?token=$token');
      dev.log('💬 ChatSocket connecting: $wsBase/ws/chat/$roomId/ ...');
      _channel = WebSocketChannel.connect(uri);
      // .ready completes once the connection actually opens, or throws if
      // it never does — this is the clearest signal for the single most
      // likely failure mode here: the backend's own chat doc says typing
      // "needs ASGI (Daphne)... Docker Gunicorn supports REST only." If
      // the deployed backend is Gunicorn-only, every connection attempt
      // fails right here — nothing wrong on the Flutter side to chase,
      // this needs backend to confirm Daphne/ASGI is actually what's
      // serving traffic (not just REST).
      _channel!.ready.then((_) {
        dev.log('💬 ChatSocket OPEN for room $roomId — typing + live receive are live.');
      }).catchError((e) {
        dev.log('💬 ChatSocket FAILED to open for room $roomId: $e '
            '— typing indicator will stay off; REST send/poll still work normally.');
        if (!_closedByUs) onDisconnected?.call();
      });
      _channel!.stream.listen(
        _handleRaw,
        onDone: () {
          dev.log('💬 ChatSocket closed for room $roomId');
          if (!_closedByUs) onDisconnected?.call();
        },
        onError: (e) {
          dev.log('💬 ChatSocket stream error for room $roomId: $e');
          if (!_closedByUs) onDisconnected?.call();
        },
        cancelOnError: true,
      );
    } catch (e) {
      dev.log('💬 ChatSocket connect() threw synchronously: $e');
      onDisconnected?.call();
    }
  }

  void _handleRaw(dynamic raw) {
    try {
      final j = jsonDecode(raw as String);
      if (j is! Map<String, dynamic>) return;
      switch (j['type']?.toString()) {
        case 'chat.message':
          if (j['message'] is Map) {
            onMessage?.call(
                ChatMessage.fromJson(Map<String, dynamic>.from(j['message'] as Map)));
          }
          break;
        case 'chat.typing':
          onTyping?.call(
              j['user_name']?.toString() ?? '', j['typing'] == true);
          break;
      }
    } catch (e) {
      dev.log('💬 ChatSocket bad frame: $e');
    }
  }

  void _send(Map<String, dynamic> payload) {
    try {
      _channel?.sink.add(jsonEncode(payload));
    } catch (e) {
      dev.log('💬 ChatSocket send threw: $e');
    }
  }

  /// Call on every keystroke in the message input. Sends typing:true
  /// (throttled — only on the transition, not every keystroke) and
  /// schedules typing:false after ~2s of no further keystrokes, per the
  /// backend's documented frontend rules.
  void notifyKeystroke() {
    if (!_iAmTyping) {
      _iAmTyping = true;
      _send({'type': 'chat.typing', 'typing': true});
    }
    _typingIdleTimer?.cancel();
    _typingIdleTimer = Timer(const Duration(seconds: 2), () {
      _iAmTyping = false;
      _send({'type': 'chat.typing', 'typing': false});
    });
  }

  /// Call right before/after sending a message — the backend also clears
  /// typing state automatically on chat.message, but sending it explicitly
  /// too means the "typing..." indicator on the other end disappears the
  /// instant the message is sent rather than waiting on that automatic path.
  void notifyStoppedTyping() {
    _typingIdleTimer?.cancel();
    if (_iAmTyping) {
      _iAmTyping = false;
      _send({'type': 'chat.typing', 'typing': false});
    }
  }

  void dispose() {
    _closedByUs = true;
    _typingIdleTimer?.cancel();
    try { _channel?.sink.close(); } catch (_) {}
  }
}
