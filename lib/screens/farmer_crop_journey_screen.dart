import 'package:flutter/material.dart';
import '../utils/mixpanel_events.dart';
import '../services/crop_journey_service.dart';
import '../utils/mixpanel_events.dart';

const _fcPurple = Color(0xFF8247E5);
const _fcBg = Color(0xFFF7F7FA);

/// Farmer-facing database-backed journey. Batch IDs are fetched from the
/// authenticated farmer's crop registrations, never typed or fabricated.
class FarmerCropJourneyScreen extends StatefulWidget {
  const FarmerCropJourneyScreen({super.key});
  @override
  State<FarmerCropJourneyScreen> createState() => _FarmerCropJourneyScreenState();
}

class _FarmerCropJourneyScreenState extends State<FarmerCropJourneyScreen> {
  bool _loading = true;
  String? _error;
  List<Map<String,dynamic>> _batches = [];
  @override
  void initState() {
    super.initState();
    MixpanelEvents.trackScreenViewed(screenName: 'Crop Journey');
    _load();
  }
  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try { final rows = await CropJourneyService.farmerBatches(); if (mounted) setState(() { _batches = rows; _loading = false; }); }
    catch (e) { if (mounted) setState(() { _error = e.toString().replaceFirst('Exception: ', ''); _loading = false; }); }
  }
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: _fcBg,
    appBar: AppBar(title: const Text("Track Your Crop's Journey"), backgroundColor: _fcPurple, foregroundColor: Colors.white, actions: [IconButton(onPressed: _loading ? null : _load, icon: const Icon(Icons.refresh))]),
    body: _loading ? const Center(child: CircularProgressIndicator(color: _fcPurple))
      : _error != null ? _errorView()
      : _batches.isEmpty ? _emptyView()
      : RefreshIndicator(color: _fcPurple, onRefresh: _load, child: ListView.separated(padding: const EdgeInsets.all(16), itemCount: _batches.length, separatorBuilder: (_, __) => const SizedBox(height: 12), itemBuilder: (_, i) => _batchCard(_batches[i]))),
  );
  Widget _batchCard(Map<String,dynamic> b) {
    final id = (b['batch_id'] ?? b['batch_code'] ?? '').toString();
    final crop = (b['crop_name'] ?? b['crop'] ?? b['crop_type_name'] ?? 'Registered crop').toString();
    final plot = (b['plot_name'] ?? b['plot_id'] ?? b['field_name'] ?? b['crop_registration_id'] ?? '—').toString();
    final status = (b['current_journey_status'] ?? b['current_status'] ?? b['status'] ?? 'registered').toString().replaceAll('_', ' ');
    return Material(color: Colors.white, borderRadius: BorderRadius.circular(18), child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [Container(width: 42, height: 42, decoration: BoxDecoration(color: _fcPurple.withOpacity(.1), borderRadius: BorderRadius.circular(12)), child: const Icon(Icons.grass, color: _fcPurple)), const SizedBox(width: 11), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(crop, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)), Text('Plot / registration: $plot', style: const TextStyle(fontSize: 12, color: Colors.black54))]))]),
      const SizedBox(height: 12), Container(width: double.infinity, padding: const EdgeInsets.all(11), decoration: BoxDecoration(color: _fcBg, borderRadius: BorderRadius.circular(12)), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [const Text('BATCH ID', style: TextStyle(color: Colors.black54, fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 1)), const SizedBox(height: 4), SelectableText(id.isEmpty ? 'Batch ID not returned by backend' : id, style: const TextStyle(fontWeight: FontWeight.w800, color: _fcPurple))])),
      const SizedBox(height: 10), Row(children: [const Icon(Icons.route_outlined, color: _fcPurple, size: 18), const SizedBox(width: 6), Expanded(child: Text(status, style: const TextStyle(fontWeight: FontWeight.w700))), if (b['registered_quantity'] != null || b['quantity'] != null) Text('${b['registered_quantity'] ?? b['quantity']} ${b['unit'] ?? ''}', style: const TextStyle(color: Colors.black54, fontSize: 12))]),
      const SizedBox(height: 12), SizedBox(width: double.infinity, child: ElevatedButton.icon(style: ElevatedButton.styleFrom(backgroundColor: _fcPurple, foregroundColor: Colors.white), onPressed: id.isEmpty ? null : () => _openJourney(id, crop), icon: const Icon(Icons.timeline), label: const Text('View journey'))),
    ])));
  }
  Widget _errorView() => Center(child: Padding(padding: const EdgeInsets.all(28), child: Column(mainAxisSize: MainAxisSize.min, children: [const Icon(Icons.cloud_off_outlined, color: Colors.deepOrange, size: 48), const SizedBox(height: 12), const Text('Could not load your crop batches', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)), const SizedBox(height: 8), Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.black54)), const SizedBox(height: 12), ElevatedButton(onPressed: _load, child: const Text('Try again'))])));
  Widget _emptyView() => ListView(children: const [SizedBox(height: 120), Icon(Icons.grass_outlined, size: 56, color: Colors.black26), SizedBox(height: 12), Center(child: Text('No registered crop batches found', style: TextStyle(fontWeight: FontWeight.w800))), SizedBox(height: 6), Padding(padding: EdgeInsets.symmetric(horizontal: 30), child: Text('Once your crop registration is linked to a batch ID in the backend, it will appear here automatically.', textAlign: TextAlign.center, style: TextStyle(color: Colors.black54)))]);
  Future<void> _openJourney(String id, String crop) async {
    await showModalBottomSheet<void>(context: context, isScrollControlled: true, backgroundColor: Colors.transparent, builder: (_) => _FarmerJourneySheet(batchId: id, cropName: crop));
  }
}

