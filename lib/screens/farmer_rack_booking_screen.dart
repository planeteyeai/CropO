import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../config/app_env.dart';
import '../services/api_service.dart';
import '../screens/warehouse_manager_screen.dart' show WarehouseManagerService;

// ═══════════════════════════════════════════════════════════════════════════
//  FarmerRackBookingScreen
//  ─ Browse available racks (GET /warehouse/available-racks/)
//  ─ Book a rack       (POST /farmer/rack-bookings/)
//  ─ My bookings       (GET  /farmer/rack-bookings/)
//  ─ Notifications     (GET  /notifications/rack-bookings/)
// ═══════════════════════════════════════════════════════════════════════════

class FarmerRackBookingScreen extends StatefulWidget {
  const FarmerRackBookingScreen({super.key});
  @override
  State<FarmerRackBookingScreen> createState() => _FarmerRackBookingScreenState();
}

class _FarmerRackBookingScreenState extends State<FarmerRackBookingScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabCtrl;
  int _notifCount = 0;

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 3, vsync: this);
    _loadNotifCount();
  }

  Future<void> _loadNotifCount() async {
    try {
      final list = await WarehouseManagerService.getNotifications();
      final unread = list.where((n) => n['is_read'] == false).length;
      if (mounted) setState(() => _notifCount = unread);
    } catch (_) {}
  }

  @override
  void dispose() { _tabCtrl.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF6F4F0),
      body: Column(children: [
        Container(
          padding: const EdgeInsets.fromLTRB(16, 52, 16, 0),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
                colors: [Color(0xFF1B5E20), Color(0xFF2E7D32)],
                begin: Alignment.topLeft, end: Alignment.bottomRight)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              GestureDetector(
                onTap: () => Navigator.of(context).pop(),
                child: const Icon(Icons.arrow_back_rounded, color: Colors.white)),
              const SizedBox(width: 12),
              const Expanded(child: Text('Storage Rack Booking',
                  style: TextStyle(color: Colors.white,
                      fontSize: 18, fontWeight: FontWeight.w900))),
              Stack(children: [
                IconButton(
                  icon: const Icon(Icons.notifications_outlined, color: Colors.white),
                  onPressed: () { _tabCtrl.animateTo(2); _loadNotifCount(); },
                ),
                if (_notifCount > 0)
                  Positioned(right: 8, top: 8,
                    child: Container(
                      width: 16, height: 16,
                      decoration: const BoxDecoration(
                          color: Colors.red, shape: BoxShape.circle),
                      child: Center(child: Text('$_notifCount',
                          style: const TextStyle(
                              color: Colors.white, fontSize: 9,
                              fontWeight: FontWeight.w900))))),
              ]),
            ]),
            const SizedBox(height: 8),
            TabBar(
              controller: _tabCtrl,
              indicatorColor: Colors.white,
              labelColor: Colors.white,
              unselectedLabelColor: Colors.white54,
              labelStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
              tabs: [
                const Tab(text: 'AVAILABLE'),
                const Tab(text: 'MY BOOKINGS'),
                Tab(child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const Text('ALERTS'),
                  if (_notifCount > 0) ...[
                    const SizedBox(width: 4),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                      decoration: BoxDecoration(
                          color: Colors.red, borderRadius: BorderRadius.circular(8)),
                      child: Text('$_notifCount',
                          style: const TextStyle(fontSize: 9,
                              fontWeight: FontWeight.w900, color: Colors.white))),
                  ],
                ])),
              ],
            ),
          ]),
        ),
        Expanded(child: TabBarView(controller: _tabCtrl, children: [
          _AvailableRacksTab(onBookingMade: () {
            _tabCtrl.animateTo(1);
            _loadNotifCount();
          }),
          _MyBookingsTab(),
          _NotificationsTab(onRefresh: _loadNotifCount),
        ])),
      ]),
    );
  }
}

// ── Available Racks Tab ───────────────────────────────────────────────────
class _AvailableRacksTab extends StatefulWidget {
  final VoidCallback onBookingMade;
  const _AvailableRacksTab({required this.onBookingMade});
  @override State<_AvailableRacksTab> createState() => _AvailableRacksTabState();
}
class _AvailableRacksTabState extends State<_AvailableRacksTab> {
  List<Map<String,dynamic>> _racks = [];
  bool _loading = true;
  String? _error;

