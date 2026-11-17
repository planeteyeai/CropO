import 'package:flutter/material.dart';
import '../utils/mixpanel_events.dart';
import '../services/api_service.dart';
import '../utils/vehicle_helpers.dart';
import '../widgets/crop_batch_dropdown.dart';

import '../widgets/tx.dart';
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
    // Track screen view
    MixpanelEvents.trackScreenViewed(screenName: 'Rack Booking');
    
    _tabCtrl = TabController(length: 2, vsync: this);
    _loadNotifCount();
  }

  Future<void> _loadNotifCount() async {
    try {
      final list = await ApiService.getFarmerNotifications();
      final unread = list.where((n) => n['is_read'] == false).length;
      if (mounted) setState(() => _notifCount = unread);
    } catch (_) {}
  }

  void _openNotifications() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _VehicleNotificationsSheet(onRead: _loadNotifCount),
    );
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
                colors: [Color(0xFF1565C0), Color(0xFF1976D2)],
                begin: Alignment.topLeft, end: Alignment.bottomRight)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              GestureDetector(
                onTap: () => Navigator.of(context).pop(),
                child: const Icon(Icons.arrow_back_rounded, color: Colors.white)),
              const SizedBox(width: 12),
              const Expanded(child: TX('Vehicle Booking',
                  style: TextStyle(color: Colors.white,
                      fontSize: 18, fontWeight: FontWeight.w900))),
              // Bell icon — shows alert count, opens notifications sheet
              Stack(children: [
                IconButton(
                  icon: const Icon(Icons.notifications_outlined, color: Colors.white),
                  onPressed: _openNotifications,
                ),
                if (_notifCount > 0)
                  Positioned(right: 8, top: 8,
                    child: Container(
                      width: 16, height: 16,
                      decoration: const BoxDecoration(
                          color: Colors.red, shape: BoxShape.circle),
                      child: Center(child: TX('$_notifCount',
                          style: const TextStyle(
                              color: Colors.white, fontSize: 12,
                              fontWeight: FontWeight.w900))))),
              ]),
            ]),
            const SizedBox(height: 8),
            TabBar(
              controller: _tabCtrl,
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              indicatorColor: Colors.white,
              labelColor: Colors.white,
              unselectedLabelColor: Colors.white54,
              labelStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
              tabs: [
                Tab(text: tr('VEHICLES')),
                Tab(text: tr('MY BOOKINGS')),
              ],
            ),
          ]),
        ),
        Expanded(child: TabBarView(controller: _tabCtrl, children: [
          _AvailableVehiclesTab(onBookingMade: () {
            _tabCtrl.animateTo(1);
            _loadNotifCount();
          }),
          _MyBookingsTab(),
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

  @override void initState() { super.initState();
    // Track screen view
    MixpanelEvents.trackScreenViewed(screenName: 'Rack Booking');
     _load(); }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      _racks = await ApiService.getAvailableRacks();
      if (mounted) setState(() => _loading = false);
    } catch (e) {
      if (mounted) setState(() { _error = e.toString(); _loading = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator(color: Color(0xFF2E7D32)));
    if (_error != null) return _errWidget(_error!, _load);
    if (_racks.isEmpty) {
      return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
      const TX('🏭', style: TextStyle(fontSize: 48)),
      const SizedBox(height: 12),
      const TX('No racks available right now',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Colors.black54)),
      const SizedBox(height: 6),
      const TX('Check back later', style: TextStyle(color: Colors.black38)),
      const SizedBox(height: 16),
      ElevatedButton.icon(onPressed: _load,
          icon: const Icon(Icons.refresh_rounded, size: 16),
          label: const TX('Refresh'),
          style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF2E7D32), foregroundColor: Colors.white)),
    ]));
    }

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
    String? selectedBatchId;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSheetState) => Padding(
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
                TX(rack['rack_code']?.toString() ?? '',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
                TX('${rack["warehouse_name"] ?? ""} · ${rack["warehouse_location"] ?? ""}',
                    style: const TextStyle(fontSize: 14, color: Colors.black54)),
                Text('${tr('Capacity: ')}${rack["capacity_tons"] ?? "--"}${tr(' tons')}',
                    style: const TextStyle(fontSize: 13, color: Color(0xFF2E7D32),
                        fontWeight: FontWeight.w700)),
              ])),
            ]),
            const SizedBox(height: 20),
            CropBatchDropdown(
              value: selectedBatchId,
              onChanged: (value) =>
                  setSheetState(() => selectedBatchId = value),
            ),
            const SizedBox(height: 12),
            const TX('Your Note (optional)',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
            const SizedBox(height: 8),
            TextField(
              controller: noteCtrl,
              maxLines: 3,
              decoration: InputDecoration(
                hintText: tr('e.g. Need storage for 5 tons of onions'),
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
                onPressed: selectedBatchId == null
                    ? null
                    : () async {
                        Navigator.pop(ctx);
                        await _submitBooking(
                          rack,
                          noteCtrl.text.trim(),
                          selectedBatchId!,
                        );
                      },
                child: const TX('Submit Booking Request',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900)),
              ),
            ),
            const SizedBox(height: 8),
          ]),
        ),
      )),
    );
  }

  Future<void> _submitBooking(
      Map<String,dynamic> rack, String note, String batchId) async {
    try {
      final res = await ApiService.createRackBooking(
        rackId:     rack['id'] as int,
        farmerNote: note,
        batchId: batchId,
      );
      if (!mounted) return;
      final success = res['success'] == true;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: TX(success
            ? '✅ Booking request sent for ${rack["rack_code"]}'
            : res['message']?.toString() ?? 'Failed to book'),
        backgroundColor: success ? const Color(0xFF2E7D32) : Colors.red,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        margin: const EdgeInsets.all(16),
      ));
      if (success) widget.onBookingMade();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${tr('Error: ')}$e'), backgroundColor: Colors.red));
      }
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
              TX(rack['rack_code']?.toString() ?? '',
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900)),
              TX(rack['warehouse_name']?.toString() ?? '',
                  style: const TextStyle(fontSize: 14, color: Colors.black54)),
            ])),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                  color: const Color(0xFF2E7D32).withOpacity(0.10),
                  borderRadius: BorderRadius.circular(8)),
              child: const TX('AVAILABLE',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900,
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
              child: const TX('Request Booking',
                  style: TextStyle(fontWeight: FontWeight.w800)),
            )),
        ]),
      ),
    );
  }

  Widget _chip(IconData icon, String label) => Row(mainAxisSize: MainAxisSize.min, children: [
    Icon(icon, size: 13, color: Colors.black45),
    const SizedBox(width: 3),
    TX(label, style: const TextStyle(fontSize: 13, color: Colors.black54)),
  ]);
}

