import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../constants/app_constants.dart' show AppColors;
import '../services/shipment_service.dart';
import '../services/crop_journey_service.dart';
import '../widgets/photo_picker_field.dart' show PhotoUploadService;
import '../widgets/tx.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  SHIPMENT EVENT SHEETS
//
//  Four bottom sheets, one per write action in the Shipment Workflow:
//  Quality Check (Part A2/A3), Physical Pickup / Warehouse Arrival / Retail
//  Release (Part B1-B3). Each is role-agnostic by design — the CALLER
//  decides which bearer token to submit with (ApiService.accessToken,
//  WarehouseManagerService.token, WholesalerService.token, or
//  TransportService.token), since more than one role can legitimately open
//  the same sheet (e.g. pickup: farmer, transport, or warehouse).
//
//  Every POST that returns 201/200 here only means "saved and queued" —
//  not blockchain-confirmed — so each sheet shows that distinction back to
//  the person submitting it rather than implying the job is fully done.
// ═══════════════════════════════════════════════════════════════════════════

typedef TokenProvider = String? Function();

Future<T?> _showSheet<T>(BuildContext context, Widget child) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
      child: child,
    ),
  );
}

// ── Shared small building blocks ────────────────────────────────────────

class _SheetHeader extends StatelessWidget {
  final String emoji;
  final String title;
  final String subtitle;
  const _SheetHeader({required this.emoji, required this.title, required this.subtitle});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 22, 22, 4),
      child: Row(children: [
        Text(emoji, style: const TextStyle(fontSize: 22)),
        const SizedBox(width: 10),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          TX(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Color(0xFF1B1B1B))),
          TX(subtitle, style: TextStyle(fontSize: 12, color: Colors.grey.shade500)),
        ])),
      ]),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  final String text;
  const _FieldLabel(this.text);
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 6, top: 14),
        child: TX(text, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Colors.grey.shade700)),
      );
}

InputDecoration _fieldDecoration({String? hint}) => InputDecoration(
      isDense: true,
      hintText: hint,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: Colors.grey.shade300)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: Colors.grey.shade300)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: AppColors.primary)),
    );

class _DateTimeField extends StatelessWidget {
  final DateTime value;
  final ValueChanged<DateTime> onChanged;
  const _DateTimeField({required this.value, required this.onChanged});

  Future<void> _pick(BuildContext context) async {
    final date = await showDatePicker(
      context: context, initialDate: value, firstDate: DateTime(2020), lastDate: DateTime(2035));
    if (date == null) return;
    if (!context.mounted) return;
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(value));
    if (time == null) return;
    onChanged(DateTime(date.year, date.month, date.day, time.hour, time.minute));
  }

  @override
  Widget build(BuildContext context) {
    final d = value;
    final label = '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}'
        '  ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    return GestureDetector(
      onTap: () => _pick(context),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(border: Border.all(color: Colors.grey.shade300), borderRadius: BorderRadius.circular(12)),
        child: Row(children: [
          Icon(Icons.event_rounded, size: 16, color: Colors.grey.shade600),
          const SizedBox(width: 10),
          Text(label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
        ]),
      ),
    );
  }
}

class _SubmitBar extends StatelessWidget {
  final bool loading;
  final String? error;
  final VoidCallback onSubmit;
  final String label;
  const _SubmitBar({required this.loading, required this.error, required this.onSubmit, this.label = 'Submit'});

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (error != null) ...[
        const SizedBox(height: 14),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: Colors.red.shade50, borderRadius: BorderRadius.circular(10)),
          child: Text(error!, style: TextStyle(fontSize: 12.5, color: Colors.red.shade800)),
        ),
      ],
      const SizedBox(height: 18),
      SizedBox(
        width: double.infinity,
        child: ElevatedButton(
          onPressed: loading ? null : onSubmit,
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.primary,
            padding: const EdgeInsets.symmetric(vertical: 14),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          child: loading
              ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white))
              : Text(label, style: const TextStyle(fontWeight: FontWeight.w800)),
        ),
      ),
      const SizedBox(height: 22),
    ]);
  }
}