  @override void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      _racks = await WarehouseManagerService.getAvailableRacks();
      if (mounted) setState(() => _loading = false);
    } catch (e) {
      if (mounted) setState(() { _error = e.toString(); _loading = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator(color: Color(0xFF2E7D32)));
    if (_error != null) return _errWidget(_error!, _load);
    if (_racks.isEmpty) return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
      const Text('🏭', style: TextStyle(fontSize: 48)),
      const SizedBox(height: 12),
      const Text('No racks available right now',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Colors.black54)),
      const SizedBox(height: 6),
      const Text('Check back later', style: TextStyle(color: Colors.black38)),
      const SizedBox(height: 16),
      ElevatedButton.icon(onPressed: _load,
          icon: const Icon(Icons.refresh_rounded, size: 16),
          label: const Text('Refresh'),
          style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF2E7D32), foregroundColor: Colors.white)),
    ]));

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: _racks.length,
        itemBuilder: (_, i) {
          final rack = _racks[i];
          return _RackCard(
            rack: rack,
            onBook: () => _showBookingDialog(context, rack),
          );
        },
      ),
    );
  }

  void _showBookingDialog(BuildContext context, Map<String,dynamic> rack) {
    final noteCtrl = TextEditingController();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: Container(
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Container(width: 48, height: 48,
                decoration: BoxDecoration(
                    color: const Color(0xFF2E7D32).withOpacity(0.12),
                    borderRadius: BorderRadius.circular(12)),
                child: const Icon(Icons.warehouse_rounded, color: Color(0xFF2E7D32), size: 24)),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(rack['rack_code']?.toString() ?? '',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
                Text('${rack["warehouse_name"] ?? ""} · ${rack["warehouse_location"] ?? ""}',
                    style: const TextStyle(fontSize: 12, color: Colors.black54)),
                Text('Capacity: ${rack["capacity_tons"] ?? "--"} tons',
                    style: const TextStyle(fontSize: 11, color: Color(0xFF2E7D32),
                        fontWeight: FontWeight.w700)),
              ])),
            ]),
            const SizedBox(height: 20),
            const Text('Your Note (optional)',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
            const SizedBox(height: 8),
            TextField(
              controller: noteCtrl,
              maxLines: 3,
              decoration: InputDecoration(
                hintText: 'e.g. Need storage for 5 tons of onions',
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                filled: true, fillColor: const Color(0xFFF5F5F5),
              ),
            ),
            const SizedBox(height: 20),
            SizedBox(width: double.infinity,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF2E7D32),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14))),
                onPressed: () async {
                  Navigator.pop(context);
                  await _submitBooking(rack, noteCtrl.text.trim());
                },
                child: const Text('Submit Booking Request',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900)),
              ),
            ),
            const SizedBox(height: 8),
          ]),
        ),
      ),
    );
  }

  Future<void> _submitBooking(Map<String,dynamic> rack, String note) async {
    try {
      final res = await WarehouseManagerService.createRackBooking(
        rackId:     rack['id'] as int,
        farmerNote: note,
      );
      if (!mounted) return;
      final success = res['success'] == true;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(success
            ? '✅ Booking request sent for ${rack["rack_code"]}'
            : res['message']?.toString() ?? 'Failed to book'),
        backgroundColor: success ? const Color(0xFF2E7D32) : Colors.red,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        margin: const EdgeInsets.all(16),
      ));
      if (success) widget.onBookingMade();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error: $e'), backgroundColor: Colors.red));
    }
  }
}

