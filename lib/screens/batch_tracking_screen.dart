import 'package:flutter/material.dart';
import '../utils/mixpanel_events.dart';
import 'package:url_launcher/url_launcher.dart';
import '../constants/app_constants.dart' show AppColors;
import '../services/api_service.dart' show ApiService;
import '../services/blockchain_service.dart';
import '../services/shipment_service.dart';
import '../widgets/tx.dart';
import 'shipment_event_sheets.dart';
import '../utils/mixpanel_events.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  BATCH TRACKING SCREEN
//
//  A courier-style tracker (BlueDart/ExpressBees-style) for a crop batch's
//  on-chain lifecycle — one reusable screen usable from the farmer,
//  warehouse, transporter, or wholesaler side, since the underlying
//  endpoint is public and role-agnostic. Everything shown here comes
//  straight from GET /verify-batch/<id>/ — the tamper-proof-verified
//  hash comparisons, the actual on-chain status, and the real
//  transaction log with live Polygonscan links. Nothing here is
//  simulated; if the backend says a stage hasn't happened yet, this
//  screen shows it as not-yet-reached rather than guessing.
// ═══════════════════════════════════════════════════════════════════════════

class BatchTrackingScreen extends StatefulWidget {
  /// Pre-fill and auto-search if a batch ID is already known (e.g.
  /// opened from a farmer's own crop record). Leave null to show a
  /// manual entry field instead — useful for warehouse/transport/buyer
  /// roles looking up an arbitrary batch.
  final String? initialBatchId;

  /// Which bearer token the on-screen "Record ..." action buttons submit
  /// with. Defaults to the farmer's own token — pass
  /// `() => WarehouseManagerService.token`, `() => WholesalerService.token`,
  /// or `() => TransportService.token` when opening this screen from one
  /// of those role's own flows instead.
  final TokenProvider? tokenProvider;

  const BatchTrackingScreen({super.key, this.initialBatchId, this.tokenProvider});

  @override
  State<BatchTrackingScreen> createState() => _BatchTrackingScreenState();
}

class _BatchTrackingScreenState extends State<BatchTrackingScreen> {
  final _controller = TextEditingController();
  bool _loading = false;
  String? _error;
  BatchVerification? _result;

  List<QualityCheck> _qualityChecks = [];
  bool _qualityChecksLoading = false;

  TokenProvider get _effectiveTokenProvider => widget.tokenProvider ?? (() => ApiService.accessToken);