class _FarmerJourneySheet extends StatefulWidget {
  final String batchId, cropName;
  const _FarmerJourneySheet({required this.batchId, required this.cropName});
  @override
  State<_FarmerJourneySheet> createState() => _FarmerJourneySheetState();
}
class _FarmerJourneySheetState extends State<_FarmerJourneySheet> {
  bool _loading = true;
  String? _error;
  Map<String,dynamic> _journey = {};
  @override
  void initState() {
    super.initState();
    MixpanelEvents.trackScreenViewed(screenName: 'Crop Journey');
    _load();
  }
  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try { final j = await CropJourneyService.farmerJourney(widget.batchId); if (mounted) setState(() { _journey = j; _loading = false; }); }
    catch (e) { if (mounted) setState(() { _error = e.toString().replaceFirst('Exception: ', ''); _loading = false; }); }
  }

  Future<void> _markReadyForDispatch() async {
    final quantityController = TextEditingController();
    final notesController = TextEditingController();
    String selectedUnit = 'kg';
    String? successMessage;

    final submitted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        var submitting = false;
        String? submitError;
        return StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('Ready for dispatch'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('The crop is packed and still at your farm. This does not record vehicle pickup.'),
                  const SizedBox(height: 14),
                  TextField(
                    controller: quantityController,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Quantity *',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    value: selectedUnit,
                    decoration: const InputDecoration(
                      labelText: 'Unit',
                      border: OutlineInputBorder(),
                    ),
                    items: const ['kg', 'quintal', 'qtl', 'ton', 'tons', 'tonne']
                        .map((unit) => DropdownMenuItem(value: unit, child: Text(unit)))
                        .toList(),
                    onChanged: submitting
                        ? null
                        : (value) {
                            if (value != null) {
                              setDialogState(() => selectedUnit = value);
                            }
                          },
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: notesController,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Notes (optional)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  if (submitError != null) ...[
                    const SizedBox(height: 10),
                    Text(submitError!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: submitting ? null : () => Navigator.pop(dialogContext, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: submitting
                    ? null
                    : () async {
                        final quantity = num.tryParse(quantityController.text.trim());
                        if (quantity == null || !quantity.isFinite || quantity <= 0) {
                          setDialogState(() => submitError = 'Enter a quantity greater than zero.');
                          return;
                        }
                        setDialogState(() {
                          submitting = true;
                          submitError = null;
                        });
                        try {
                          final result = await CropJourneyService.markFarmerDispatchReady(
                            batchId: widget.batchId,
                            quantity: quantity,
                            unit: selectedUnit,
                            notes: notesController.text,
                          );
                          final batchResult = result['batch'] is Map
                              ? Map<String, dynamic>.from(result['batch'])
                              : <String, dynamic>{};
                          final eventResult = result['event'] is Map
                              ? Map<String, dynamic>.from(result['event'])
                              : <String, dynamic>{};
                          final newStatus = (batchResult['current_status'] ??
                                  batchResult['current_journey_status'] ?? '')
                              .toString();
                          final eventType = (eventResult['event_type'] ?? '').toString();
                          successMessage = eventType == 'farmer_dispatch_ready' ||
                                  newStatus == 'awaiting_vehicle_pickup'
                              ? 'Ready for vehicle pickup. Your crop remains at the farm.'
                              : 'Dispatch readiness recorded. Your crop remains at the farm.';
                          if (dialogContext.mounted) {
                            Navigator.pop(dialogContext, true);
                          }
                        } catch (e) {
                          setDialogState(() {
                            submitting = false;
                            submitError = e.toString().replaceFirst('Exception: ', '');
                          });
                        }
                      },
                child: submitting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Confirm'),
              ),
            ],
          ),
        );
      },
    );

    quantityController.dispose();
    notesController.dispose();
    if (submitted == true && mounted) {
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(successMessage ?? 'Dispatch readiness recorded.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final batch = _journey['batch'] is Map ? Map<String,dynamic>.from(_journey['batch']) : _journey;
    final rawStatus = (batch['current_journey_status'] ?? batch['current_status'] ?? batch['status'] ?? 'registered').toString().trim().toLowerCase();
    final normalizedStatus = rawStatus.replaceAll(RegExp(r'[\s-]+'), '_');
    final status = rawStatus.replaceAll('_', ' ');
    final canMarkReady = const {
      'warehouse_arrangement_accepted',
      'awaiting_farmer_dispatch',
      'delayed',
    }.contains(normalizedStatus);
    final rawEvents = _journey['events'] ?? _journey['timeline'];
    final events = rawEvents is List ? rawEvents.whereType<Map>().map((e) => Map<String,dynamic>.from(e)).toList() : <Map<String,dynamic>>[];
    return DraggableScrollableSheet(initialChildSize: .85, minChildSize: .55, maxChildSize: .96, expand: false, builder: (context, scroll) => Container(decoration: const BoxDecoration(color: _fcBg, borderRadius: BorderRadius.vertical(top: Radius.circular(24))), child: Column(children: [
      Padding(padding: const EdgeInsets.fromLTRB(18, 16, 8, 12), child: Row(children: [Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(widget.cropName, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)), Text('Batch ID: ${widget.batchId}', style: const TextStyle(color: _fcPurple, fontSize: 12, fontWeight: FontWeight.w700))])), IconButton(onPressed: _load, icon: const Icon(Icons.refresh)), IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close))])),
      Expanded(child: _loading ? const Center(child: CircularProgressIndicator(color: _fcPurple)) : ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(16, 0, 16, 24), children: [
        if (_error != null) Container(padding: const EdgeInsets.all(12), margin: const EdgeInsets.only(bottom: 10), decoration: BoxDecoration(color: Colors.orange.shade50, borderRadius: BorderRadius.circular(12)), child: Text(_error!, style: TextStyle(color: Colors.orange.shade900))),
        Container(padding: const EdgeInsets.all(15), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(15)), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [const Text('CURRENT STATUS', style: TextStyle(fontSize: 10, color: Colors.black54, fontWeight: FontWeight.w800, letterSpacing: 1)), const SizedBox(height: 6), Text(status, style: const TextStyle(color: _fcPurple, fontSize: 17, fontWeight: FontWeight.w800)), if (batch['expected_onward_delivery_at'] != null || batch['expected_delivery_at'] != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Expected onward delivery: ${batch['expected_onward_delivery_at'] ?? batch['expected_delivery_at']}'))])),
        if (canMarkReady) ...[
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _markReadyForDispatch,
              icon: const Icon(Icons.inventory_2_outlined),
              label: const Text('Mark ready for dispatch'),
            ),
          ),
        ],
        const SizedBox(height: 16), const Text('Crop journey timeline', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)), const SizedBox(height: 8),
        if (events.isEmpty) const Padding(padding: EdgeInsets.all(12), child: Text('No journey events have been recorded yet.', style: TextStyle(color: Colors.black54))) else ...events.map((e) { final title = (e['event_type'] ?? e['to_status'] ?? e['status'] ?? 'Journey update').toString().replaceAll('_', ' '); final time = (e['created_at'] ?? e['event_timestamp'] ?? e['timestamp'] ?? '').toString(); final notes = (e['notes'] ?? e['description'] ?? '').toString(); final quality = e['quality_grade'] ?? e['quality']; final imgs = e['images'] ?? e['quality_images']; return Container(margin: const EdgeInsets.only(bottom: 8), padding: const EdgeInsets.all(13), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(13)), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [const Icon(Icons.check_circle_outline, color: _fcPurple), const SizedBox(width: 10), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: const TextStyle(fontWeight: FontWeight.w800)), if (time.isNotEmpty) Text(time, style: const TextStyle(fontSize: 11, color: Colors.black45)), if (notes.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(notes)), if (quality != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text('Quality: $quality', style: const TextStyle(fontWeight: FontWeight.w700))), if (imgs is List && imgs.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text('${imgs.length} inspection image(s) attached', style: const TextStyle(color: Colors.black54, fontSize: 12)))]))])); }),
      ])),
    ])));
  }
}