// ── Rack Card ─────────────────────────────────────────────────────────────
class _RackCard extends StatelessWidget {
  final Map<String,dynamic> rack;
  final VoidCallback onBook;
  const _RackCard({required this.rack, required this.onBook});

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              width: 44, height: 44,
              decoration: BoxDecoration(
                  color: const Color(0xFF2E7D32).withOpacity(0.10),
                  borderRadius: BorderRadius.circular(10)),
              child: const Icon(Icons.warehouse_rounded,
                  color: Color(0xFF2E7D32), size: 22)),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(rack['rack_code']?.toString() ?? '',
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900)),
              Text(rack['warehouse_name']?.toString() ?? '',
                  style: const TextStyle(fontSize: 12, color: Colors.black54)),
            ])),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                  color: const Color(0xFF2E7D32).withOpacity(0.10),
                  borderRadius: BorderRadius.circular(8)),
              child: const Text('AVAILABLE',
                  style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900,
                      color: Color(0xFF2E7D32)))),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            _chip(Icons.location_on_outlined,
                rack['warehouse_location']?.toString() ?? ''),
            const SizedBox(width: 8),
            _chip(Icons.scale_rounded,
                '${rack["capacity_tons"] ?? "--"} tons'),
          ]),
          const SizedBox(height: 12),
          SizedBox(width: double.infinity,
            child: ElevatedButton(
              onPressed: onBook,
              style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF2E7D32),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12))),
              child: const Text('Request Booking',
                  style: TextStyle(fontWeight: FontWeight.w800)),
            )),
        ]),
      ),
    );
  }

  Widget _chip(IconData icon, String label) => Row(mainAxisSize: MainAxisSize.min, children: [
    Icon(icon, size: 13, color: Colors.black45),
    const SizedBox(width: 3),
    Text(label, style: const TextStyle(fontSize: 11, color: Colors.black54)),
  ]);
}

// ── My Bookings Tab ───────────────────────────────────────────────────────
class _MyBookingsTab extends StatefulWidget {
  @override State<_MyBookingsTab> createState() => _MyBookingsTabState();
}
class _MyBookingsTabState extends State<_MyBookingsTab> {
  List<Map<String,dynamic>> _bookings = [];
  bool _loading = true;
  String? _error;

  @override void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      _bookings = await WarehouseManagerService.getFarmerRackBookings();
      if (mounted) setState(() => _loading = false);
    } catch (e) {
      if (mounted) setState(() { _error = e.toString(); _loading = false; });
    }
  }

  Color _statusColor(String s) => switch (s) {
    'accepted' => const Color(0xFF2E7D32),
    'rejected' => const Color(0xFFD32F2F),
    _          => const Color(0xFFFF8F00),
  };

  IconData _statusIcon(String s) => switch (s) {
    'accepted' => Icons.check_circle_rounded,
    'rejected' => Icons.cancel_rounded,
    _          => Icons.hourglass_top_rounded,
  };

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator(color: Color(0xFF2E7D32)));
    if (_error != null) return _errWidget(_error!, _load);
    if (_bookings.isEmpty) return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
      const Text('📋', style: TextStyle(fontSize: 48)),
      const SizedBox(height: 12),
      const Text('No bookings yet',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Colors.black54)),
      const SizedBox(height: 6),
      const Text('Go to Available tab to request a rack',
          style: TextStyle(color: Colors.black38)),
    ]));

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: _bookings.length,
        itemBuilder: (_, i) {
          final b = _bookings[i];
          final status = b['status']?.toString() ?? 'pending';
          final color  = _statusColor(status);
          return Card(
            margin: const EdgeInsets.only(bottom: 12),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            elevation: 2,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Icon(_statusIcon(status), color: color, size: 28),
                  const SizedBox(width: 10),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(b['rack_code']?.toString() ?? '—',
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900)),
                    Text('${b["warehouse_name"] ?? ""} · ${b["warehouse_location"] ?? ""}',
                        style: const TextStyle(fontSize: 12, color: Colors.black54)),
                  ])),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                        color: color.withOpacity(0.12),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: color.withOpacity(0.3))),
                    child: Text(status.toUpperCase(),
                        style: TextStyle(fontSize: 10,
                            fontWeight: FontWeight.w900, color: color))),
                ]),
                if ((b['farmer_note'] ?? '').toString().isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text('Your note: ${b["farmer_note"]}',
                      style: const TextStyle(fontSize: 12, color: Colors.black45)),
                ],
                if ((b['owner_note'] ?? '').toString().isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                        color: color.withOpacity(0.06),
                        borderRadius: BorderRadius.circular(8)),
                    child: Row(children: [
                      Icon(Icons.warehouse_rounded, size: 13, color: color),
                      const SizedBox(width: 6),
                      Expanded(child: Text('Warehouse: ${b["owner_note"]}',
                          style: TextStyle(fontSize: 11, color: color,
                              fontWeight: FontWeight.w700))),
                    ]),
                  ),
                ],
                const SizedBox(height: 8),
                Text(_formatDate(b['requested_at']?.toString()),
                    style: const TextStyle(fontSize: 10, color: Colors.black38)),
              ]),
            ),
          );
        },
      ),
    );
  }

  String _formatDate(String? raw) {
    if (raw == null || raw.isEmpty) return '';
    try {
      final d = DateTime.parse(raw).toLocal();
      return 'Requested: ${d.day}/${d.month}/${d.year} ${d.hour}:${d.minute.toString().padLeft(2,'0')}';
    } catch (_) { return raw; }
  }
}