/// "Saved and queued" confirmation — shown after any of the three Part B
/// actions succeed, so the person submitting it never mistakes `queued:
/// true` for an on-chain-confirmed transaction (the spec is explicit this
/// distinction matters).
void _showQueuedConfirmation(BuildContext context, ShipmentEventResult result) {
  showDialog(
    context: context,
    builder: (ctx) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: const Row(children: [
        Icon(Icons.check_circle_rounded, color: AppColors.primary),
        SizedBox(width: 8),
        Flexible(child: TX('Saved')),
      ]),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        TX('New status: ${result.resultingStatus}',
            style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        TX(
          result.onChainConfirmed
              ? 'Confirmed on the blockchain.'
              : 'Queued for the blockchain — this is saved, but not yet confirmed on-chain (sync status: ${result.syncStatus}).',
          style: TextStyle(fontSize: 12.5, color: Colors.grey.shade600),
        ),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const TX('OK')),
      ],
    ),
  );
}

// ═══════════════════════════════════════════════════════════════════════════
//  A2/A3 — Quality Check: photos + expected warehouse date
// ═══════════════════════════════════════════════════════════════════════════

Future<bool?> showQualityCheckSheet(
  BuildContext context, {
  int? bookingId,
  String? batchId,
  required TokenProvider tokenProvider,
}) {
  return _showSheet<bool>(context, _QualityCheckSheet(bookingId: bookingId, batchId: batchId, tokenProvider: tokenProvider));
}

class _QualityCheckSheet extends StatefulWidget {
  final int? bookingId;
  final String? batchId;
  final TokenProvider tokenProvider;
  const _QualityCheckSheet({this.bookingId, this.batchId, required this.tokenProvider});

  @override
  State<_QualityCheckSheet> createState() => _QualityCheckSheetState();
}

class _QualityCheckSheetState extends State<_QualityCheckSheet> {
  final List<_PendingPhoto> _photos = [];
  DateTime _expectedDate = DateTime.now().add(const Duration(days: 1));
  bool _submitting = false;
  String? _error;

  Future<void> _addPhoto() async {
    final picked = await ImagePicker().pickImage(source: ImageSource.camera, imageQuality: 85, maxWidth: 1600);
    final file = picked ?? await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 85, maxWidth: 1600);
    if (file == null) return;
    final bytes = await file.readAsBytes();
    final entry = _PendingPhoto(bytes: bytes, uploading: true);
    setState(() => _photos.add(entry));
    final result = await PhotoUploadService.upload(file, purpose: 'shipment_quality', bearerTokenOverride: widget.tokenProvider());
    if (!mounted) return;
    setState(() {
      entry.uploading = false;
      entry.s3Key = result.s3Key;
      entry.error = result.s3Key == null ? (result.error ?? 'Upload failed') : null;
    });
  }

  Future<void> _pickExpectedDate() async {
    final d = await showDatePicker(
      context: context, initialDate: _expectedDate, firstDate: DateTime(2020), lastDate: DateTime(2035));
    if (d != null) setState(() => _expectedDate = d);
  }

  Future<void> _submit() async {
    final keys = _photos.where((p) => p.s3Key != null).map((p) => p.s3Key!).toList();
    if (keys.isEmpty) {
      setState(() => _error = 'Add at least one photo.');
      return;
    }
    if (_photos.any((p) => p.uploading)) {
      setState(() => _error = 'Wait for all photos to finish uploading.');
      return;
    }
    setState(() { _submitting = true; _error = null; });
    try {
      final dateStr = '${_expectedDate.year}-${_expectedDate.month.toString().padLeft(2, '0')}-${_expectedDate.day.toString().padLeft(2, '0')}';
      await ShipmentService.saveQualityCheck(
        bearerToken: widget.tokenProvider(),
        bookingId: widget.bookingId,
        batchId: widget.batchId,
        qualityImageS3Keys: keys,
        expectedWarehouseDate: dateStr,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() { _error = e.toString(); _submitting = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        const _SheetHeader(emoji: '📸', title: 'Quality Check', subtitle: 'Photos + expected warehouse date'),
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 0, 22, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const _FieldLabel('Photos'),
            Wrap(spacing: 10, runSpacing: 10, children: [
              for (final p in _photos) _photoTile(p),
              _addTile(),
            ]),
            const _FieldLabel('Expected warehouse date'),
            GestureDetector(
              onTap: _pickExpectedDate,
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(border: Border.all(color: Colors.grey.shade300), borderRadius: BorderRadius.circular(12)),
                child: Row(children: [
                  Icon(Icons.event_rounded, size: 16, color: Colors.grey.shade600),
                  const SizedBox(width: 10),
                  Text('${_expectedDate.day.toString().padLeft(2, '0')}/${_expectedDate.month.toString().padLeft(2, '0')}/${_expectedDate.year}',
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                ]),
              ),
            ),
            _SubmitBar(loading: _submitting, error: _error, onSubmit: _submit, label: 'Save quality check'),
          ]),
        ),
      ]),
    );
  }

  Widget _photoTile(_PendingPhoto p) => Stack(children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Image.memory(p.bytes, width: 76, height: 76, fit: BoxFit.cover),
        ),
        if (p.uploading)
          Container(
            width: 76, height: 76,
            decoration: BoxDecoration(color: Colors.black.withOpacity(0.35), borderRadius: BorderRadius.circular(12)),
            child: const Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))),
          ),
        if (p.error != null)
          Positioned(
            right: 2, top: 2,
            child: Tooltip(
              message: p.error!,
              child: Container(padding: const EdgeInsets.all(3), decoration: const BoxDecoration(color: Colors.red, shape: BoxShape.circle),
                  child: const Icon(Icons.priority_high_rounded, size: 10, color: Colors.white)),
            ),
          ),
        Positioned(
          left: 2, top: 2,
          child: GestureDetector(
            onTap: () => setState(() => _photos.remove(p)),
            child: Container(padding: const EdgeInsets.all(3), decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                child: const Icon(Icons.close_rounded, size: 10, color: Colors.white)),
          ),
        ),
      ]);

  Widget _addTile() => GestureDetector(
        onTap: _addPhoto,
        child: Container(
          width: 76, height: 76,
          decoration: BoxDecoration(color: Colors.grey.shade100, borderRadius: BorderRadius.circular(12)),
          child: Icon(Icons.add_a_photo_outlined, color: Colors.grey.shade500, size: 22),
        ),
      );
}