// ── Available Vehicles Tab ────────────────────────────────────────────────
class _AvailableVehiclesTab extends StatefulWidget {
  final VoidCallback onBookingMade;
  const _AvailableVehiclesTab({required this.onBookingMade});
  @override
  State<_AvailableVehiclesTab> createState() => _AvailableVehiclesTabState();
}

class _AvailableVehiclesTabState extends State<_AvailableVehiclesTab> {
  static const _green = Color(0xFF2E7D32);
  List<Map<String,dynamic>> _vehicles = [];
  bool _loading = true;
  String? _error;
  int? _booking;

  @override void initState() { super.initState();
    // Track screen view
    MixpanelEvents.trackScreenViewed(screenName: 'Rack Booking');
     _load(); }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      _vehicles = await ApiService.getAvailableVehicles();
      if (mounted) setState(() => _loading = false);
    } catch (e) {
      if (mounted) {
        setState(() {
        _error = ApiService.friendlyError(e); _loading = false; });
      }
    }
  }

  Future<void> _book(Map<String,dynamic> v) async {
    final result = await showModalBottomSheet<Map<String,String>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _VehicleBookingFormSheet(vehicle: v),
    );
    if (result == null) return;

    final assetId = (v['asset_id'] is num) ? (v['asset_id'] as num).toInt() : null;
    final assetType = v['asset_type']?.toString() ?? 'warehouse';
    final vehicleNumber = v['vehicle_number']?.toString() ?? '';
    if (assetId == null) {
      _toast('This vehicle is missing an asset id.', isError: true);
      return;
    }
    setState(() => _booking = assetId);
    try {
      await ApiService.createVehicleBooking(
        assetType: assetType,
        assetId: assetId,
        vehicleNumber: vehicleNumber,
        bookingDate: result['date']!,
        startTime: result['from']!,
        endTime: result['to']!,
        farmerNote: result['note'] ?? '',
        batchId: result['batch_id']!,
      );
      if (!mounted) return;
      _toast('Booking request sent!');
      widget.onBookingMade();
    } catch (e) {
      if (mounted) _toast(ApiService.friendlyError(e), isError: true);
    } finally {
      if (mounted) setState(() => _booking = null);
    }
  }

  void _toast(String msg, {bool isError = false}) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: TX(msg),
        backgroundColor: isError ? Colors.red : _green));

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(color: _green));
    }
    if (_error != null) return _errWidget(_error!, _load);
    if (_vehicles.isEmpty) {
      return const Center(child: Column(
      mainAxisSize: MainAxisSize.min, children: [
      TX('🚚', style: TextStyle(fontSize: 48)),
      SizedBox(height: 12),
      TX('No vehicles available right now',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700,
              color: Colors.black54)),
    ]));
    }

    return RefreshIndicator(
      onRefresh: _load,
      color: _green,
      child: ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: _vehicles.length,
        itemBuilder: (_, i) => _vehicleCard(_vehicles[i]),
      ),
    );
  }

  Widget _vehicleCard(Map<String,dynamic> v) {
    final number = v['vehicle_number']?.toString() ?? '—';
    final cat = v['vehicle_category']?.toString() ?? '';
    final owner = v['owner_name']?.toString() ?? '';
    final date = v['available_date']?.toString() ?? '';
    final from = v['available_from']?.toString() ?? '';
    final to = v['available_to']?.toString() ?? '';
    final assetId = (v['asset_id'] is num) ? (v['asset_id'] as num).toInt() : null;
    final busy = _booking != null && _booking == assetId;

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(width: 46, height: 46,
              decoration: BoxDecoration(color: _green.withOpacity(0.10),
                  borderRadius: BorderRadius.circular(12)),
              child: Icon(vehicleCategoryIcon(cat), color: _green, size: 24)),
            const SizedBox(width: 12),
            Expanded(child: Column(
              crossAxisAlignment: CrossAxisAlignment.start, children: [
              TX(number, style: const TextStyle(fontSize: 16,
                  fontWeight: FontWeight.w900, letterSpacing: 0.5)),
              TX(vehicleCategoryLabel(cat),
                  style: const TextStyle(fontSize: 14, color: Colors.black54)),
            ])),
          ]),
          const SizedBox(height: 10),
          if (owner.isNotEmpty)
            _infoRow(Icons.warehouse_rounded, owner),
          if (date.isNotEmpty)
            _infoRow(Icons.event_available_rounded,
                '$date  ·  $from – $to'),
          const SizedBox(height: 12),
          SizedBox(width: double.infinity, child: ElevatedButton.icon(
            onPressed: busy ? null : () => _book(v),
            style: ElevatedButton.styleFrom(backgroundColor: _green,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 12),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12))),
            icon: busy
                ? const SizedBox(width: 16, height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.local_shipping_rounded, size: 18),
            label: TX(busy ? 'Booking…' : 'Book this vehicle',
                style: const TextStyle(fontWeight: FontWeight.w800)),
          )),
        ]),
      ),
    );
  }

  Widget _infoRow(IconData icon, String text) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Row(children: [
      Icon(icon, size: 14, color: Colors.black38),
      const SizedBox(width: 8),
      Expanded(child: TX(text, style: const TextStyle(
          fontSize: 14, color: Colors.black54))),
    ]));
}

