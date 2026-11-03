import 'dart:developer' as dev;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../constants/app_constants.dart';
import '../services/api_service.dart' show ApiService, WarehouseManagerService;

import 'tx.dart';
// ═══════════════════════════════════════════════════════════════════════════
//  PHOTO PICKER FIELD
//
//  Reusable pick-and-preview widget for cover photos (warehouses, vehicles)
//  and profile avatars (hosts, drivers). Tap to pick from camera/gallery,
//  see an instant local preview, then it uploads in the background via the
//  existing generic file-upload endpoint (POST /api/farmers/upload/, the
//  same one already used for license documents) and the resulting s3_key
//  (e.g. "Warehouse/12/building.jpg") is what gets sent to registration.
//
//  Note: the upload response gives us a key for the backend to store, not
//  necessarily a directly-loadable image URL — so a photo you just picked
//  shows fine (from the local file) for the rest of this session, but
//  displaying an *already-uploaded* warehouse/vehicle photo elsewhere in
//  the app (PhotoDisplay) still needs the backend to return a real URL
//  wherever warehouse/vehicle details are fetched. That part isn't wired
//  yet — ask if that response shape isn't already covered.
// ═══════════════════════════════════════════════════════════════════════════

/// Represents a photo that's either already uploaded (has an s3Key) or just
/// picked locally and pending upload (has local bytes, no key yet).
class PickedPhoto {
  final XFile? file;    // local file reference, kept for its name/extension
  final Uint8List? bytes; // raw image bytes for preview — works on every
                          // platform including Flutter Web, where a plain
                          // File(path) can't be read at all (no filesystem)
  final String? s3Key;  // e.g. "Warehouse/12/profile.jpg" — send this at registration
  final String? url;    // directly-loadable display URL, if the backend ever provides one
  final bool uploading;
  final String? error;

  const PickedPhoto({this.file, this.bytes, this.s3Key, this.url, this.uploading = false, this.error});

  bool get hasImage => bytes != null || (url != null && url!.isNotEmpty);
  bool get isUploaded => s3Key != null && s3Key!.isNotEmpty;

  PickedPhoto copyWith({XFile? file, Uint8List? bytes, String? s3Key, String? url, bool? uploading, String? error, bool clearError = false}) =>
      PickedPhoto(
        file: file ?? this.file,
        bytes: bytes ?? this.bytes,
        s3Key: s3Key ?? this.s3Key,
        url: url ?? this.url,
        uploading: uploading ?? this.uploading,
        error: clearError ? null : (error ?? this.error),
      );
}

/// Upload wiring lives here — one place for every PhotoPickerField in the
/// app to go through, so all photo types (warehouse cover/profile, vehicle,
/// driver) share the same real upload call.
/// Result of an upload — both pieces matter: the s3_key is what gets saved
/// to the backend, the presigned url is what can be shown immediately
/// (it expires, so it's not what gets persisted).
class UploadResult {
  final String? s3Key;
  final String? url;
  final String? error; // the REAL backend/network error, not a generic message
  const UploadResult({this.s3Key, this.url, this.error});
}

class PhotoUploadService {
  /// Maps a UI purpose to the backend's required `folder` field — the
  /// backend only understands `folder` ("Warehouse" | "Vehicles"), not
  /// purpose tags like "warehouse_cover" or "driver_photo". Omitting this
  /// entirely was the actual bug: every photo was silently filed under
  /// "CropO Licence/" instead, since that's the backend's default when
  /// `folder` is missing.
  static String _folderFor(String purpose) {
    switch (purpose) {
      case 'warehouse_cover':
      case 'warehouse_profile':
        return 'Warehouse';
      case 'vehicle_photo':
      case 'driver_photo':
        return 'Vehicles';
      case 'farmer_profile':
        return 'Farmer';
      case 'shipment_quality':
        // POST /api/farmers/blockchain/shipments/quality-check/ expects
        // s3_key values rooted at "ShipmentQuality/..." — transport or
        // warehouse users upload here before saving the quality-check.
        return 'ShipmentQuality';
      default:
        return 'Warehouse';
    }
  }