class _PendingPhoto {
  final Uint8List bytes;
  bool uploading;
  String? s3Key;
  String? error;
  _PendingPhoto({required this.bytes, this.uploading = false});
}

// ═══════════════════════════════════════════════════════════════════════════
//  B1 — Physical Pickup
// ═══════════════════════════════════════════════════════════════════════════

Future<bool?> showPickupSheet(
  BuildContext context, {
  required String batchId,
  required TokenProvider tokenProvider,
  bool onward = false,
}) {
  return _showSheet<bool>(context, _PickupSheet(batchId: batchId, tokenProvider: tokenProvider, onward: onward));
}

class _PickupSheet extends StatefulWidget {
  final String batchId;
  final TokenProvider tokenProvider;
  final bool onward;
  const _PickupSheet({required this.batchId, required this.tokenProvider, required this.onward});

  @override
  State<_PickupSheet> createState() => _PickupSheetState();
}

class _PickupSheetState extends State<_PickupSheet> {
  final _walletCtrl = TextEditingController();
  final _vehicleCtrl = TextEditingController();
  final _tempCtrl = TextEditingController();
  DateTime _pickedUpAt = DateTime.now();
  int _destinationStatus = 2; // 2 = to warehouse, 6 = to buyer
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.onward) _destinationStatus = 6;
  }

  Future<void> _submit() async {
    if (_walletCtrl.text.trim().isEmpty || _vehicleCtrl.text.trim().isEmpty) {
      setState(() => _error = 'Transporter wallet and vehicle number are required.');
      return;
    }
    setState(() { _submitting = true; _error = null; });
    var blockchainRecorded = false;
    try {
      final result = await ShipmentService.recordPickup(
        bearerToken: widget.tokenProvider(),
        batchId: widget.batchId,
        transporterWallet: _walletCtrl.text,
        vehicleNumber: _vehicleCtrl.text,
        initialTemperatureC: double.tryParse(_tempCtrl.text.trim()),
        pickedUpAt: _pickedUpAt,
        newBatchStatus: _destinationStatus,
      );
      blockchainRecorded = true;
      final initialTemperature = double.tryParse(_tempCtrl.text.trim());
      final payload = <String, dynamic>{
        'transporter_wallet': _walletCtrl.text.trim(),
        'vehicle_number': _vehicleCtrl.text.trim(),
        if (initialTemperature != null)
          'initial_temperature_c': initialTemperature,
        'picked_up_at': _pickedUpAt.toIso8601String(),
      };
      if (_destinationStatus == 2) {
        await CropJourneyService.recordPickup(
          batchId: widget.batchId,
          payload: payload,
          bearerToken: widget.tokenProvider(),
        );
      } else {
        await CropJourneyService.recordOnwardPickup(
          batchId: widget.batchId,
          payload: payload,
          bearerToken: widget.tokenProvider(),
        );
      }
      if (!mounted) return;
      Navigator.of(context).pop(true);
      _showQueuedConfirmation(context, result);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = blockchainRecorded
            ? 'Blockchain pickup was recorded, but the crop journey update failed: $e'
            : e.toString();
        _submitting = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        _SheetHeader(emoji: '🚚', title: 'Record Pickup', subtitle: 'Batch ${widget.batchId}'),
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 0, 22, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const _FieldLabel('Destination'),
            Row(children: [
              Expanded(child: _destinationChip('To Warehouse', 2)),
              const SizedBox(width: 10),
              Expanded(child: _destinationChip('To Buyer', 6)),
            ]),
            const _FieldLabel('Transporter wallet'),
            TextField(controller: _walletCtrl, decoration: _fieldDecoration(hint: '0x...')),
            const _FieldLabel('Vehicle number'),
            TextField(controller: _vehicleCtrl, decoration: _fieldDecoration(hint: 'KA-01-1234')),
            const _FieldLabel('Initial temperature (°C) — optional'),
            TextField(controller: _tempCtrl, keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                decoration: _fieldDecoration(hint: 'e.g. 6.5')),
            const _FieldLabel('Actual pickup time'),
            _DateTimeField(value: _pickedUpAt, onChanged: (d) => setState(() => _pickedUpAt = d)),
            _SubmitBar(loading: _submitting, error: _error, onSubmit: _submit, label: 'Record pickup'),
          ]),
        ),
      ]),
    );
  }

  Widget _destinationChip(String label, int value) {
    final selected = _destinationStatus == value;
    return GestureDetector(
      onTap: () => setState(() => _destinationStatus = value),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 11),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? AppColors.primary : Colors.grey.shade100,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(label, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: selected ? Colors.white : Colors.grey.shade700)),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
