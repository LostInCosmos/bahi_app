import '../../../core/utils/format.dart';
import '../../../core/utils/json.dart';

/// DAS-222: the Day page's profit list, a page of GET /sales/day-items (the
/// web's profitItems.js). Margin = MRP minus purchase rate per pack, before
/// any discount given; [profit] is null where the batch has no purchase rate
/// or no MRP.
const kProfitPageSize = 10;

class ProfitRow {
  final String name;
  final String? batchNo;
  final bool loose;
  final double qty;
  final double? purchaseRate;
  final double? mrp;
  final double? profit;
  const ProfitRow({
    required this.name,
    this.batchNo,
    this.loose = false,
    required this.qty,
    this.purchaseRate,
    this.mrp,
    this.profit,
  });

  /// "10", or "10 loose" for tablets sold one by one.
  String get soldText => '${qty == qty.roundToDouble() ? qty.round() : qty.toStringAsFixed(2)}${loose ? ' loose' : ''}';
  String get rateText => purchaseRate != null ? rupees(purchaseRate!) : '—';
  String get mrpText => mrp != null ? rupees(mrp!) : '—';

  /// Why the row has no margin, or null when it has one.
  String? get missingReason => profit != null ? null : (purchaseRate == null ? 'No purchase rate' : 'No MRP');
}

class ProfitPage {
  final List<ProfitRow> items;
  final int total;
  final int limit;
  final int offset;
  const ProfitPage({required this.items, required this.total, required this.limit, required this.offset});

  /// Null when the answer is not one we can read (an older server).
  static ProfitPage? fromJson(Object? body) {
    if (body is! Map<String, dynamic>) return null;
    final raw = body['items'];
    if (raw is! List) return null;
    final items = [
      for (final r in raw)
        if (r is Map<String, dynamic> && r['product_name'] is String)
          ProfitRow(
            name: r['product_name'] as String,
            batchNo: (r['batch_no'] is String && (r['batch_no'] as String).isNotEmpty) ? r['batch_no'] as String : null,
            loose: r['unit'] == 'loose',
            qty: r.dblOr('qty'),
            purchaseRate: r.dbl('purchase_rate'),
            mrp: r.dbl('mrp'),
            profit: r.dbl('profit'),
          ),
    ];
    return ProfitPage(
      items: items,
      total: body['total'] is num ? (body['total'] as num).toInt() : items.length,
      limit: body['limit'] is num ? (body['limit'] as num).toInt() : kProfitPageSize,
      offset: body['offset'] is num ? (body['offset'] as num).toInt() : 0,
    );
  }

  /// (page, pages), 1-based, pages at least 1.
  (int, int) get position {
    final per = limit > 0 ? limit : kProfitPageSize;
    return (offset ~/ per + 1, total <= 0 ? 1 : (total + per - 1) ~/ per);
  }
}
