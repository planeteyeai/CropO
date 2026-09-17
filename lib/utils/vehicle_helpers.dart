import 'package:flutter/material.dart';

// ── Vehicle category helpers (shared across warehouse + farmer screens) ─────
String vehicleCategoryLabel(String raw) {
  switch (raw.toLowerCase()) {
    case 'truck': return 'Truck';
    case 'tempo': case 'tumpo': return 'Tempo';
    case 'pickup': return 'Pickup';
    case 'tractor': case 'tractor_trailer': return 'Tractor Trailer';
    default:
      return raw.split('_').map((w) =>
          w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}').join(' ');
  }
}

IconData vehicleCategoryIcon(String raw) {
  switch (raw.toLowerCase()) {
    case 'truck': return Icons.local_shipping_rounded;
    case 'tempo': case 'tumpo': return Icons.airport_shuttle_rounded;
    case 'pickup': return Icons.directions_car_filled_rounded;
    case 'tractor': case 'tractor_trailer': return Icons.agriculture_rounded;
    default: return Icons.local_shipping_rounded;
  }
}
