import 'dart:async';
import 'package:flutter/material.dart';
import '../services/chat_service.dart';
import '../utils/mixpanel_events.dart';

import '../widgets/tx.dart';
import '../utils/mixpanel_events.dart';
// ═══════════════════════════════════════════════════════════════════════════
//  CHAT THREAD SCREEN
//
//  Opens the chat tied to one accepted WarehouseRackBooking. Shared by both
//  the farmer side (market_storage_screen.dart, ACCEPTED tab) and the
//  warehouse-manager side (warehouse_manager_screen.dart, CONFIRMED tab) —
//  which side is which is just the `myRole` param, used only to decide
//  bubble alignment (mine vs theirs) and which name to show in the app bar.
//
//  Transport: REST for history/send (unchanged), PLUS a WebSocket opened
//  just for this thread — used for the typing indicator (which per backend
//  has no REST equivalent at all: "No REST endpoints. Nothing stored in
//  the database.") and, since that socket is open anyway, for instant
//  incoming-message delivery too. The REST poll (every 4s) stays on as a
//  fallback in case the socket drops — no auto-reconnect is implemented,
//  so a dropped socket just silently falls back to poll-only until this
//  screen is reopened.
// ═══════════════════════════════════════════════════════════════════════════

class ChatThreadScreen extends StatefulWidget {
  final int bookingId;
  final String myRole; // 'farmer' | 'warehouse' — matches sender_role values
  final Map<String, String> authHeaders;
  final String? otherPartyLabel; // best-effort app-bar title while the room loads

  const ChatThreadScreen({
    super.key,
    required this.bookingId,
    required this.myRole,
    required this.authHeaders,
    this.otherPartyLabel,
  });

  @override
  State<ChatThreadScreen> createState() => _ChatThreadScreenState();
}

class _ChatThreadScreenState extends State<ChatThreadScreen> {
  static const _purple = Color(0xFFFF385C);

  ChatRoom? _room;
  List<ChatMessage> _messages = [];
  int _knownCount = 0;
  bool _loadingRoom = true;
  bool _sending = false;
  String? _roomError;
  Timer? _pollTimer;

  ChatSocket? _socket;
  String? _typingUserName;
  Timer? _typingSafetyTimer; // auto-hides "typing..." if a stray typing:false is ever missed

  final _inputCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();

  // The WS ?token= param needs the raw JWT, not the "Authorization: Bearer
  // X" header string — extracted from authHeaders so both call sites
  // (farmer/warehouse) don't need a separate param just for this.
  String? get _rawToken {
    final auth = widget.authHeaders['Authorization'];
    if (auth == null) return null;
    return auth.startsWith('Bearer ') ? auth.substring(7) : auth;
  }