// ── Vehicle booking form (date/time/note) → returns picked values ──────────
class _VehicleBookingFormSheet extends StatefulWidget {
  final Map<String,dynamic> vehicle;
  const _VehicleBookingFormSheet({required this.vehicle});
  @override
  State<_VehicleBookingFormSheet> createState() => _VehicleBookingFormSheetState();
}

class _VehicleBookingFormSheetState extends State<_VehicleBookingFormSheet> {
  static const _green = Color(0xFF2E7D32);
  late DateTime _date;
  TimeOfDay _from = const TimeOfDay(hour: 10, minute: 0);
  TimeOfDay _to = const TimeOfDay(hour: 12, minute: 0);
  final _noteCtrl = TextEditingController();
  String? _batchId;

  @override
  void initState() {
    super.initState();
    // Track screen view
    MixpanelEvents.trackScreenViewed(screenName: 'Rack Booking');
    
    final avail = widget.vehicle['available_date']?.toString();
    _date = DateTime.tryParse(avail ?? '') ?? DateTime.now();
  }

  @override
  void dispose() { _noteCtrl.dispose(); super.dispose(); }

  String _d(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2,'0')}-${d.day.toString().padLeft(2,'0')}';
  String _t(TimeOfDay t) =>
      '${t.hour.toString().padLeft(2,'0')}:${t.minute.toString().padLeft(2,'0')}:00';

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    final number = widget.vehicle['vehicle_number']?.toString() ?? '';
    return Container(
      decoration: const BoxDecoration(color: Color(0xFFF6F4F0),
        borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + bottom),
      child: SafeArea(top: false, child: Column(
        mainAxisSize: MainAxisSize.min, children: [
        Center(child: Container(
          margin: const EdgeInsets.only(bottom: 14),
          width: 40, height: 4,
          decoration: BoxDecoration(color: Colors.grey.shade400,
              borderRadius: BorderRadius.circular(2)))),
        Row(children: [
          const Icon(Icons.local_shipping_rounded, color: _green),
          const SizedBox(width: 8),
          Expanded(child: Text('${tr('Book ')}$number',
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900,
                  color: Color(0xFF1B5E20)))),
          IconButton(icon: const Icon(Icons.close_rounded),
              onPressed: () => Navigator.pop(context)),
        ]),
        const SizedBox(height: 8),
        _tile(Icons.calendar_today_rounded, 'Date', _d(_date), () async {
          final p = await showDatePicker(context: context, initialDate: _date,
            firstDate: DateTime.now().subtract(const Duration(days: 1)),
            lastDate: DateTime.now().add(const Duration(days: 365)));
          if (p != null) setState(() => _date = p);
        }),
        _tile(Icons.schedule_rounded, 'From', _from.format(context), () async {
          final p = await showTimePicker(context: context, initialTime: _from);
          if (p != null) setState(() => _from = p);
        }),
        _tile(Icons.schedule_outlined, 'To', _to.format(context), () async {
          final p = await showTimePicker(context: context, initialTime: _to);
          if (p != null) setState(() => _to = p);
        }),
        const SizedBox(height: 4),
        CropBatchDropdown(
          value: _batchId,
          onChanged: (value) => setState(() => _batchId = value),
        ),
        const SizedBox(height: 10),
        TextField(controller: _noteCtrl, maxLines: 2,
          decoration: InputDecoration(
            labelText: tr('Note (optional)'),
            filled: true, fillColor: Colors.white,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)))),
        const SizedBox(height: 16),
        SizedBox(width: double.infinity, child: ElevatedButton(
          onPressed: _batchId == null ? null : () => Navigator.pop(context, {
            'date': _d(_date), 'from': _t(_from), 'to': _t(_to),
            'note': _noteCtrl.text.trim(),
            'batch_id': _batchId!,
          }),
          style: ElevatedButton.styleFrom(backgroundColor: _green,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(vertical: 16),
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14))),
          child: const TX('Send booking request',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)))),
      ])),
    );
  }

  Widget _tile(IconData icon, String label, String value, VoidCallback onTap) =>
    Padding(padding: const EdgeInsets.only(bottom: 10),
      child: InkWell(onTap: onTap, borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          decoration: BoxDecoration(color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.grey.shade200)),
          child: Row(children: [
            Icon(icon, size: 18, color: _green),
            const SizedBox(width: 12),
            TX(label, style: const TextStyle(fontWeight: FontWeight.w600,
                color: Color(0xFF1B5E20))),
            const Spacer(),
            TX(value, style: const TextStyle(fontWeight: FontWeight.w800)),
            const Icon(Icons.chevron_right_rounded, color: Colors.grey),
          ]))));
}