//  B2 — Warehouse Arrival
// ═══════════════════════════════════════════════════════════════════════════

Future<bool?> showWarehouseArrivalSheet(
  BuildContext context, {
  required String batchId,
  int? initialWarehouseId,
  required TokenProvider tokenProvider,
}) {
  return _showSheet<bool>(context, _WarehouseArrivalSheet(
      batchId: batchId, initialWarehouseId: initialWarehouseId, tokenProvider: tokenProvider));
}

class _WarehouseArrivalSheet extends StatefulWidget {
  final String batchId;
  final int? initialWarehouseId;
  final TokenProvider tokenProvider;
  const _WarehouseArrivalSheet({required this.batchId, this.initialWarehouseId, required this.tokenProvider});

  @override
  State<_WarehouseArrivalSheet> createState() => _WarehouseArrivalSheetState();
}

class _WarehouseArrivalSheetState extends State<_WarehouseArrivalSheet> {
  late final TextEditingController _warehouseIdCtrl =
      TextEditingController(text: widget.initialWarehouseId?.toString() ?? '');
  final _gradeCtrl = TextEditingController();
  final _qtyCtrl = TextEditingController();
  DateTime _arrivedAt = DateTime.now();
  bool _submitting = false;
  String? _error;

  Future<void> _submit() async {
    final warehouseId = int.tryParse(_warehouseIdCtrl.text.trim());
    if (warehouseId == null) {
      setState(() => _error = 'Enter a valid warehouse ID.');
      return;
    }
    if (_gradeCtrl.text.trim().isEmpty) {
      setState(() => _error = 'Quality grade is required.');
      return;
    }
    setState(() { _submitting = true; _error = null; });
    try {
      final result = await ShipmentService.recordWarehouseArrival(
        bearerToken: widget.tokenProvider(),
        batchId: widget.batchId,
        warehouseId: warehouseId,
        qualityGrade: _gradeCtrl.text,
        receivedQuantityKg: double.tryParse(_qtyCtrl.text.trim()),
        arrivedAt: _arrivedAt,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
      _showQueuedConfirmation(context, result);
    } catch (e) {
      if (!mounted) return;
      setState(() { _error = e.toString(); _submitting = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        _SheetHeader(emoji: '🏬', title: 'Record Warehouse Arrival', subtitle: 'Batch ${widget.batchId}'),
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 0, 22, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const _FieldLabel('Warehouse ID'),
            TextField(controller: _warehouseIdCtrl, keyboardType: TextInputType.number, decoration: _fieldDecoration(hint: 'e.g. 42')),
            const _FieldLabel('Quality grade'),
            TextField(controller: _gradeCtrl, decoration: _fieldDecoration(hint: 'A / B / Premium')),
            const _FieldLabel('Received quantity (kg) — optional'),
            TextField(controller: _qtyCtrl, keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: _fieldDecoration(hint: 'e.g. 500')),
            const _FieldLabel('Actual arrival time'),
            _DateTimeField(value: _arrivedAt, onChanged: (d) => setState(() => _arrivedAt = d)),
            _SubmitBar(loading: _submitting, error: _error, onSubmit: _submit, label: 'Record arrival'),
          ]),
        ),
      ]),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
//  B3 — Retail Release
// ═══════════════════════════════════════════════════════════════════════════

Future<bool?> showRetailReleaseSheet(
  BuildContext context, {
  required String batchId,
  required TokenProvider tokenProvider,
}) {
  return _showSheet<bool>(context, _RetailReleaseSheet(batchId: batchId, tokenProvider: tokenProvider));
}

class _RetailReleaseSheet extends StatefulWidget {
  final String batchId;
  final TokenProvider tokenProvider;
  const _RetailReleaseSheet({required this.batchId, required this.tokenProvider});

