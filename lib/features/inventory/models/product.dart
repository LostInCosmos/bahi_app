library;

import '../../../core/utils/json.dart';
import 'loose_stock.dart';

class ProductSummary {
  final int id;
  final String name;
  final String? hsnCode;
  final String? pack;
  final double quantityOnHand;

  /// Net rate, MRP and expiry of this product's soonest-expiring in-stock
  /// batch (DAS-81) — the same batch a sale would actually draw from.
  /// Null together when no batch qualifies (no stock, or everything left is
  /// expired): never a mix from different batches.
  final double? netRate;
  final double? mrp;
  final String? expiryDate; // YYYY-MM-DD, already stripped of any time component

  /// Sold by the tablet, and its stock in tablets (DAS-160).
  final LooseStock loose;

  /// The drug schedule, `H`, `H1` or `X`; null when not tagged (DAS-183).
  final String? schedule;

  /// DAS-199, all null when the server is older and sends none: packs in
  /// expired batches that still hold stock, the earliest of those expiry
  /// dates, the stock's cost summed batch by batch (expired included) and the
  /// expired share of it. [expiryDate] is the soonest LIVE batch, so only
  /// these show expired stock.
  final double? expiredQuantity;
  final String? expiredSince;
  final double? stockValue;
  final double? expiredValue;

  ProductSummary({
    required this.id,
    required this.name,
    this.hsnCode,
    this.pack,
    required this.quantityOnHand,
    this.netRate,
    this.mrp,
    this.expiryDate,
    this.loose = LooseStock.none,
    this.schedule,
    this.expiredQuantity,
    this.expiredSince,
    this.stockValue,
    this.expiredValue,
  });

  factory ProductSummary.fromJson(Map<String, dynamic> json) => ProductSummary(
        id: json.intReq('id'),
        name: json.strReq('name'),
        hsnCode: json.str('hsn_code'),
        pack: json.str('pack'),
        quantityOnHand: json.dblReq('quantity_on_hand'),
        netRate: json.dbl('net_rate'),
        mrp: json.dbl('mrp'),
        expiryDate: json.dateOnly('expiry_date'),
        loose: LooseStock.fromJson(json),
        schedule: json.str('schedule'),
        expiredQuantity: json.dbl('expired_quantity'),
        expiredSince: json.dateOnly('expired_since'),
        stockValue: json.dbl('stock_value'),
        expiredValue: json.dbl('expired_value'),
      );
}

class ProductBatchInfo {
  final int id;
  final String? batchNo;
  final String? expiryDate; // YYYY-MM-DD, already stripped of any time component
  final double quantityOnHand;
  final double? mrp;
  final double gstPct;
  final bool isExpired;

  /// Where this batch came from (DAS-82) — null together for a batch with
  /// no linked purchase (added by hand, or predates this tracking).
  /// `sourceInvoiceId` is enough to open the full bill (InvoiceDetailScreen);
  /// name/no are just for the at-a-glance line here.
  final int? sourceInvoiceId;
  final String? vendorName;
  final String? invoiceNo;

  /// The date printed on that bill, YYYY-MM-DD (DAS-242).
  final String? invoiceDate;

  /// The deal this batch was actually bought on (DAS-82, widened) — `rate`
  /// through `freeScheme` come from the originating purchase line, same
  /// field names `GET /invoices/{id}` uses for a line item; `netRate` comes
  /// straight off the batch itself (its `purchase_rate`), so it can be
  /// present even in the shouldn't-happen case where no matching line is
  /// found — never assume it's null together with the other five.
  final double? netRate;
  final double? rate;
  final double? discountPct;
  final double? discountAmount;
  final double? freeQty;
  final String? freeScheme;

  /// Whether the shop corrected this batch's MRP itself (DAS-111). Null when
  /// the server does not send the field at all, i.e. it cannot take an edit —
  /// the Edit button is hidden then rather than failing.
  final bool? mrpEdited;

  /// This batch's own pack size and tablets left (DAS-160).
  final LooseStock loose;

  ProductBatchInfo({
    required this.id,
    this.batchNo,
    this.expiryDate,
    required this.quantityOnHand,
    this.mrp,
    required this.gstPct,
    required this.isExpired,
    this.sourceInvoiceId,
    this.vendorName,
    this.invoiceNo,
    this.invoiceDate,
    this.netRate,
    this.rate,
    this.discountPct,
    this.discountAmount,
    this.freeQty,
    this.freeScheme,
    this.mrpEdited,
    this.loose = LooseStock.none,
  });

  /// This batch with the MRP the server just saved for it.
  ProductBatchInfo withMrp(double newMrp) => ProductBatchInfo(
        id: id,
        batchNo: batchNo,
        expiryDate: expiryDate,
        quantityOnHand: quantityOnHand,
        mrp: newMrp,
        gstPct: gstPct,
        isExpired: isExpired,
        sourceInvoiceId: sourceInvoiceId,
        vendorName: vendorName,
        invoiceNo: invoiceNo,
        invoiceDate: invoiceDate,
        netRate: netRate,
        rate: rate,
        discountPct: discountPct,
        discountAmount: discountAmount,
        freeQty: freeQty,
        freeScheme: freeScheme,
        mrpEdited: true,
        loose: loose,
      );