// ── Notifications Tab ─────────────────────────────────────────────────────
class _NotificationsTab extends StatefulWidget {
  final VoidCallback onRefresh;
  const _NotificationsTab({required this.onRefresh});
  @override State<_NotificationsTab> createState() => _NotificationsTabState();
}
class _NotificationsTabState extends State<_NotificationsTab> {
  List<Map<String,dynamic>> _notifs = [];
  bool _loading = true;
  String? _error;

  @override void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      _notifs = await WarehouseManagerService.getNotifications();
      if (mounted) { setState(() => _loading = false); widget.onRefresh(); }
    } catch (e) {
      if (mounted) setState(() { _error = e.toString(); _loading = false; });
    }
  }

  Color _notifColor(String type) => type.contains('accept')
      ? const Color(0xFF2E7D32) : type.contains('reject')
      ? const Color(0xFFD32F2F) : const Color(0xFF0288D1);

  IconData _notifIcon(String type) => type.contains('accept')
      ? Icons.check_circle_rounded : type.contains('reject')
      ? Icons.cancel_rounded : Icons.notifications_rounded;

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator(color: Color(0xFF2E7D32)));
    if (_error != null) return _errWidget(_error!, _load);
    if (_notifs.isEmpty) return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
      const Text('🔔', style: TextStyle(fontSize: 48)),
      const SizedBox(height: 12),
      const Text('No notifications yet',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Colors.black54)),
    ]));

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: _notifs.length,
        itemBuilder: (_, i) {
          final n    = _notifs[i];
          final type = n['notification_type']?.toString() ?? '';
          final read = n['is_read'] == true;
          final color = _notifColor(type);
          return Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: read ? Colors.white : color.withOpacity(0.05),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                  color: read ? Colors.grey.shade200 : color.withOpacity(0.25)),
              boxShadow: [BoxShadow(
                  color: Colors.black.withOpacity(0.04),
                  blurRadius: 6, offset: const Offset(0, 2))],
            ),
            child: Row(children: [
              Container(
                width: 40, height: 40,
                decoration: BoxDecoration(
                    color: color.withOpacity(0.12),
                    shape: BoxShape.circle),
                child: Icon(_notifIcon(type), color: color, size: 20)),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(n['message']?.toString() ?? '',
                    style: TextStyle(fontSize: 13,
                        fontWeight: read ? FontWeight.w500 : FontWeight.w800,
                        color: Colors.black87)),
                const SizedBox(height: 3),
                Text(_formatDate(n['created_at']?.toString()),
                    style: const TextStyle(fontSize: 10, color: Colors.black38)),
              ])),
              if (!read)
                Container(width: 8, height: 8,
                    decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
            ]),
          );
        },
      ),
    );
  }

  String _formatDate(String? raw) {
    if (raw == null || raw.isEmpty) return '';
    try {
      final d = DateTime.parse(raw).toLocal();
      return '${d.day}/${d.month}/${d.year} ${d.hour}:${d.minute.toString().padLeft(2,'0')}';
    } catch (_) { return raw ?? ''; }
  }
}

// ── Helpers ───────────────────────────────────────────────────────────────
Widget _errWidget(String err, VoidCallback onRetry) => Center(child: Padding(
  padding: const EdgeInsets.all(32),
  child: Column(mainAxisSize: MainAxisSize.min, children: [
    const Text('⚠️', style: TextStyle(fontSize: 48)),
    const SizedBox(height: 12),
    Text(err, textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 12, color: Colors.black45)),
    const SizedBox(height: 16),
    ElevatedButton.icon(onPressed: onRetry,
        icon: const Icon(Icons.refresh_rounded, size: 16),
        label: const Text('Retry'),
        style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF2E7D32),
            foregroundColor: Colors.white)),
  ])));
