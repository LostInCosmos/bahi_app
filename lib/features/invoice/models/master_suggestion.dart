import '../../../core/utils/format.dart';

/// One master medicine the rename box offers (DAS-224, GET /catalog/suggest).
/// [id] is the master's id, sent back as `master_id` when the shop picks it;
/// it is null when the server only sent names (before the rows). [pack] is
/// ready-to-show text and [mrp] the last price seen on a bill: either may be
/// missing, and the row then shows what it has.
class MasterSuggestion {
  final int? id;
  final String name;
  final String? pack;
  final double? mrp;
  const MasterSuggestion({this.id, required this.name, this.pack, this.mrp});

  /// "15 tab strip · ₹33": pack, then price without decimals when whole;
  /// null when there is neither.
  String? get detail {
    final parts = [
      if (pack != null && pack!.trim().isNotEmpty) pack!.trim(),
      if (mrp != null) '₹${wholeOrFixed2(mrp!)}',
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  /// The answer's `rows` when it has them, else its `items` (names only).
  static List<MasterSuggestion> fromAnswer(Map<String, dynamic> body) {
    final rows = body['rows'];
    if (rows is List) {
      return [
        for (final r in rows)
          if (r is Map && r['name'] is String)
            MasterSuggestion(
              id: r['id'] is int ? r['id'] as int : null,
              name: r['name'] as String,
              pack: r['pack'] is String ? r['pack'] as String : null,
              mrp: r['mrp'] is num ? (r['mrp'] as num).toDouble() : null,
            ),
      ];
    }
    final items = body['items'];
    return items is List ? [for (final i in items) if (i is String) MasterSuggestion(name: i)] : const [];
  }
}