// ── My Bookings Tab ───────────────────────────────────────────────────────
class _MyBookingsTab extends StatefulWidget {
  @override State<_MyBookingsTab> createState() => _MyBookingsTabState();
}
class _MyBookingsTabState extends State<_MyBookingsTab> {
  static const _blue = Color(0xFF1976D2);
  List<Map<String,dynamic>> _bookings = [];
  bool _loading = true;
  String? _error;

  @override void initState() { super.initState();
    // Track screen view
    MixpanelEvents.trackScreenViewed(screenName: 'Rack Booking');
     _load(); }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final vehicles = await ApiService.getFarmerVehicleBookings();
      _bookings = vehicles.map((v) => {...v, '_kind': 'vehicle'}).toList();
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
    if (_bookings.isEmpty) {
      return const Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
      TX('🚛', style: TextStyle(fontSize: 48)),
      SizedBox(height: 12),
      TX('No vehicle bookings yet',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Colors.black54)),
      SizedBox(height: 6),
      TX('Go to Vehicles tab to book a vehicle',
          style: TextStyle(color: Colors.black38)),
    ]));
    }

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: _bookings.length,
        itemBuilder: (_, i) {
          final b = _bookings[i];
          final status = b['status']?.toString() ?? 'pending';
          final color  = _statusColor(status);
          final isVehicle = b['_kind'] == 'vehicle';
          final title = isVehicle
              ? (b['vehicle_number']?.toString() ?? '—')
              : (b['rack_code']?.toString() ?? '—');
          final subtitle = isVehicle
              ? '${vehicleCategoryLabel(b["vehicle_category"]?.toString() ?? "")} · ${b["provider_name"] ?? ""}'
              : '${b["warehouse_name"] ?? ""} · ${b["warehouse_location"] ?? ""}';
          final providerNote = isVehicle
              ? (b['provider_note'] ?? '').toString()
              : (b['owner_note'] ?? '').toString();
          final leadIcon = isVehicle
              ? vehicleCategoryIcon(b['vehicle_category']?.toString() ?? '')
              : _statusIcon(status);
          final whenLine = isVehicle
              ? 'Booking: ${b["booking_date"] ?? ""}  ${b["start_time"] ?? ""}–${b["end_time"] ?? ""}'
              : _formatDate(b['requested_at']?.toString());
          return Card(
            margin: const EdgeInsets.only(bottom: 12),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            elevation: 2,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Icon(leadIcon, color: color, size: 28),
                  const SizedBox(width: 10),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      if (isVehicle)
                        Container(
                          margin: const EdgeInsets.only(right: 6),
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: const Color(0xFF2E7D32).withOpacity(0.12),
                            borderRadius: BorderRadius.circular(6)),
                          child: const TX('VEHICLE', style: TextStyle(fontSize: 11,
                              fontWeight: FontWeight.w900, color: Color(0xFF2E7D32)))),
                      Flexible(child: TX(title,
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900))),
                    ]),
                    TX(subtitle,
                        style: const TextStyle(fontSize: 14, color: Colors.black54)),
                  ])),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                        color: color.withOpacity(0.12),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: color.withOpacity(0.3))),
                    child: TX(status.toUpperCase(),
                        style: TextStyle(fontSize: 12,
                            fontWeight: FontWeight.w900, color: color))),
                ]),
                if ((b['farmer_note'] ?? '').toString().isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text('${tr('Your note: ')}${b["farmer_note"]}',
                      style: const TextStyle(fontSize: 14, color: Colors.black45)),
                ],
                if (providerNote.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                        color: color.withOpacity(0.06),
                        borderRadius: BorderRadius.circular(8)),
                    child: Row(children: [
                      Icon(isVehicle ? Icons.local_shipping_rounded
                          : Icons.warehouse_rounded, size: 13, color: color),
                      const SizedBox(width: 6),
                      Expanded(child: Text('${tr('Provider: ')}$providerNote',
                          style: TextStyle(fontSize: 13, color: color,
                              fontWeight: FontWeight.w700))),
                    ]),
                  ),
                ],
                // ── Decision notification banner ───────────────────────
                if (status == 'accepted' || status == 'rejected') ...[
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: status == 'accepted'
                          ? const Color(0xFFE8F5E9) : const Color(0xFFFFEBEE),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: status == 'accepted'
                            ? const Color(0xFF2E7D32) : const Color(0xFFD32F2F),
                        width: 1.2)),
                    child: Row(children: [
                      TX(status == 'accepted' ? '🎉' : '❌',
                          style: const TextStyle(fontSize: 20)),
                      const SizedBox(width: 8),
                      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        TX(
                          status == 'accepted'
                              ? 'Booking Accepted!'
                              : 'Booking Rejected',
                          style: TextStyle(
                            fontSize: 14, fontWeight: FontWeight.w900,
                            color: status == 'accepted'
                                ? const Color(0xFF1B5E20)
                                : const Color(0xFFB71C1C))),
                        const SizedBox(height: 2),
                        TX(
                          status == 'accepted'
                              ? (providerNote.isNotEmpty
                                  ? providerNote
                                  : 'The warehouse has confirmed your vehicle booking.')
                              : (providerNote.isNotEmpty
                                  ? providerNote
                                  : 'The warehouse was unable to fulfil your request.'),
                          style: TextStyle(
                            fontSize: 13, height: 1.4,
                            color: status == 'accepted'
                                ? const Color(0xFF2E7D32)
                                : const Color(0xFFD32F2F))),
                      ])),
                    ]),
                  ),
                ],
                const SizedBox(height: 8),
                TX(whenLine,
                    style: const TextStyle(fontSize: 12, color: Colors.black38)),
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

  @override void initState() { super.initState();
    // Track screen view
    MixpanelEvents.trackScreenViewed(screenName: 'Rack Booking');
     _load(); }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      _notifs = await ApiService.getFarmerNotifications();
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
    if (_notifs.isEmpty) {
      return const Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
      TX('🔔', style: TextStyle(fontSize: 48)),
      SizedBox(height: 12),
      TX('No notifications yet',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Colors.black54)),
    ]));
    }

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
                TX(n['message']?.toString() ?? '',
                    style: TextStyle(fontSize: 14,
                        fontWeight: read ? FontWeight.w500 : FontWeight.w800,
                        color: Colors.black87)),
                const SizedBox(height: 3),
                TX(_formatDate(n['created_at']?.toString()),
                    style: const TextStyle(fontSize: 12, color: Colors.black38)),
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