  @override
  void initState() {
    super.initState();
    MixpanelEvents.trackScreenViewed(screenName: 'Batch Tracking');
    if (widget.initialBatchId != null && widget.initialBatchId!.isNotEmpty) {
      _controller.text = widget.initialBatchId!;
      _search();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final id = _controller.text.trim();
    if (id.isEmpty) return;
    setState(() { _loading = true; _error = null; _result = null; _qualityChecks = []; });
    try {
      final result = await BlockchainService.verifyBatch(id);
      if (!mounted) return;
      setState(() { _result = result; _loading = false; });
      _loadQualityChecks(id); // best-effort, non-fatal if it 403s for this viewer
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e is BlockchainApiException ? e.message : 'Could not track this batch.';
        _loading = false;
      });
    }
  }

  Future<void> _loadQualityChecks(String batchId) async {
    setState(() => _qualityChecksLoading = true);
    try {
      final checks = await ShipmentService.getQualityChecks(
          batchId: batchId, bearerToken: _effectiveTokenProvider());
      if (!mounted) return;
      setState(() { _qualityChecks = checks; _qualityChecksLoading = false; });
    } catch (_) {
      // Not every viewer (e.g. an anonymous QR scan) is allowed to read
      // these — fail silently rather than cluttering the main tracking
      // view with an error for an optional section.
      if (!mounted) return;
      setState(() => _qualityChecksLoading = false);
    }
  }

  /// Re-runs the search after a "Record ..." action succeeds, so the
  /// stepper/status/events reflect the just-submitted event immediately.
  void _refreshAfterAction(bool? saved) {
    if (saved == true) _search();
  }

  Future<void> _openExplorer(String? url) async {
    if (url == null || url.isEmpty) return;
    final uri = Uri.parse(url);
    if (await canLaunchUrl(uri)) await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: const Color(0xFF8247E5),
        foregroundColor: Colors.white,
        title: const TX("Track Your Crop's Journey"),
      ),
      body: Column(children: [
        _buildSearchBar(),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator(color: Color(0xFF8247E5)))
              : _error != null
                  ? _buildError()
                  : _result != null
                      ? _buildResult(_result!)
                      : _buildEmptyState(),
        ),
      ]),
    );
  }

  Widget _buildSearchBar() {
    return Container(
      padding: const EdgeInsets.all(14),
      color: Colors.white,
      child: Row(children: [
        Expanded(
          child: TextField(
            controller: _controller,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _search(),
            decoration: InputDecoration(
              isDense: true,
              hintText: 'Batch ID — e.g. CROP-133 or 133',
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              filled: true,
              fillColor: Colors.grey.shade50,
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: Colors.grey.shade200)),
            ),
          ),
        ),
        const SizedBox(width: 10),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF8247E5),
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          onPressed: _search,
          child: const TX('Track'),
        ),
      ]),
    );
  }

  Widget _buildEmptyState() {
    return const Center(
      child: Padding(
        padding: EdgeInsets.all(28),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.qr_code_scanner_rounded, size: 44, color: AppColors.textLight),
          SizedBox(height: 14),
          TX('Enter a batch ID to see its full farm-to-buyer journey',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14, color: AppColors.textMedium)),
          SizedBox(height: 6),
          TX('Every stage is verified against an immutable blockchain ledger.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: AppColors.textLight)),
        ]),
      ),
    );
  }

  Widget _buildError() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.search_off_rounded, size: 40, color: AppColors.textLight),
          const SizedBox(height: 12),
          TX(_error!, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.textMedium)),
          const SizedBox(height: 16),
          ElevatedButton(onPressed: _search, child: const TX('Retry')),
        ]),
      ),
    );
  }

  Widget _buildResult(BatchVerification b) {
    return ListView(padding: const EdgeInsets.all(16), children: [
      b.shipmentTracking != null ? _shipmentVerificationBadge(b) : _verificationBadge(b),
      const SizedBox(height: 16),
      _batchInfoCard(b),
      const SizedBox(height: 16),
      _statusStepper(b),
      const SizedBox(height: 16),
      if (b.status.isException) _exceptionBanner(b),
      if (b.shipmentTracking != null && b.shipmentTracking!.events.isNotEmpty) ...[
        _shipmentEventsSection(b.shipmentTracking!),
        const SizedBox(height: 16),
      ],
      if (_qualityChecksLoading || _qualityChecks.isNotEmpty) ...[
        _qualityPhotosSection(),
        const SizedBox(height: 16),
      ],
      _actionButtonsRow(b),
      const SizedBox(height: 16),
      _transactionTimeline(b),
      const SizedBox(height: 16),
      _onChainRecordsSection(b),
    ]);
  }

  // ── New: nuanced verification badge (6-state) when shipment_tracking
  // is available — falls back to the old binary verified/not badge
  // otherwise (handled by the caller above).
  Widget _shipmentVerificationBadge(BatchVerification b) {
    final info = b.shipmentTracking!;
    final status = info.verificationStatus;
    final isGood = status == ShipmentVerificationStatus.verified;
    final isBad = status == ShipmentVerificationStatus.failed || status == ShipmentVerificationStatus.mismatch;
    final color = isGood ? Colors.green : (isBad ? Colors.red : Colors.orange);
    final bg = isGood ? const Color(0xFFE8F5E9) : (isBad ? const Color(0xFFFFEBEE) : const Color(0xFFFFF3E0));
    final icon = isGood ? Icons.verified_user : (isBad ? Icons.gpp_bad : Icons.hourglass_bottom_rounded);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color, width: 1.5),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(icon, color: color.shade800, size: 26),
          const SizedBox(width: 10),
          Expanded(
            child: TX(status.label,
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: color.shade900)),
          ),
        ]),
        const SizedBox(height: 8),
        TX(b.message, style: const TextStyle(fontSize: 13, color: Colors.black87)),
        if (info.readErrors.isNotEmpty) ...[
          const SizedBox(height: 6),
          for (final e in info.readErrors)
            TX('⚠ $e', style: TextStyle(fontSize: 11.5, color: color.shade800)),
        ],
      ]),
    );
  }

  Widget _shipmentEventsSection(ShipmentTrackingInfo info) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.borderLight)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const TX('SHIPMENT EVENTS', style: TextStyle(
            fontSize: 11.5, fontWeight: FontWeight.w900, color: AppColors.textLight, letterSpacing: 1.2)),
        const SizedBox(height: 12),
        for (final e in info.events) _shipmentEventRow(e),
      ]),
    );
  }

  Widget _shipmentEventRow(ShipmentEventEntry e) {
    final synced = e.status == 'synced';
    final failed = e.status == 'failed';
    final color = synced ? AppColors.primary : (failed ? Colors.red.shade700 : Colors.orange.shade700);
    final bg = synced ? AppColors.greenLight : (failed ? Colors.red.withOpacity(0.08) : Colors.orange.withOpacity(0.08));
    // event_data varies per event_type — show whichever of these common
    // keys are actually present, in a sensible reading order.
    final data = e.eventData;
    final detailParts = <String>[
      if (data['vehicle_number'] != null) 'Vehicle: ${data['vehicle_number']}',
      if (data['initial_temperature_c'] != null) '${data['initial_temperature_c']}°C',
      if (data['quality_grade'] != null) 'Grade: ${data['quality_grade']}',
      if (data['store_name'] != null) 'Store: ${data['store_name']}',
    ];
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10)),
      child: Row(children: [
        Icon(synced ? Icons.check_circle_rounded : (failed ? Icons.error_rounded : Icons.hourglass_bottom_rounded),
            size: 18, color: color),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            TX(_eventTypeLabel(e.eventType),
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.textDark)),
            if (detailParts.isNotEmpty)
              TX(detailParts.join(' · '), style: const TextStyle(fontSize: 11.5, color: AppColors.textMedium)),
            TX('Sync: ${e.status}', style: TextStyle(fontSize: 11, color: color)),
          ]),
        ),
        if (e.explorerUrl != null)
          IconButton(
            icon: const Icon(Icons.open_in_new_rounded, size: 18, color: Color(0xFF8247E5)),
            tooltip: 'Verify on Polygonscan',
            onPressed: () => _openExplorer(e.explorerUrl),
          ),
      ]),
    );
  }

  String _eventTypeLabel(String type) {
    switch (type) {
      case 'start_transport': return 'Pickup recorded';
      case 'receive_at_warehouse': return 'Warehouse arrival recorded';
      case 'mark_ready_for_sale': return 'Retail release recorded';
      default: return type.isEmpty ? 'Event' : type;
    }
  }

  Widget _qualityPhotosSection() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.borderLight)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const TX('QUALITY CHECK PHOTOS', style: TextStyle(
            fontSize: 11.5, fontWeight: FontWeight.w900, color: AppColors.textLight, letterSpacing: 1.2)),
        const SizedBox(height: 12),
        if (_qualityChecksLoading)
          const Center(child: Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator(strokeWidth: 2)))
        else
          for (final qc in _qualityChecks) _qualityCheckBlock(qc),
      ]),
    );
  }

  Widget _qualityCheckBlock(QualityCheck qc) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(color: AppColors.primary.withOpacity(0.1), borderRadius: BorderRadius.circular(8)),
            child: TX(qc.source.toUpperCase(), style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: AppColors.primary)),
          ),
          const SizedBox(width: 8),
          if (qc.expectedWarehouseDate != null)
            TX('Expected: ${qc.expectedWarehouseDate}', style: const TextStyle(fontSize: 11.5, color: AppColors.textMedium)),
        ]),
        const SizedBox(height: 8),
        SizedBox(
          height: 70,
          child: ListView(scrollDirection: Axis.horizontal, children: [
            for (final img in qc.images)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.network(img.url, width: 70, height: 70, fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => Container(
                          width: 70, height: 70, color: Colors.grey.shade200,
                          child: const Icon(Icons.broken_image_outlined, color: Colors.grey))),
                ),
              ),
          ]),
        ),
      ]),
    );
  }

  Widget _actionButtonsRow(BatchVerification b) {
    return Wrap(spacing: 10, runSpacing: 10, children: [
      _actionChip('📸', 'Quality Check', () async {
        final saved = await showQualityCheckSheet(context, batchId: b.batchId, tokenProvider: _effectiveTokenProvider);
        _refreshAfterAction(saved);
      }),
      _actionChip('🚚', 'Record Pickup', () async {
        final saved = await showPickupSheet(context, batchId: b.batchId, tokenProvider: _effectiveTokenProvider);
        _refreshAfterAction(saved);
      }),
      _actionChip('🏬', 'Warehouse Arrival', () async {
        final saved = await showWarehouseArrivalSheet(context, batchId: b.batchId, tokenProvider: _effectiveTokenProvider);
        _refreshAfterAction(saved);
      }),
      _actionChip('🏪', 'Retail Release', () async {
        final saved = await showRetailReleaseSheet(context, batchId: b.batchId, tokenProvider: _effectiveTokenProvider);
        _refreshAfterAction(saved);
      }),
    ]);
  }

  Widget _actionChip(String emoji, String label, VoidCallback onTap) {
    return OutlinedButton.icon(
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        side: const BorderSide(color: Color(0xFF8247E5)),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      icon: Text(emoji, style: const TextStyle(fontSize: 14)),
      label: TX(label, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF8247E5))),
    );
  }

  Widget _verificationBadge(BatchVerification b) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: b.verified ? const Color(0xFFE8F5E9) : const Color(0xFFFFEBEE),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: b.verified ? Colors.green : Colors.red, width: 1.5),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(b.verified ? Icons.verified_user : Icons.gpp_bad,
              color: b.verified ? Colors.green.shade800 : Colors.red.shade800, size: 26),
          const SizedBox(width: 10),
          Expanded(
            child: TX(b.verified ? 'Tamper-Proof Ledger Verified' : 'Integrity Alert!',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold,
                    color: b.verified ? Colors.green.shade900 : Colors.red.shade900)),
          ),
        ]),
        const SizedBox(height: 8),
        TX(b.message, style: const TextStyle(fontSize: 13, color: Colors.black87)),
      ]),
    );
  }

  Widget _batchInfoCard(BatchVerification b) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.borderLight)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          TX(b.batchId, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: AppColors.textDark)),
          const Spacer(),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(color: AppColors.primary.withOpacity(0.1), borderRadius: BorderRadius.circular(10)),
            child: TX('${b.status.emoji} ${b.status.label}',
                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: AppColors.primary)),
          ),
        ]),
        const Divider(height: 20),
        if (b.cropName != null) _infoRow('Crop', '${b.cropName}${b.cropVariety != null ? ' (${b.cropVariety})' : ''}'),
        if (b.irrigationType != null) _infoRow('Irrigation', b.irrigationType!),
        if (b.plantationDate != null && b.plantationDate!.isNotEmpty) _infoRow('Planted', b.plantationDate!),
        if (b.farmerName != null) _infoRow('Farmer', b.farmerName!),
        if (b.village != null || b.district != null)
          _infoRow('Location', [b.village, b.district, b.state].where((s) => s != null && s.isNotEmpty).join(', ')),
        if (b.quantityTons != null && b.quantityTons! > 0) _infoRow('Quantity', '${b.quantityTons} tons'),
      ]),
    );
  }

  Widget _infoRow(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(width: 90, child: TX(label, style: const TextStyle(fontSize: 12.5, color: AppColors.textLight))),
      Expanded(child: TX(value, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.textDark))),
    ]),
  );

  Widget _statusStepper(BatchVerification b) {
    final currentIndex = kBatchHappyPath.indexOf(b.status);
    // Real dated checkpoints, when the backend included them — keyed by
    // status code so each step can show when it actually happened instead
    // of just reached/not-reached.
    final timelineByStatus = <int, ShipmentTimelineEntry>{
      for (final t in b.shipmentTracking?.timeline ?? const <ShipmentTimelineEntry>[]) t.statusCode: t,
    };
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.borderLight)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const TX('SHIPMENT PROGRESS', style: TextStyle(
            fontSize: 11.5, fontWeight: FontWeight.w900, color: AppColors.textLight, letterSpacing: 1.2)),
        const SizedBox(height: 14),
        for (var i = 0; i < kBatchHappyPath.length; i++)
          _stepRow(kBatchHappyPath[i], i, currentIndex,
              isLast: i == kBatchHappyPath.length - 1,
              occurredAt: timelineByStatus[kBatchHappyPath[i].code]?.occurredAt),
      ]),
    );
  }

  Widget _stepRow(BatchStatus step, int index, int currentIndex, {required bool isLast, DateTime? occurredAt}) {
    final reached = index <= currentIndex;
    final isCurrent = index == currentIndex;
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Column(children: [
        Container(
          width: 28, height: 28,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: reached ? AppColors.primary : Colors.grey.shade200,
            border: isCurrent ? Border.all(color: AppColors.primary, width: 2) : null,
          ),
          alignment: Alignment.center,
          child: reached
              ? const Icon(Icons.check_rounded, color: Colors.white, size: 16)
              : TX(step.emoji, style: const TextStyle(fontSize: 12)),
        ),
        if (!isLast) Container(width: 2, height: 32, color: reached ? AppColors.primary : Colors.grey.shade200),
      ]),
      const SizedBox(width: 12),
      Expanded(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 24),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            TX(step.label, style: TextStyle(
                fontSize: 13.5,
                fontWeight: isCurrent ? FontWeight.w900 : FontWeight.w600,
                color: reached ? AppColors.textDark : AppColors.textLight)),
            if (occurredAt != null)
              TX(_formatDateTime(occurredAt), style: const TextStyle(fontSize: 11, color: AppColors.textLight)),
          ]),
        ),
      ),
    ]);
  }

  Widget _exceptionBanner(BatchVerification b) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: Colors.red.withOpacity(0.08), borderRadius: BorderRadius.circular(14)),
      child: Row(children: [
        const Icon(Icons.warning_amber_rounded, color: Colors.red, size: 22),
        const SizedBox(width: 10),
        Expanded(
          child: TX('This batch is currently: ${b.status.emoji} ${b.status.label}',
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.red)),
        ),
      ]),
    );
  }

  Widget _transactionTimeline(BatchVerification b) {
    if (b.transactionLog.isEmpty) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.borderLight)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const TX('BLOCKCHAIN TRANSACTION LOG', style: TextStyle(
            fontSize: 11.5, fontWeight: FontWeight.w900, color: AppColors.textLight, letterSpacing: 1.2)),
        const SizedBox(height: 12),
        for (final entry in b.transactionLog) _transactionRow(entry),
      ]),
    );
  }

  Widget _transactionRow(TransactionLogEntry e) {
    final synced = e.status == 'synced';
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: synced ? AppColors.greenLight : Colors.orange.withOpacity(0.08),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(children: [
        Icon(synced ? Icons.check_circle_rounded : Icons.hourglass_bottom_rounded,
            size: 18, color: synced ? AppColors.primary : Colors.orange.shade700),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            TX(e.txTypeLabel, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.textDark)),
            if (e.createdAt != null)
              TX(_formatDateTime(e.createdAt!), style: const TextStyle(fontSize: 11, color: AppColors.textLight)),
            if (!synced && e.lastError != null)
              TX(e.lastError!, style: TextStyle(fontSize: 11, color: Colors.orange.shade800)),
          ]),
        ),
        if (e.explorerUrl != null)
          IconButton(
            icon: const Icon(Icons.open_in_new_rounded, size: 18, color: Color(0xFF8247E5)),
            tooltip: 'Verify on Polygonscan',
            onPressed: () => _openExplorer(e.explorerUrl),
          ),
      ]),
    );
  }

  Widget _onChainRecordsSection(BatchVerification b) {
    final groups = <(String, String, OnChainRecordGroup)>[
      ('🌱', 'Agronomy / Input Usage', b.usageRecords),
      ('🏬', 'Warehouse Activity', b.warehouseRecords),
      ('🚚', 'Transport Activity', b.transportRecords),
      ('📋', 'Rack Bookings', b.rackBookingRecords),
    ];
    return Column(children: [
      for (final (emoji, title, group) in groups)
        if (group.count > 0) _recordExpander(emoji, title, group),
    ]);
  }

  Widget _recordExpander(String emoji, String title, OnChainRecordGroup group) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.borderLight)),
      child: ExpansionTile(
        leading: TX(emoji, style: const TextStyle(fontSize: 18)),
        title: TX('$title (${group.count})',
            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.textDark)),
        children: group.records.map((r) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Align(
            alignment: Alignment.centerLeft,
            child: TX(r.toString(), style: const TextStyle(fontSize: 11, color: AppColors.textMedium)),
          ),
        )).toList(),
      ),
    );
  }

  String _formatDateTime(DateTime d) {
    const months = ['Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'];
    return '${d.day} ${months[d.month - 1]} ${d.year}, ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }
}
