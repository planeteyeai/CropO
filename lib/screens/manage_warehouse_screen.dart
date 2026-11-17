import 'package:flutter/material.dart';
import '../utils/mixpanel_events.dart';
import 'package:image_picker/image_picker.dart';
import '../services/crop_journey_service.dart';

const _mwPurple = Color(0xFF8247E5);
const _mwBg = Color(0xFFF7F7FA);

/// Warehouse-side crop journey management. All displayed records are fetched
/// from the backend; no sample/fallback farmer or batch data is fabricated.
class ManageWarehouseScreen extends StatefulWidget {
  const ManageWarehouseScreen({super.key});
  @override
  State<ManageWarehouseScreen> createState() => _ManageWarehouseScreenState();
}

class _ManageWarehouseScreenState extends State<ManageWarehouseScreen> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _relationships = [];
  String _query = '';

  @override
  void initState() {
    super.initState();
    // Track screen view
    MixpanelEvents.trackScreenViewed(screenName: 'Warehouse Management');
    
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rows = await CropJourneyService.warehouseRelationships();
      if (!mounted) return;
      setState(() {
        _relationships = rows;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  List<Map<String, dynamic>> get _filtered => _relationships.where((r) {
        if (_query.trim().isEmpty) return true;
        final farmer = _farmer(r);
        final value =
            '${farmer['name'] ?? farmer['full_name'] ?? r['farmer_name'] ?? ''} ${farmer['phone'] ?? farmer['phone_number'] ?? ''} ${r['relationship_id'] ?? r['id'] ?? ''}'
                .toLowerCase();
        return value.contains(_query.toLowerCase().trim());
      }).toList();

  Map<String, dynamic> _farmer(Map<String, dynamic> r) {
    final f = r['farmer'];
    if (f is Map) return Map<String, dynamic>.from(f);
    return <String, dynamic>{
      'name': r['farmer_name'] ?? r['full_name'],
      'phone': r['farmer_phone'] ?? r['phone']
    };
  }

  @override
  Widget build(BuildContext context) {
    final rows = _filtered;
    return Container(
      color: _mwBg,
      child: Column(children: [
        Container(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          color: Colors.white,
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                      color: _mwPurple.withOpacity(.1),
                      borderRadius: BorderRadius.circular(13)),
                  child:
                      const Icon(Icons.inventory_2_outlined, color: _mwPurple)),
              const SizedBox(width: 12),
              const Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text('Manage Warehouse',
                        style: TextStyle(
                            fontSize: 19, fontWeight: FontWeight.w800)),
                    SizedBox(height: 3),
                    Text('Track accepted crop batches and inspections',
                        style: TextStyle(color: Colors.black54, fontSize: 12)),
                  ])),
              IconButton(
                  onPressed: _loading ? null : _load,
                  icon: const Icon(Icons.refresh, color: _mwPurple)),
            ]),
            const SizedBox(height: 12),
            TextField(
                onChanged: (v) => setState(() => _query = v),
                decoration: InputDecoration(
                    hintText: 'Search accepted farmers…',
                    prefixIcon: const Icon(Icons.search),
                    isDense: true,
                    filled: true,
                    fillColor: _mwBg,
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(13),
                        borderSide: BorderSide.none))),
            const SizedBox(height: 8),
            Text(
                '${rows.length} accepted relationship${rows.length == 1 ? '' : 's'}',
                style: const TextStyle(
                    color: _mwPurple, fontWeight: FontWeight.w700)),
          ]),
        ),
        Expanded(
            child: _loading
                ? const Center(
                    child: CircularProgressIndicator(color: _mwPurple))
                : _error != null
                    ? _errorPanel()
                    : rows.isEmpty
                        ? _emptyPanel()
                        : RefreshIndicator(
                            color: _mwPurple,
                            onRefresh: _load,
                            child: ListView.separated(
                                padding: const EdgeInsets.all(14),
                                itemCount: rows.length,
                                separatorBuilder: (_, __) =>
                                    const SizedBox(height: 10),
                                itemBuilder: (_, i) =>
                                    _relationshipCard(rows[i])))),
      ]),
    );
  }

  Widget _relationshipCard(Map<String, dynamic> r) {
    final f = _farmer(r);
    final name = (f['name'] ??
            f['full_name'] ??
            '${f['first_name'] ?? ''} ${f['last_name'] ?? ''}')
        .toString()
        .trim();
    final rid = r['relationship_id'] ?? r['id'];
    final batches = (r['batches'] is List)
        ? (r['batches'] as List).length
        : (r['batch_count'] ?? 0);
    return Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: rid == null ? null : () => _openRelationship(r),
          child: Padding(
              padding: const EdgeInsets.all(15),
              child: Row(children: [
                CircleAvatar(
                    radius: 24,
                    backgroundColor: _mwPurple.withOpacity(.1),
                    child: const Icon(Icons.person_outline, color: _mwPurple)),
                const SizedBox(width: 12),
                Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Text(name.isEmpty ? 'Farmer' : name,
                          style: const TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 4),
                      Text(
                          (f['phone'] ??
                                  f['phone_number'] ??
                                  'Accepted farmer–warehouse request')
                              .toString(),
                          style: const TextStyle(
                              fontSize: 12, color: Colors.black54)),
                      const SizedBox(height: 7),
                      Wrap(spacing: 6, runSpacing: 6, children: [
                        _tag('Accepted', const Color(0xFFE7F7EC),
                            const Color(0xFF27834B)),
                        _tag('$batches batch${batches == 1 ? '' : 'es'}',
                            const Color(0xFFF0E9FF), _mwPurple),
                      ]),
                    ])),
                const Icon(Icons.chevron_right, color: Colors.black45),
              ])),
        ));
  }

  Widget _tag(String text, Color bg, Color fg) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration:
          BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
      child: Text(text,
          style:
              TextStyle(color: fg, fontSize: 11, fontWeight: FontWeight.w700)));

  Future<void> _openRelationship(Map<String, dynamic> relationship) async {
    final id = relationship['relationship_id'] ?? relationship['id'];
    if (id == null) return;
    await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (ctx) => _RelationshipBatchesSheet(
            relationship: relationship, relationshipId: id));
    if (mounted) _load();
  }

  Widget _errorPanel() => Center(
      child: Padding(
          padding: const EdgeInsets.all(26),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.cloud_off_outlined,
                size: 44, color: Colors.deepOrange),
            const SizedBox(height: 12),
            const Text('Could not load Manage Warehouse',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            const SizedBox(height: 8),
            Text(_error!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.black54)),
            const SizedBox(height: 14),
            ElevatedButton(onPressed: _load, child: const Text('Try again'))
          ])));
  Widget _emptyPanel() => ListView(children: const [
        SizedBox(height: 110),
        Icon(Icons.inventory_2_outlined, size: 54, color: Colors.black26),
        SizedBox(height: 12),
        Center(
            child: Text('No accepted farmer relationships yet',
                style: TextStyle(fontWeight: FontWeight.w800))),
        SizedBox(height: 6),
        Padding(
            padding: EdgeInsets.symmetric(horizontal: 30),
            child: Text(
                'Farmers will appear here after both the farmer and warehouse manager accept the arrangement.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.black54)))
      ]);
}

class _RelationshipBatchesSheet extends StatefulWidget {
  final Map<String, dynamic> relationship;
  final Object relationshipId;
  const _RelationshipBatchesSheet(
      {required this.relationship, required this.relationshipId});
  @override
  State<_RelationshipBatchesSheet> createState() =>
      _RelationshipBatchesSheetState();
}

class _RelationshipBatchesSheetState extends State<_RelationshipBatchesSheet> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _batches = [];
  @override
  void initState() {
    super.initState();
    // Track screen view
    MixpanelEvents.trackScreenViewed(screenName: 'Warehouse Management');
    
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final b =
          await CropJourneyService.relationshipBatches(widget.relationshipId);
      if (mounted) {
        setState(() {
          _batches = b;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceFirst('Exception: ', '');
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.relationship['farmer'];
    final farmer =
        f is Map ? Map<String, dynamic>.from(f) : <String, dynamic>{};
    final name = (farmer['name'] ??
            farmer['full_name'] ??
            widget.relationship['farmer_name'] ??
            'Farmer')
        .toString();
    return DraggableScrollableSheet(
        initialChildSize: .85,
        minChildSize: .55,
        maxChildSize: .96,
        expand: false,
        builder: (context, scroll) => Container(
            decoration: const BoxDecoration(
                color: _mwBg,
                borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
            child: Column(children: [
              Padding(
                  padding: const EdgeInsets.fromLTRB(18, 16, 8, 12),
                  child: Row(children: [
                    Expanded(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                          Text(name,
                              style: const TextStyle(
                                  fontSize: 18, fontWeight: FontWeight.w800)),
                          const Text(
                              'Crop batches for this accepted arrangement',
                              style: TextStyle(
                                  color: Colors.black54, fontSize: 12))
                        ])),
                    IconButton(
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close))
                  ])),
              Expanded(
                  child: _loading
                      ? const Center(
                          child: CircularProgressIndicator(color: _mwPurple))
                      : _error != null
                          ? Center(
                              child: Padding(
                                  padding: const EdgeInsets.all(20),
                                  child: Text(_error!,
                                      textAlign: TextAlign.center)))
                          : _batches.isEmpty
                              ? const Center(
                                  child: Text(
                                      'No crop batches are linked to this arrangement yet.'))
                              : ListView.separated(
                                  controller: scroll,
                                  padding: const EdgeInsets.all(14),
                                  itemCount: _batches.length,
                                  separatorBuilder: (_, __) =>
                                      const SizedBox(height: 10),
                                  itemBuilder: (_, i) =>
                                      _batchCard(_batches[i]))),
            ])));
  }

  Widget _batchCard(Map<String, dynamic> b) {
    final batchId =
        (b['batch_id'] ?? b['batch_code'] ?? b['id'] ?? '').toString();
    final crop = (b['crop_name'] ?? b['crop'] ?? b['crop_type_name'] ?? 'Crop')
        .toString();
    final status = (b['current_journey_status'] ??
            b['current_status'] ??
            b['status'] ??
            'registered')
        .toString()
        .replaceAll('_', ' ');
    return Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
            padding: const EdgeInsets.all(14),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                const Icon(Icons.grass, color: _mwPurple),
                const SizedBox(width: 8),
                Expanded(
                    child: Text(crop,
                        style: const TextStyle(
                            fontWeight: FontWeight.w800, fontSize: 15))),
                _statusChip(status)
              ]),
              const SizedBox(height: 8),
              Text(
                  'Batch ID: ${batchId.isEmpty ? 'Not provided by backend' : batchId}',
                  style: const TextStyle(
                      fontWeight: FontWeight.w700, fontSize: 12)),
              if (b['registered_quantity'] != null || b['quantity'] != null)
                Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                        'Quantity: ${b['registered_quantity'] ?? b['quantity']} ${b['unit'] ?? ''}',
                        style: const TextStyle(
                            color: Colors.black54, fontSize: 12))),
              const SizedBox(height: 12),
              SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                          backgroundColor: _mwPurple,
                          foregroundColor: Colors.white),
                      onPressed: batchId.isEmpty
                          ? null
                          : () => _openJourney(b, batchId),
                      icon: const Icon(Icons.route),
                      label: const Text('View crop journey & update'))),
            ])));
  }

  Widget _statusChip(String status) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
          color: _mwPurple.withOpacity(.1),
          borderRadius: BorderRadius.circular(20)),
      child: Text(status,
          style: const TextStyle(
              fontSize: 10, color: _mwPurple, fontWeight: FontWeight.w700)));
  Future<void> _openJourney(Map<String, dynamic> batch, String batchId) async {
    await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => _WarehouseJourneySheet(batch: batch, batchId: batchId));
    if (mounted) _load();
  }
}