  /// Uploads via the existing generic endpoint and returns both the
  /// s3_key (to send at registration) and a temporary presigned url (for
  /// immediate preview), or the real error message on failure — including
  /// the documented case where the backend's AWS credentials aren't
  /// configured and the file never reaches S3 at all (HTTP 503).
  ///
  /// [bearerTokenOverride], when given, always wins over the purpose-based
  /// default below — needed for purposes like 'shipment_quality' that can
  /// legitimately be uploaded by more than one role (transport OR
  /// warehouse), so the caller must say which token to authenticate with.
  static Future<UploadResult> upload(XFile file, {required String purpose, String? bearerTokenOverride}) async {
    try {
      final bytes = await file.readAsBytes();
      final name = file.name.isNotEmpty ? file.name : '$purpose.jpg';
      final ext = name.contains('.') ? name.split('.').last.toLowerCase() : 'jpg';
      final contentType = ext == 'png' ? 'image/png' : 'image/jpeg';

      final res = await WarehouseManagerService.uploadDocument(
        bytes: Uint8List.fromList(bytes), fileName: name, contentType: contentType,
        folder: _folderFor(purpose),
        bearerTokenOverride: bearerTokenOverride ??
            ((purpose == 'farmer_profile') ? ApiService.accessToken : null));

      final ok = res['success'] as bool? ?? (res['s3_key'] != null);
      if (ok && res['s3_key'] is String) {
        dev.log('📷 Photo upload ("$purpose") succeeded: s3_key=${res['s3_key']}');
        return UploadResult(
          s3Key: res['s3_key'] as String,
          url: res['url'] is String ? res['url'] as String : null,
        );
      }
      final msg = res['message']?.toString() ?? 'Upload failed (no error message returned).';
      dev.log('📷 Photo upload ("$purpose") failed — backend said: $msg. Full response: $res');
      return UploadResult(error: msg);
    } catch (e) {
      dev.log('📷 Photo upload ("$purpose") threw: $e');
      return UploadResult(error: e.toString().replaceFirst('Exception: ', ''));
    }
  }
}

enum PhotoFieldShape { rectangle, circle }

class PhotoPickerField extends StatefulWidget {
  final PickedPhoto value;
  final ValueChanged<PickedPhoto> onChanged;
  final PhotoFieldShape shape;
  final double width;
  final double height;
  final String purpose;
  final IconData placeholderIcon;
  final String placeholderLabel;

  const PhotoPickerField({
    super.key,
    required this.value,
    required this.onChanged,
    required this.purpose,
    this.shape = PhotoFieldShape.rectangle,
    this.width = double.infinity,
    this.height = 160,
    this.placeholderIcon = Icons.add_a_photo_outlined,
    this.placeholderLabel = 'Add photo',
  });

  @override
  State<PhotoPickerField> createState() => _PhotoPickerFieldState();
}

class _PhotoPickerFieldState extends State<PhotoPickerField> {
  Future<void> _showSourceSheet() async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => Container(
        margin: const EdgeInsets.all(16),
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20)),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined, color: AppColors.primary),
            title: const TX('Take a photo'),
            onTap: () => Navigator.pop(context, ImageSource.camera),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_outlined, color: AppColors.primary),
            title: const TX('Choose from gallery'),
            onTap: () => Navigator.pop(context, ImageSource.gallery),
          ),
          if (widget.value.hasImage)
            ListTile(
              leading: const Icon(Icons.delete_outline_rounded, color: Colors.red),
              title: const TX('Remove photo', style: TextStyle(color: Colors.red)),
              onTap: () => Navigator.pop(context, null),
            ),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (!mounted) return;
    if (source == null) {
      if (widget.value.hasImage) widget.onChanged(const PickedPhoto());
      return;
    }
    final picked = await ImagePicker().pickImage(source: source, imageQuality: 85, maxWidth: 1600);
    if (picked == null || !mounted) return;
    final previewBytes = await picked.readAsBytes();
    if (!mounted) return;

    widget.onChanged(widget.value.copyWith(file: picked, bytes: previewBytes, uploading: true, clearError: true));
    final result = await PhotoUploadService.upload(picked, purpose: widget.purpose);
    if (!mounted) return;
    widget.onChanged(widget.value.copyWith(
      file: picked,
      bytes: previewBytes,
      s3Key: result.s3Key,
      url: result.url,
      uploading: false,
      error: result.s3Key == null
          ? '${result.error ?? "Upload failed"} — photo will show, but won\'t be saved. Tap to retry.'
          : null,
    ));
    if (result.s3Key == null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: TX(result.error ?? 'Photo upload failed — it will show here, but won\'t be saved.'),
        backgroundColor: Colors.red.shade700,
        duration: const Duration(seconds: 6),
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final radius = widget.shape == PhotoFieldShape.circle
        ? BorderRadius.circular(1000)
        : BorderRadius.circular(18);

    Widget content;
    if (widget.value.bytes != null) {
      content = Image.memory(widget.value.bytes!, fit: BoxFit.cover,
          width: widget.width, height: widget.height);
    } else if (widget.value.url != null && widget.value.url!.isNotEmpty) {
      content = Image.network(widget.value.url!, fit: BoxFit.cover,
          width: widget.width, height: widget.height,
          errorBuilder: (_, __, ___) => _placeholder());
    } else {
      content = _placeholder();
    }

    return GestureDetector(
      onTap: _showSourceSheet,
      child: ClipRRect(
        borderRadius: radius,
        child: Stack(fit: StackFit.passthrough, children: [
          SizedBox(width: widget.width, height: widget.height, child: content),
          if (widget.value.uploading)
            Container(
              width: widget.width, height: widget.height,
              color: Colors.black.withOpacity(0.35),
              child: const Center(child: SizedBox(width: 22, height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))),
            ),
          Positioned(
            right: 6, bottom: 6,
            child: Container(
              padding: const EdgeInsets.all(6),
              decoration: const BoxDecoration(color: AppColors.primary, shape: BoxShape.circle),
              child: Icon(widget.value.hasImage ? Icons.edit_rounded : Icons.add_a_photo_rounded,
                  size: 14, color: Colors.white),
            ),
          ),
          if (widget.value.error != null && !widget.value.uploading)
            Positioned(
              left: 6, top: 6,
              child: Tooltip(
                message: widget.value.error!,
                child: Container(
                  padding: const EdgeInsets.all(5),
                  decoration: const BoxDecoration(color: Colors.red, shape: BoxShape.circle),
                  child: const Icon(Icons.priority_high_rounded, size: 12, color: Colors.white),
                ),
              ),
            ),
        ]),
      ),
    );
  }

  Widget _placeholder() => Container(
    width: widget.width, height: widget.height,
    color: const Color(0xFFF3F4F6),
    alignment: Alignment.center,
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(widget.placeholderIcon, size: 26, color: Colors.grey.shade400),
      const SizedBox(height: 6),
      TX(widget.placeholderLabel, style: TextStyle(fontSize: 12, color: Colors.grey.shade400, fontWeight: FontWeight.w600)),
    ]),
  );
}

