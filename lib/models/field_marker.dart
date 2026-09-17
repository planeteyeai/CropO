import 'package:flutter/material.dart';

/// The 12 kinds of field features a farmer can mark on their plot map.
enum FieldMarkerType {
  well,
  pump,
  waterTank,
  irrigationPoint,
  largeTree,
  pit,
  gate,
  shed,
  electricPole,
  problemSpot,
  boundaryMarker,
  custom,
}

class FieldMarkerTypeInfo {
  final String label;
  final IconData icon;
  final Color color;
  const FieldMarkerTypeInfo({required this.label, required this.icon, required this.color});
}

/// Icon + color + label per marker type — the single place this mapping
/// lives, so the picker sheet, the map pins, and the detail sheet all stay
/// visually consistent automatically.
const Map<FieldMarkerType, FieldMarkerTypeInfo> fieldMarkerTypeInfo = {
  FieldMarkerType.well: FieldMarkerTypeInfo(
      label: 'Well', icon: Icons.water_drop_rounded, color: Color(0xFF0288D1)),
  FieldMarkerType.pump: FieldMarkerTypeInfo(
      label: 'Water Pump', icon: Icons.propane_tank_rounded, color: Color(0xFF00838F)),
  FieldMarkerType.waterTank: FieldMarkerTypeInfo(
      label: 'Water Tank', icon: Icons.water_rounded, color: Color(0xFF0097A7)),
  FieldMarkerType.irrigationPoint: FieldMarkerTypeInfo(
      label: 'Irrigation Point', icon: Icons.shower_rounded, color: Color(0xFF26A69A)),
  FieldMarkerType.largeTree: FieldMarkerTypeInfo(
      label: 'Large Tree', icon: Icons.park_rounded, color: Color(0xFF2E7D32)),
  FieldMarkerType.pit: FieldMarkerTypeInfo(
      label: 'Pit / Hole', icon: Icons.circle_outlined, color: Color(0xFF6D4C41)),
  FieldMarkerType.gate: FieldMarkerTypeInfo(
      label: 'Gate / Entry', icon: Icons.fence_rounded, color: Color(0xFF8D6E63)),
  FieldMarkerType.shed: FieldMarkerTypeInfo(
      label: 'Storage Shed', icon: Icons.warehouse_rounded, color: Color(0xFF795548)),
  FieldMarkerType.electricPole: FieldMarkerTypeInfo(
      label: 'Electric Pole', icon: Icons.bolt_rounded, color: Color(0xFFF9A825)),
  FieldMarkerType.problemSpot: FieldMarkerTypeInfo(
      label: 'Problem Spot', icon: Icons.warning_rounded, color: Color(0xFFD32F2F)),
  FieldMarkerType.boundaryMarker: FieldMarkerTypeInfo(
      label: 'Boundary Marker', icon: Icons.flag_rounded, color: Color(0xFF5E35B1)),
  FieldMarkerType.custom: FieldMarkerTypeInfo(
      label: 'Custom Pin', icon: Icons.push_pin_rounded, color: Color(0xFF616161)),
};

class FieldMarker {
  final String id;
  final String plotName; // scopes markers to a specific field
  final FieldMarkerType type;
  final double lat;
  final double lng;
  final String label;   // optional custom name, e.g. "North well"
  final String note;    // optional free text
  final DateTime createdAt;

  const FieldMarker({
    required this.id,
    required this.plotName,
    required this.type,
    required this.lat,
    required this.lng,
    this.label = '',
    this.note = '',
    required this.createdAt,
  });

  FieldMarkerTypeInfo get typeInfo => fieldMarkerTypeInfo[type]!;
  String get displayLabel => label.isNotEmpty ? label : typeInfo.label;

  /// Matches a backend `markerType` string (e.g. "Water Tank") back to
  /// the enum — case/whitespace tolerant, falls back to [custom] rather
  /// than throwing if the backend ever sends a type this app doesn't
  /// recognise yet.
  static FieldMarkerType typeFromBackendString(String s) {
    final normalized = s.trim().toLowerCase();
    for (final entry in fieldMarkerTypeInfo.entries) {
      if (entry.value.label.toLowerCase() == normalized) return entry.key;
    }
    return FieldMarkerType.custom;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'plotName': plotName,
        'type': type.name,
        'lat': lat,
        'lng': lng,
        'label': label,
        'note': note,
        'createdAt': createdAt.toIso8601String(),
      };

  factory FieldMarker.fromJson(Map<String, dynamic> j) => FieldMarker(
        id: j['id'] as String,
        plotName: j['plotName'] as String,
        type: FieldMarkerType.values.firstWhere(
            (t) => t.name == j['type'], orElse: () => FieldMarkerType.custom),
        lat: (j['lat'] as num).toDouble(),
        lng: (j['lng'] as num).toDouble(),
        label: j['label'] as String? ?? '',
        note: j['note'] as String? ?? '',
        createdAt: DateTime.tryParse(j['createdAt'] as String? ?? '') ?? DateTime.now(),
      );
}