class _WarehouseJourneySheet extends StatefulWidget {
  final Map<String, dynamic> batch;
  final String batchId;
  const _WarehouseJourneySheet({required this.batch, required this.batchId});
  @override
  State<_WarehouseJourneySheet> createState() => _WarehouseJourneySheetState();
}

class _WarehouseJourneySheetState extends State<_WarehouseJourneySheet> {
  bool _loading = true;
  bool _saving = false;
  String? _error;
  Map<String, dynamic> _journey = {};
  @override
  void initState() {
    super.initState();
    // Track screen view
    MixpanelEvents.trackScreenViewed(screenName: 'Warehouse Management');
    
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final j = await CropJourneyService.warehouseJourney(widget.batchId);
      if (mounted) {
        setState(() {
          _journey = j;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceFirst('Exception: ', '');
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final batch = _journey['batch'] is Map
        ? Map<String, dynamic>.from(_journey['batch'])
        : widget.batch;
    final status = (batch['current_journey_status'] ??
            batch['current_status'] ??
            'registered')
        .toString()
        .replaceAll('_', ' ');
    return DraggableScrollableSheet(
        initialChildSize: .9,
        minChildSize: .6,
        maxChildSize: .97,
        expand: false,
        builder: (context, scroll) => Container(
            decoration: const BoxDecoration(
                color: _mwBg,
                borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
            child: Column(children: [
              Padding(
                  padding: const EdgeInsets.fromLTRB(18, 16, 8, 12),
                  child: Row(children: [
                    Expanded(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                          Text(
                              (batch['crop_name'] ??
                                      batch['crop'] ??
                                      'Crop journey')
                                  .toString(),
                              style: const TextStyle(
                                  fontSize: 18, fontWeight: FontWeight.w800)),
                          Text('Batch ID: ${widget.batchId}',
                              style: const TextStyle(
                                  color: _mwPurple,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12))
                        ])),
                    IconButton(
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close))
                  ])),
              Expanded(
                  child: _loading
                      ? const Center(
                          child: CircularProgressIndicator(color: _mwPurple))
                      : ListView(
                          controller: scroll,
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                          children: [
                              if (_error != null) _warning(_error!),
                              _infoCard('Current journey status', status),
                              _infoCard('Registered quantity',
                                  '${batch['registered_quantity'] ?? batch['quantity'] ?? '—'} ${batch['unit'] ?? ''}'),
                              _infoCard(
                                  'Warehouse receipt',
                                  (_journey['warehouse_update'] is Map
                                      ? (_journey['warehouse_update']
                                                  ['arrived'] ==
                                              true
                                          ? 'Crops marked as arrived'
                                          : 'Awaiting arrival confirmation')
                                      : 'No warehouse receipt recorded')),
                              const SizedBox(height: 10),
                              const Text('Warehouse actions',
                                  style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w800)),
                              const SizedBox(height: 8),
                              _action(
                                  Icons.local_shipping_outlined,
                                  'Record arrival',
                                  'Confirm whether the crop reached the warehouse',
                                  _arrivalForm),
                              _action(
                                  Icons.photo_camera_back_outlined,
                                  'Upload photos & assess quality',
                                  'Attach inspection evidence and quality result',
                                  _inspectionForm),
                              _action(
                                  Icons.event_available_outlined,
                                  'Expected onward delivery',
                                  'Set the estimated delivery to the next customer',
                                  _deliveryForm),
                              const SizedBox(height: 14),
                              const Text('Journey timeline',
                                  style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w800)),
                              const SizedBox(height: 8),
                              ..._timelineWidgets(
                                  _journey['events'] ?? _journey['timeline']),
                            ])),
            ])));
  }

  Widget _infoCard(String label, String value) => Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
          color: Colors.white, borderRadius: BorderRadius.circular(13)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label,
            style: const TextStyle(fontSize: 11, color: Colors.black54)),
        const SizedBox(height: 4),
        Text(value, style: const TextStyle(fontWeight: FontWeight.w700))
      ]));
  Widget _warning(String s) => Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
          color: Colors.orange.shade50,
          borderRadius: BorderRadius.circular(12)),
      child: Text(s, style: TextStyle(color: Colors.orange.shade900)));
  Widget _action(IconData icon, String title, String subtitle,
          Future<void> Function() action) =>
      Card(
          color: Colors.white,
          elevation: 0,
          margin: const EdgeInsets.only(bottom: 8),
          child: ListTile(
              leading: Icon(icon, color: _mwPurple),
              title: Text(title,
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(subtitle, style: const TextStyle(fontSize: 12)),
              trailing: const Icon(Icons.chevron_right),
              onTap: _saving ? null : action));
  List<Widget> _timelineWidgets(dynamic raw) {
    if (raw is! List || raw.isEmpty) {
      return [
        const Padding(
            padding: EdgeInsets.all(12),
            child: Text('No journey events have been recorded yet.',
                style: TextStyle(color: Colors.black54)))
      ];
    }
    return raw.whereType<Map>().map((e) {
      final m = Map<String, dynamic>.from(e);
      final label =
          (m['event_type'] ?? m['to_status'] ?? m['status'] ?? 'Journey update')
              .toString()
              .replaceAll('_', ' ');
      final time =
          (m['created_at'] ?? m['event_timestamp'] ?? m['timestamp'] ?? '')
              .toString();
      final notes = (m['notes'] ?? m['description'] ?? '').toString();
      return Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
              color: Colors.white, borderRadius: BorderRadius.circular(12)),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Icon(Icons.check_circle_outline, color: _mwPurple, size: 20),
            const SizedBox(width: 10),
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  Text(label,
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  if (time.isNotEmpty)
                    Text(time,
                        style: const TextStyle(
                            color: Colors.black45, fontSize: 11)),
                  if (notes.isNotEmpty)
                    Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child:
                            Text(notes, style: const TextStyle(fontSize: 12)))
                ]))
          ]));
    }).toList();
  }

  Future<void> _arrivalForm() async {
    bool arrived = true;
    final qty = TextEditingController();
    final notes = TextEditingController();
    final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
            builder: (ctx, setD) => AlertDialog(
                    title: const Text('Record crop arrival'),
                    content: SingleChildScrollView(
                        child:
                            Column(mainAxisSize: MainAxisSize.min, children: [
                      const Text('Have the crops reached this warehouse?'),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<bool>(
                          value: arrived,
                          items: const [
                            DropdownMenuItem(
                                value: true, child: Text('Yes, arrived')),
                            DropdownMenuItem(
                                value: false, child: Text('No, not yet'))
                          ],
                          onChanged: (v) => setD(() => arrived = v ?? false)),
                      if (arrived)
                        TextField(
                            controller: qty,
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            decoration: const InputDecoration(
                                labelText: 'Received quantity',
                                hintText: 'e.g. 950')),
                      TextField(
                          controller: notes,
                          maxLines: 3,
                          decoration: const InputDecoration(
                              labelText: 'Notes / shortage details'))
                    ])),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(ctx, false),
                          child: const Text('Cancel')),
                      ElevatedButton(
                          onPressed: () => Navigator.pop(ctx, true),
                          child: const Text('Save'))
                    ])));
    if (ok != true) return;
    await _runSave(() => CropJourneyService.recordArrival(
        batchId: widget.batchId,
        arrived: arrived,
        actualArrival: arrived ? DateTime.now() : null,
        quantity: qty.text,
        notes: notes.text));
  }

  Future<void> _inspectionForm() async {
    String quality = 'good';
    final notes = TextEditingController();
    final qty = TextEditingController();
    final picker = ImagePicker();
    final picked = <XFile>[];
    final ok = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        builder: (ctx) => StatefulBuilder(
            builder: (ctx, setD) => Padding(
                padding: EdgeInsets.fromLTRB(
                    20, 20, 20, MediaQuery.of(ctx).viewInsets.bottom + 20),
                child: SingleChildScrollView(
                    child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      const Text('Crop quality inspection',
                          style: TextStyle(
                              fontSize: 18, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                          value: quality,
                          decoration: const InputDecoration(
                              labelText: 'Quality assessment'),
                          items: const [
                            DropdownMenuItem(
                                value: 'good', child: Text('Good')),
                            DropdownMenuItem(
                                value: 'acceptable_with_issues',
                                child: Text('Acceptable with issues')),
                            DropdownMenuItem(
                                value: 'poor', child: Text('Poor')),
                            DropdownMenuItem(
                                value: 'rejected', child: Text('Rejected'))
                          ],
                          onChanged: (v) => setD(() => quality = v ?? 'good')),
                      TextField(
                          controller: qty,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: const InputDecoration(
                              labelText: 'Received quantity (optional)')),
                      TextField(
                          controller: notes,
                          maxLines: 3,
                          decoration: const InputDecoration(
                              labelText: 'Inspection notes')),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                          onPressed: () async {
                            final files =
                                await picker.pickMultiImage(imageQuality: 82);
                            if (files.isNotEmpty) {
                              setD(() {
                                picked
                                  ..clear()
                                  ..addAll(files);
                              });
                            }
                          },
                          icon: const Icon(Icons.add_a_photo_outlined),
                          label: Text(picked.isEmpty
                              ? 'Add crop photos'
                              : '${picked.length} photo(s) selected')),
                      const SizedBox(height: 8),
                      SizedBox(
                          width: double.infinity,
                          child: ElevatedButton(
                              onPressed: () => Navigator.pop(ctx, true),
                              child: const Text('Save inspection')))
                    ])))));
    if (ok != true) return;
    final images = <({String name, List<int> bytes, String mime})>[];
    for (final file in picked) {
      final lower = file.name.toLowerCase();
      final mime = lower.endsWith('.png')
          ? 'image/png'
          : lower.endsWith('.webp')
              ? 'image/webp'
              : 'image/jpeg';
      images
          .add((name: file.name, bytes: await file.readAsBytes(), mime: mime));
    }
    await _runSave(() => CropJourneyService.saveInspection(
        batchId: widget.batchId,
        quality: quality,
        notes: notes.text,
        quantity: qty.text,
        unit: 'kg',
        images: images));
  }

  Future<void> _deliveryForm() async {
    DateTime selected = DateTime.now().add(const Duration(days: 2));
    final notes = TextEditingController();
    final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
            builder: (ctx, setD) => AlertDialog(
                    title: const Text('Expected onward delivery'),
                    content: Column(mainAxisSize: MainAxisSize.min, children: [
                      ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.calendar_month,
                              color: _mwPurple),
                          title: Text(
                              '${selected.day}/${selected.month}/${selected.year}'),
                          subtitle: const Text('Estimated delivery date'),
                          onTap: () async {
                            final d = await showDatePicker(
                                context: ctx,
                                initialDate: selected,
                                firstDate: DateTime.now(),
                                lastDate: DateTime.now()
                                    .add(const Duration(days: 365)));
                            if (d != null) {
                              setD(() => selected = DateTime(d.year, d.month,
                                  d.day, selected.hour, selected.minute));
                            }
                          }),
                      TextField(
                          controller: notes,
                          decoration: const InputDecoration(
                              labelText: 'Delivery notes'))
                    ]),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(ctx, false),
                          child: const Text('Cancel')),
                      ElevatedButton(
                          onPressed: () => Navigator.pop(ctx, true),
                          child: const Text('Save'))
                    ])));
    if (ok != true) return;
    await _runSave(() => CropJourneyService.saveDeliveryEstimate(
        batchId: widget.batchId, date: selected, notes: notes.text));
  }

  Future<void> _runSave(Future<Map<String, dynamic>> Function() save) async {
    setState(() => _saving = true);
    try {
      await save();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Crop journey updated')));
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(e.toString().replaceFirst('Exception: ', ''))));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }
}