  @override
  void initState() {
    super.initState();
    MixpanelEvents.trackScreenViewed(screenName: 'Chat Thread');
    _resolveRoom();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _typingSafetyTimer?.cancel();
    _socket?.dispose();
    _inputCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _resolveRoom() async {
    setState(() {
      _loadingRoom = true;
      _roomError = null;
    });
    final result = await ChatService.getRoomByBooking(
        bookingId: widget.bookingId, authHeaders: widget.authHeaders);
    if (!mounted) return;
    if (result.error != null) {
      setState(() {
        _loadingRoom = false;
        _roomError = result.error;
      });
      return;
    }
    if (result.room == null) {
      setState(() {
        _loadingRoom = false;
        _roomError = "Chat isn't available for this booking yet.";
      });
      return;
    }
    setState(() {
      _room = result.room;
      _loadingRoom = false;
    });
    await _refreshMessages(scrollToBottom: true);
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(
        const Duration(seconds: 4), (_) => _refreshMessages());

    // Clears the badge for this room's chat notifications — fire-and-forget,
    // opening the thread shouldn't be blocked on this.
    ChatService.markRoomNotificationsRead(
        roomId: _room!.id, authHeaders: widget.authHeaders);

    final token = _rawToken;
    if (token != null) {
      _socket = ChatSocket(
        roomId: _room!.id,
        token: token,
        onMessage: _handleIncomingSocketMessage,
        onTyping: _handleTypingEvent,
      )..connect();
    }
  }

  void _handleIncomingSocketMessage(ChatMessage m) {
    if (!mounted) return;
    if (_messages.any((existing) => existing.id == m.id)) return; // already have it (e.g. from our own send)
    setState(() {
      _messages = [..._messages, m];
      _knownCount = _messages.length;
    });
    _scrollToBottom();
  }

  void _handleTypingEvent(String userName, bool typing) {
    if (!mounted) return;
    _typingSafetyTimer?.cancel();
    setState(() => _typingUserName = typing ? userName : null);
    if (typing) {
      // Safety net: if a typing:false is ever dropped, don't leave the
      // indicator stuck forever.
      _typingSafetyTimer = Timer(const Duration(seconds: 6), () {
        if (mounted) setState(() => _typingUserName = null);
      });
    }
  }

  Future<void> _refreshMessages({bool scrollToBottom = false}) async {
    if (_room == null) return;
    // Ask for comfortably more than the last known total so page 1 is
    // guaranteed to be the whole conversation (see class doc comment).
    final pageSize = _knownCount > 0 ? _knownCount + 20 : 100;
    final page = await ChatService.getMessages(
        roomId: _room!.id, authHeaders: widget.authHeaders, pageSize: pageSize);
    if (!mounted) return;
    final looksLikeTransientFailure =
        page.count == 0 && page.messages.isEmpty && _knownCount > 0;
    if (looksLikeTransientFailure) {
      // getMessages() returns this same shape on a network error internally
      // — don't wipe out messages already on screen just because one poll
      // tick failed; the next tick will try again.
      return;
    }
    final grew = page.messages.length != _messages.length;
    setState(() {
      _messages = page.messages;
      _knownCount = page.count;
    });
    if (grew || scrollToBottom) _scrollToBottom();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollCtrl.hasClients) return;
      _scrollCtrl.animateTo(_scrollCtrl.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
    });
  }

  Future<void> _send() async {
    final text = _inputCtrl.text.trim();
    if (text.isEmpty || _room == null || _sending) return;
    setState(() => _sending = true);
    _inputCtrl.clear();
    _socket?.notifyStoppedTyping();
    final result = await ChatService.sendMessage(
        roomId: _room!.id, content: text, authHeaders: widget.authHeaders);
    if (!mounted) return;
    setState(() => _sending = false);
    if (result.ok) {
      await _refreshMessages(scrollToBottom: true);
    } else {
      _inputCtrl.text = text; // don't lose what they typed
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: TX(result.error ?? 'Message failed to send.'),
          backgroundColor: Colors.red));
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = _room == null
        ? (widget.otherPartyLabel ?? 'Chat')
        : (widget.myRole == 'farmer' ? _room!.warehouseName : _room!.farmerName);
    return Scaffold(
      backgroundColor: const Color(0xFFFFF5F7),
      appBar: AppBar(
        backgroundColor: _purple,
        foregroundColor: Colors.white,
        elevation: 0,
        title: TX(title.isEmpty ? 'Chat' : title,
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
      ),
      body: _loadingRoom
          ? const Center(child: CircularProgressIndicator(color: _purple))
          : _roomError != null
              ? _errorState()
              : Column(children: [
                  Expanded(
                    child: _messages.isEmpty
                        ? const Center(
                            child: TX('No messages yet — say hello 👋',
                                style: TextStyle(
                                    color: Colors.black45, fontSize: 14)))
                        : ListView.builder(
                            controller: _scrollCtrl,
                            padding: const EdgeInsets.all(14),
                            itemCount: _messages.length,
                            itemBuilder: (_, i) => _bubble(_messages[i]),
                          ),
                  ),
                  if (_typingBanner() != null) _typingBanner()!,
                  _inputBar(),
                ]),
    );
  }

  Widget? _typingBanner() {
    if (_typingUserName == null || _typingUserName!.isEmpty) return null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 6),
      child: Text('${_typingUserName!}${tr(' is typing…')}',
          style: const TextStyle(
              fontSize: 12.5, color: Colors.black45, fontStyle: FontStyle.italic)),
    );
  }

  Widget _errorState() => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const TX('💬', style: TextStyle(fontSize: 40)),
            const SizedBox(height: 10),
            TX(_roomError!,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 14, color: Colors.black54)),
            const SizedBox(height: 14),
            ElevatedButton(
                onPressed: _resolveRoom,
                style: ElevatedButton.styleFrom(
                    backgroundColor: _purple, foregroundColor: Colors.white),
                child: const TX('Retry')),
          ]),
        ),
      );

  Widget _bubble(ChatMessage m) {
    final mine = m.senderRole == widget.myRole;
    final bg = mine ? _purple : Colors.white;
    final fg = mine ? Colors.white : Colors.black87;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints:
            BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.75),
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(16),
            topRight: const Radius.circular(16),
            bottomLeft: Radius.circular(mine ? 16 : 4),
            bottomRight: Radius.circular(mine ? 4 : 16),
          ),
          boxShadow: mine
              ? null
              : [
                  BoxShadow(
                      color: Colors.black.withOpacity(0.05),
                      blurRadius: 6,
                      offset: const Offset(0, 2))
                ],
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (!mine)
            Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: TX(m.senderName.isEmpty ? 'Them' : m.senderName,
                    style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: _purple.withOpacity(0.8)))),
          TX(m.content, style: TextStyle(fontSize: 14.5, color: fg, height: 1.3)),
          const SizedBox(height: 4),
          TX(_timeLabel(m.createdAt),
              style: TextStyle(
                  fontSize: 10.5,
                  color: mine ? Colors.white70 : Colors.black38)),
        ]),
      ),
    );
  }

  String _timeLabel(DateTime? dt) {
    if (dt == null) return '';
    final local = dt.toLocal();
    final h = local.hour % 12 == 0 ? 12 : local.hour % 12;
    final m = local.minute.toString().padLeft(2, '0');
    final ampm = local.hour >= 12 ? 'PM' : 'AM';
    return '$h:$m $ampm';
  }

  Widget _inputBar() => Container(
        padding: EdgeInsets.fromLTRB(
            10, 8, 10, MediaQuery.of(context).viewInsets.bottom > 0 ? 8 : 12),
        decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(top: BorderSide(color: Color(0xFFF0F0F0)))),
        child: SafeArea(
          top: false,
          child: Row(children: [
            Expanded(
              child: TextField(
                controller: _inputCtrl,
                minLines: 1,
                maxLines: 4,
                textCapitalization: TextCapitalization.sentences,
                onChanged: (_) => _socket?.notifyKeystroke(),
                decoration: InputDecoration(
                  hintText: tr('Message...'),
                  filled: true,
                  fillColor: const Color(0xFFF5F5F5),
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16, vertical: 10),
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(24),
                      borderSide: BorderSide.none),
                ),
                onSubmitted: (_) => _send(),
              ),
            ),
            const SizedBox(width: 8),
            GestureDetector(
              onTap: _sending ? null : _send,
              child: Container(
                width: 44,
                height: 44,
                decoration:
                    const BoxDecoration(color: _purple, shape: BoxShape.circle),
                child: _sending
                    ? const Padding(
                        padding: EdgeInsets.all(12),
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.send_rounded,
                        color: Colors.white, size: 20),
              ),
            ),
          ]),
        ),
      );
}