  factory ProductBatchInfo.fromJson(Map<String, dynamic> json) => ProductBatchInfo(
        id: json.intReq('id'),
        batchNo: json.str('batch_no'),
        expiryDate: json.dateOnly('expiry_date'),
        quantityOnHand: json.dblReq('quantity_on_hand'),
        mrp: json.dbl('mrp'),
        gstPct: json.dblReq('gst_pct'),
        isExpired: json.boolReq('is_expired'),
        sourceInvoiceId: json.integer('source_invoice_id'),
        vendorName: json.str('vendor_name'),
        invoiceNo: json.str('invoice_no'),
        invoiceDate: json.dateOnly('invoice_date'),
        netRate: json.dbl('net_rate'),
        rate: json.dbl('rate'),
        discountPct: json.dbl('discount_pct'),
        discountAmount: json.dbl('discount_amount'),
        freeQty: json.dbl('free_qty'),
        freeScheme: json.str('free_scheme'),
        mrpEdited: json.boolean('mrp_edited'),
        loose: LooseStock.fromJson(json),
      );
}

/// One correction of a product's stock count by the shop (DAS-172): packs
/// [from] → [to], and whether the shop typed packs or tablets.
class StockEdit {
  final int id;
  final double from;
  final double to;
  final String unit;
  final String at; // ISO date-time from the server
  const StockEdit({required this.id, required this.from, required this.to, required this.unit, required this.at});

  factory StockEdit.fromJson(Map<String, dynamic> json) => StockEdit(
        id: json.intReq('id'),
        from: json.dblReq('from'),
        to: json.dblReq('to'),
        unit: json.str('unit') ?? 'pack',
        at: json.strReq('at'),
      );
}

/// GET /inventory/products/{id} — batches already arrive FEFO-sorted
/// (soonest expiry first) from the backend.
/// A discount the shop asked to be remembered for a medicine (DAS-229): the
/// server's `{type: "percentage"|"amount", value}`.
class SavedDiscount {
  final String type;
  final double value;
  const SavedDiscount(this.type, this.value);

  factory SavedDiscount.fromJson(Map<String, dynamic> json) =>
      SavedDiscount(json.strReq('type'), json.dblReq('value'));

  Map<String, dynamic> toJson() => {'type': type, 'value': value};
}

class ProductDetail {
  final int id;
  final String name;
  final String? hsnCode;
  final String? pack;
  final double totalQuantity;
  final List<ProductBatchInfo> batches;

  /// Sold by the tablet, and its stock in tablets across batches (DAS-160).
  final LooseStock loose;

  /// The shop's own stock corrections, newest first (DAS-172). Null from a
  /// server that cannot take one: the Edit stock button is hidden then.
  final List<StockEdit>? stockEdits;

  /// The drug schedule, `H`, `H1` or `X`; null when not tagged (DAS-183).
  final String? schedule;

  /// What the shop asked to be remembered for this medicine (DAS-229): the
  /// price a batch with no MRP starts from, and a discount that always
  /// prefills. [masterMrp] is the master list's latest MRP, a hint only,
  /// never put in the price. All null from a server that has none of it.
  final double? savedMrp;
  final SavedDiscount? savedDiscount;
  final double? masterMrp;

  ProductDetail({
    required this.id,
    required this.name,
    this.hsnCode,
    this.pack,
    required this.totalQuantity,
    required this.batches,
    this.loose = LooseStock.none,
    this.stockEdits,
    this.schedule,
    this.savedMrp,
    this.savedDiscount,
    this.masterMrp,
  });

  bool get canEditStock => stockEdits != null;

  /// The same product with one batch swapped for [batch].
  ProductDetail withBatch(ProductBatchInfo batch) => _copy(batches: [for (final b in batches) b.id == batch.id ? batch : b]);

  /// The same product under another schedule (null: none).
  ProductDetail withSchedule(String? to) => _copy(schedule: to, clearSchedule: to == null);

  /// The same product holding what the shop just saved (or cleared) for it.
  ProductDetail withSaved({double? mrp, SavedDiscount? discount}) => ProductDetail(
        id: id,
        name: name,
        hsnCode: hsnCode,
        pack: pack,
        totalQuantity: totalQuantity,
        batches: batches,
        loose: loose,
        stockEdits: stockEdits,
        schedule: schedule,
        savedMrp: mrp,
        savedDiscount: discount,
        masterMrp: masterMrp,
      );

  ProductDetail _copy({List<ProductBatchInfo>? batches, String? schedule, bool clearSchedule = false}) => ProductDetail(
        id: id,
        name: name,
        hsnCode: hsnCode,
        pack: pack,
        totalQuantity: totalQuantity,
        batches: batches ?? this.batches,
        loose: loose,
        stockEdits: stockEdits,
        schedule: clearSchedule ? null : schedule ?? this.schedule,
        savedMrp: savedMrp,
        savedDiscount: savedDiscount,
        masterMrp: masterMrp,
      );

  factory ProductDetail.fromJson(Map<String, dynamic> json) => ProductDetail(
        id: json.intReq('id'),
        name: json.strReq('name'),
        hsnCode: json.str('hsn_code'),
        pack: json.str('pack'),
        totalQuantity: json.dblReq('total_quantity'),
        batches: json.listOf('batches', ProductBatchInfo.fromJson),
        schedule: json.str('schedule'),
        loose: LooseStock.fromJson(json),
        stockEdits: json.containsKey('stock_edits') ? json.listOf('stock_edits', StockEdit.fromJson) : null,
        savedMrp: json.dbl('saved_mrp'),
        savedDiscount: json.objOf('saved_discount', SavedDiscount.fromJson),
        masterMrp: json.dbl('master_mrp'),
      );
}