// ── Vehicle-only notifications bottom sheet (opened via bell icon) ────────
class _VehicleNotificationsSheet extends StatefulWidget {
  final VoidCallback onRead;
  const _VehicleNotificationsSheet({required this.onRead});
  @override State<_VehicleNotificationsSheet> createState() => _VehicleNotificationsSheetState();
}

class _VehicleNotificationsSheetState extends State<_VehicleNotificationsSheet> {
  static const _blue = Color(0xFF1976D2);
  List<Map<String,dynamic>> _notifs = [];
  bool _loading = true;
  String? _error;

  @override void initState() { super.initState();
    // Track screen view
    MixpanelEvents.trackScreenViewed(screenName: 'Rack Booking');
     _load(); }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      _notifs = await ApiService.getFarmerNotifications();
      if (mounted) { setState(() => _loading = false); widget.onRead(); }
    } catch (e) {
      if (mounted) setState(() { _error = e.toString(); _loading = false; });
    }
  }

  Color _notifColor(String type) => type.contains('accept')
      ? const Color(0xFF2E7D32) : type.contains('reject')
      ? const Color(0xFFD32F2F) : _blue;

  IconData _notifIcon(String type) => type.contains('accept')
      ? Icons.check_circle_rounded : type.contains('reject')
      ? Icons.cancel_rounded : Icons.notifications_rounded;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: MediaQuery.of(context).size.height * 0.70,
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      child: Column(children: [
        const SizedBox(height: 12),
        Container(width: 40, height: 4,
            decoration: BoxDecoration(color: Colors.grey.shade300,
                borderRadius: BorderRadius.circular(2))),
        const SizedBox(height: 16),
        const Padding(padding: EdgeInsets.symmetric(horizontal: 20),
          child: Row(children: [
            Icon(Icons.notifications_rounded, color: _blue, size: 24),
            SizedBox(width: 10),
            Expanded(child: TX('Vehicle Booking Alerts',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900,
                    color: Color(0xFF1A1A2E)))),
          ])),
        const SizedBox(height: 12),
        const Divider(height: 1),
        Expanded(child: _loading
            ? const Center(child: CircularProgressIndicator(color: _blue))
            : _error != null
              ? Center(child: TX(_error!, style: const TextStyle(color: Colors.red)))
              : _notifs.isEmpty
                ? const Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                    TX('🔔', style: TextStyle(fontSize: 40)),
                    SizedBox(height: 8),
                    TX('No notifications yet',
                        style: TextStyle(fontSize: 15, color: Colors.black45,
                            fontWeight: FontWeight.w700)),
                  ]))
                : RefreshIndicator(
                    onRefresh: _load,
                    color: _blue,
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
                            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                              TX(n['message']?.toString() ?? '',
                                  style: TextStyle(fontSize: 14,
                                      fontWeight: read ? FontWeight.w500 : FontWeight.w800,
                                      color: Colors.black87)),
                              const SizedBox(height: 3),
                              TX(_formatDate(n['created_at']?.toString()),
                                  style: const TextStyle(fontSize: 12, color: Colors.black38)),
                            ])),
                            if (!read)
                              Container(width: 8, height: 8,
                                  decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
                          ]),
                        );
                      },
                    ))),
      ]),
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
    const TX('⚠️', style: TextStyle(fontSize: 48)),
    const SizedBox(height: 12),
    TX(err, textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 14, color: Colors.black45)),
    const SizedBox(height: 16),
    ElevatedButton.icon(onPressed: onRetry,
        icon: const Icon(Icons.refresh_rounded, size: 16),
        label: const TX('Retry'),
        style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF2E7D32),
            foregroundColor: Colors.white)),
  ])));