  @override
  State<_RetailReleaseSheet> createState() => _RetailReleaseSheetState();
}

class _RetailReleaseSheetState extends State<_RetailReleaseSheet> {
  final _storeIdCtrl = TextEditingController();
  final _storeNameCtrl = TextEditingController();
  final _walletCtrl = TextEditingController();
  DateTime _readyAt = DateTime.now();
  bool _submitting = false;
  String? _error;

  Future<void> _submit() async {
    if (_storeIdCtrl.text.trim().isEmpty || _storeNameCtrl.text.trim().isEmpty || _walletCtrl.text.trim().isEmpty) {
      setState(() => _error = 'All fields are required.');
      return;
    }
    setState(() { _submitting = true; _error = null; });
    try {
      final result = await ShipmentService.recordRetailRelease(
        bearerToken: widget.tokenProvider(),
        batchId: widget.batchId,
        storeId: _storeIdCtrl.text,
        storeName: _storeNameCtrl.text,
        retailerWallet: _walletCtrl.text,
        readyForSaleAt: _readyAt,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
      _showQueuedConfirmation(context, result);
    } catch (e) {
      if (!mounted) return;
      setState(() { _error = e.toString(); _submitting = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        _SheetHeader(emoji: '🏪', title: 'Record Retail Release', subtitle: 'Batch ${widget.batchId} · marks ready for sale'),
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 0, 22, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const _FieldLabel('Store ID'),
            TextField(controller: _storeIdCtrl, decoration: _fieldDecoration(hint: 'STORE-1')),
            const _FieldLabel('Store name'),
            TextField(controller: _storeNameCtrl, decoration: _fieldDecoration(hint: 'Store Z')),
            const _FieldLabel('Retailer wallet'),
            TextField(controller: _walletCtrl, decoration: _fieldDecoration(hint: '0x... (must match current owner)')),
            const _FieldLabel('Ready-for-sale time'),
            _DateTimeField(value: _readyAt, onChanged: (d) => setState(() => _readyAt = d)),
            _SubmitBar(loading: _submitting, error: _error, onSubmit: _submit, label: 'Record release'),
          ]),
        ),
      ]),
    );
  }
}
