import 'package:flutter/material.dart';
import '../models/field_marker.dart';

import 'tx.dart';
/// The pin shown on the map for a placed marker — a colored icon in a
/// teardrop/pin shape with a gentle, self-contained bounce so it reads as
/// "alive" on the map without needing a shared animation controller from
/// the parent screen.
class FieldMarkerPin extends StatefulWidget {
  final FieldMarkerType type;
  final VoidCallback onTap;
  const FieldMarkerPin({super.key, required this.type, required this.onTap});

  @override
  State<FieldMarkerPin> createState() => _FieldMarkerPinState();
}

class _FieldMarkerPinState extends State<FieldMarkerPin>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _bounce;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))
      ..repeat(reverse: true);
    _bounce = Tween<double>(begin: 0.0, end: -5.0)
        .animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut));
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final info = fieldMarkerTypeInfo[widget.type]!;
    return GestureDetector(
      onTap: widget.onTap,
      child: AnimatedBuilder(
        animation: _bounce,
        builder: (_, __) => Transform.translate(
          offset: Offset(0, _bounce.value),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 50, height: 50,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: info.color,
                border: Border.all(color: Colors.white, width: 3),
                boxShadow: [BoxShadow(color: info.color.withOpacity(0.5),
                    blurRadius: 10, spreadRadius: 1.5)],
              ),
              child: Icon(info.icon, color: Colors.white, size: 26),
            ),
            // Small pin "tip" beneath the circle, pointing at the exact spot
            CustomPaint(size: const Size(14, 8), painter: _PinTipPainter(info.color)),
          ]),
        ),
      ),
    );
  }
}

class _PinTipPainter extends CustomPainter {
  final Color color;
  const _PinTipPainter(this.color);
  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width / 2, size.height)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }
  @override
  bool shouldRepaint(_PinTipPainter old) => old.color != color;
}

/// Bottom sheet: pick a marker type to place at the tapped spot.
/// Returns the chosen type (and optional label) via [onPicked], or null if
/// the sheet is dismissed without a choice.
Future<void> showFieldMarkerTypePicker(
  BuildContext context, {
  required void Function(FieldMarkerType type, String label) onPicked,
}) {
  return showModalBottomSheet(
    context: context,
    backgroundColor: Colors.white,
    // FOUND THE BUG: without this, showModalBottomSheet caps at roughly
    // half the screen height by default — the 12-tile grid + name field +
    // button here is taller than that on most phones, which is exactly
    // the "BOTTOM OVERFLOWED BY 20 PIXELS" error. This lets it size to
    // its actual content instead.
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (ctx) => _MarkerTypePickerSheet(onPicked: onPicked),
  );
}

class _MarkerTypePickerSheet extends StatefulWidget {
  final void Function(FieldMarkerType type, String label) onPicked;
  const _MarkerTypePickerSheet({required this.onPicked});

  @override
  State<_MarkerTypePickerSheet> createState() => _MarkerTypePickerSheetState();
}

class _MarkerTypePickerSheetState extends State<_MarkerTypePickerSheet> {
  FieldMarkerType? _selected;
  final _labelCtrl = TextEditingController();

  @override
  void dispose() {
    _labelCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      child: Padding(
        padding: EdgeInsets.only(
            bottom: MediaQuery.of(context).viewInsets.bottom + 20, top: 16, left: 16, right: 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Center(child: Container(width: 40, height: 4,
            decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2)))),
        const SizedBox(height: 16),
        const TX('Add a Mark', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
        const SizedBox(height: 4),
        const TX('What\'s at this spot?', style: TextStyle(fontSize: 13, color: Colors.black54)),
        const SizedBox(height: 16),
        Wrap(
          spacing: 10, runSpacing: 10,
          children: fieldMarkerTypeInfo.entries.map((e) {
            final selected = _selected == e.key;
            return GestureDetector(
              onTap: () => setState(() => _selected = e.key),
              child: Container(
                width: 92,
                padding: const EdgeInsets.symmetric(vertical: 10),
                decoration: BoxDecoration(
                  color: selected ? e.value.color.withOpacity(0.12) : Colors.grey.shade50,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: selected ? e.value.color : Colors.grey.shade200, width: selected ? 2 : 1),
                ),
                child: Column(children: [
                  Icon(e.value.icon, color: e.value.color, size: 24),
                  const SizedBox(height: 6),
                  TX(e.value.label, textAlign: TextAlign.center, style: TextStyle(
                      fontSize: 10.5, fontWeight: FontWeight.w700,
                      color: selected ? e.value.color : Colors.black87)),
                ]),
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _labelCtrl,
          decoration: InputDecoration(
            hintText: tr('Optional name (e.g. "North well")'),
            filled: true, fillColor: Colors.grey.shade50,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          ),
        ),
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            onPressed: _selected == null ? null : () {
              widget.onPicked(_selected!, _labelCtrl.text.trim());
              Navigator.of(context).pop();
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF2E7D32), foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: const TX('Place Mark', style: TextStyle(fontWeight: FontWeight.w800)),
          ),
        ),
      ]),
      ),
    );
  }
}

/// Bottom sheet: view details of an existing marker, with a delete option.
Future<void> showFieldMarkerDetail(
  BuildContext context, {
  required FieldMarker marker,
  required VoidCallback onDelete,
}) {
  final info = marker.typeInfo;
  return showModalBottomSheet(
    context: context,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(
          bottom: MediaQuery.of(ctx).viewInsets.bottom + 20, top: 16, left: 16, right: 16),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 44, height: 44,
            decoration: BoxDecoration(shape: BoxShape.circle, color: info.color.withOpacity(0.15)),
            child: Icon(info.icon, color: info.color, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            TX(marker.displayLabel, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
            TX(info.label, style: const TextStyle(fontSize: 12, color: Colors.black54)),
          ])),
          IconButton(icon: const Icon(Icons.close_rounded), onPressed: () => Navigator.of(ctx).pop()),
        ]),
        if (marker.note.isNotEmpty) ...[
          const SizedBox(height: 12),
          TX(marker.note, style: const TextStyle(fontSize: 13.5, color: Colors.black87, height: 1.4)),
        ],
        const SizedBox(height: 6),
        Text('${tr('Added ')}${marker.createdAt.toString().split(' ').first}',
            style: const TextStyle(fontSize: 11, color: Colors.black38)),
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: () { onDelete(); Navigator.of(ctx).pop(); },
            icon: const Icon(Icons.delete_outline_rounded, color: Color(0xFFD32F2F)),
            label: const TX('Remove Mark', style: TextStyle(color: Color(0xFFD32F2F), fontWeight: FontWeight.w700)),
            style: OutlinedButton.styleFrom(
              side: const BorderSide(color: Color(0xFFD32F2F)),
              padding: const EdgeInsets.symmetric(vertical: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
        ),
      ]),
    ),
  );
}
