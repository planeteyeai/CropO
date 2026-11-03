import 'package:flutter/material.dart';

import '../services/crop_journey_service.dart';
import '../services/api_service.dart';

class CropBatchDropdown extends StatefulWidget {
  final String? value;
  final ValueChanged<String?> onChanged;
  final bool warehouse;

  const CropBatchDropdown({
    super.key,
    required this.value,
    required this.onChanged,
    this.warehouse = false,
  });

  @override
  State<CropBatchDropdown> createState() => _CropBatchDropdownState();
}

class _CropBatchDropdownState extends State<CropBatchDropdown> {
  late Future<List<Map<String, dynamic>>> _batches;

  @override
  void initState() {
    super.initState();
    _batches = _loadBatches();
  }

  Future<List<Map<String, dynamic>>> _loadBatches() async {
    if (!widget.warehouse) return CropJourneyService.farmerBatches();
    final farmers = await WarehouseManagerService.getFarmerDirectory();
    final batches = <Map<String, dynamic>>[];
    for (final farmer in farmers) {
      final crops = farmer['crops'];
      if (crops is! List) continue;
      for (final crop in crops.whereType<Map>()) {
        final row = Map<String, dynamic>.from(crop);
        row.putIfAbsent('crop_id', () => row['id']);
        row.putIfAbsent('farmer_name', () => farmer['full_name'] ?? farmer['username']);
        batches.add(row);
      }
    }
    return batches;
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<Map<String, dynamic>>>(
        future: _batches,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Could not load your crop batches: ${snapshot.error}',
                  style: const TextStyle(color: Colors.red),
                ),
                TextButton(
                  onPressed: () => setState(
                    () => _batches = _loadBatches(),
                  ),
                  child: const Text('Retry'),
                ),
              ],
            );
          }
          if (!snapshot.hasData) {
            return const LinearProgressIndicator();
          }

          final batches = snapshot.data!;
          final options = <({String id, String label})>[];
          for (final batch in batches) {
            final id = CropJourneyService.batchId(batch);
            if (id == null) continue;
            final crop =
                (batch['crop_name'] ?? batch['crop'] ?? 'Crop').toString();
            final farmer = batch['farmer_name']?.toString();
            final prefix = farmer?.isNotEmpty == true ? '$farmer · ' : '';
            options.add((id: id, label: '$prefix$crop · $id'));
          }
          if (options.isEmpty) {
            return const Text(
              'No crop batches with a batch ID are available. Register a crop batch first.',
              style: TextStyle(color: Colors.deepOrange),
            );
          }

          return DropdownButtonFormField<String>(
            value: options.any((option) => option.id == widget.value)
                ? widget.value
                : null,
            decoration: const InputDecoration(
              labelText: 'Crop batch',
              border: OutlineInputBorder(),
            ),
            items: options
                .map((option) => DropdownMenuItem(
                      value: option.id,
                      child: Text(option.label),
                    ))
                .toList(),
            onChanged: widget.onChanged,
            validator: (value) =>
                value == null || value.isEmpty ? 'Select a crop batch' : null,
          );
        },
      );
}