/// Small read-only display helper for showing a photo (or a graceful
/// placeholder / initials avatar) in cards and detail views — used
/// wherever a warehouse/vehicle/host/driver photo is shown but not edited.
class PhotoDisplay extends StatelessWidget {
  final String? url;
  final PhotoFieldShape shape;
  final double width;
  final double height;
  final IconData placeholderIcon;
  final String? initials; // shown instead of an icon for circle avatars, when no photo

  /// When true (and no real photo is available), shows one of a small set
  /// of realistic warehouse-interior stock photos instead of the plain
  /// icon placeholder — used for warehouse cover photos specifically,
  /// never for avatars, since a warehouse interior isn't a stand-in for a
  /// person's photo.
  final bool useDummyWarehousePhoto;

  /// Any stable string (e.g. the warehouse name) so the same warehouse
  /// consistently shows the same dummy photo rather than a different
  /// random one on every rebuild.
  final String? seed;

  const PhotoDisplay({
    super.key,
    required this.url,
    this.shape = PhotoFieldShape.rectangle,
    this.width = double.infinity,
    this.height = 160,
    this.placeholderIcon = Icons.warehouse_rounded,
    this.initials,
    this.useDummyWarehousePhoto = false,
    this.seed,
  });

  static const _dummyWarehousePhotos = [
    'assets/images/dummy_warehouse/warehouse_1.png',
    'assets/images/dummy_warehouse/warehouse_2.png',
    'assets/images/dummy_warehouse/warehouse_3.png',
    'assets/images/dummy_warehouse/warehouse_4.png',
  ];

  String get _dummyPhotoForSeed {
    final key = (seed ?? '').isNotEmpty ? seed! : 'default';
    final index = key.codeUnits.fold<int>(0, (sum, c) => sum + c) % _dummyWarehousePhotos.length;
    return _dummyWarehousePhotos[index];
  }

  @override
  Widget build(BuildContext context) {
    final radius = shape == PhotoFieldShape.circle
        ? BorderRadius.circular(1000)
        : BorderRadius.circular(18);
    final hasUrl = url != null && url!.isNotEmpty;

    return ClipRRect(
      borderRadius: radius,
      child: hasUrl
          ? Image.network(url!, fit: BoxFit.cover, width: width, height: height,
              errorBuilder: (_, __, ___) => _placeholder())
          : _placeholder(),
    );
  }

  Widget _placeholder() {
    // Real warehouse-interior stock photo, only for rectangular cover-photo
    // contexts that opted in — never for circular avatars.
    if (useDummyWarehousePhoto && shape == PhotoFieldShape.rectangle) {
      return Image.asset(_dummyPhotoForSeed, fit: BoxFit.cover, width: width, height: height,
          errorBuilder: (_, __, ___) => _iconPlaceholder());
    }
    return _iconPlaceholder();
  }

  Widget _iconPlaceholder() => Container(
    width: width, height: height,
    decoration: BoxDecoration(
      gradient: LinearGradient(
        colors: [AppColors.primary.withOpacity(0.12), AppColors.primary.withOpacity(0.04)],
        begin: Alignment.topLeft, end: Alignment.bottomRight,
      ),
    ),
    alignment: Alignment.center,
    child: (shape == PhotoFieldShape.circle && initials != null && initials!.isNotEmpty)
        ? TX(initials!, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: AppColors.primary))
        : Icon(placeholderIcon, size: shape == PhotoFieldShape.circle ? 20 : 34, color: AppColors.primary.withOpacity(0.5)),
  );
}
