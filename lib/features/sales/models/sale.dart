library;

import '../../../core/utils/format.dart' as fmt;
import '../../../core/utils/json.dart';
import '../../inventory/models/loose_stock.dart';
import 'sale_totals.dart';

/// What the shopkeeper is told when a sale asks for more than a batch holds
/// (DAS-111). It never appears on the bill. Null when there is enough, or the
/// stock is not known. A line sold [loose] counts tablets ("Only 4 tablets").
String? stockNote(double qty, double? available, {bool loose = false, String? unitKind}) {
  if (available == null || qty <= available) return null;
  return '${_haveText(available, loose, unitKind)} in inventory. The item is still billed; only this note stays off the bill.';
}

/// "None" or "Only 45" / "Only 45 tablets": what there is, for [stockNote].
String _haveText(double available, bool loose, String? unitKind) =>
    available <= 0 ? 'None' : 'Only ${loose ? unitCount(available, unitKind) : fmt.qty(available)}';

/// What a sale line's quantity counts, in words the customer reads on the
/// bill (DAS-170): "14 capsules" or "20 tablets" when sold loose, "2 strips"
/// when the pack is a strip (`1×10`, `1*15`: one row of up to 30), and
/// "3 pcs" for a bottle, tube, box or anything else sold whole, or loose
/// units whose kind the server could not tell. Never "unit", which means
/// nothing to a customer. The same text on the receipt, the review list and
/// the bill, so a quantity reads the same everywhere.
String saleQtyText(double qty, {required bool loose, String? unitKind, String? pack}) {
  if (loose && unitKind != null) return unitCount(qty, unitKind);
  final n = qty.round();
  if (!loose && isStripPack(pack)) return fmt.plural(n, 'strip');
  return fmt.plural(n, 'pc', 'pcs');
}

/// A pack string that is one strip: `1×10`, `1*15`, `1x30`. A box of strips
/// (`10×10`), a bottle (`100ML`) or an unknown pack is not.
bool isStripPack(String? pack) {
  final m = RegExp(r'^\s*1\s*[x×*]\s*(\d+)\s*$', caseSensitive: false).firstMatch(pack ?? '');
  if (m == null) return false;
  final per = int.parse(m.group(1)!);
  return per > 1 && per <= 30;
}

/// One line the shopkeeper has added to the sale in progress, before it's
/// submitted — mirrors the web app's in-memory `cart` array.
class CartEntry {
  final int productBatchId;
  final String productName;
  final String? batchNo;
  final double qty;
  final double rate;
  final double gstPct;

  /// Off this line (DAS-111): as typed, `₹` off the line or a percentage of it.
  /// The server converts it; [lineAmount] stays what the customer would pay
  /// without it.
  final Discount? discount;

  /// The batch's stock when the line was added, in the line's own unit.
  /// Asking for more is allowed (DAS-111): the shopkeeper sees [stockNote],
  /// never the customer.
  final double? available;

  /// Counted in tablets (DAS-160): [qty], [rate] and [available] are per
  /// tablet, and the server is told `unit: "loose"`. [unitKind] names them.
  final bool loose;
  final String? unitKind;

  /// The product's pack (`1×10`, `100ML`) for [qtyText]'s word.
  final String? pack;

  CartEntry({
    required this.productBatchId,
    required this.productName,
    this.batchNo,
    required this.qty,
    required this.rate,
    required this.gstPct,
    this.discount,
    this.available,
    this.loose = false,
    this.unitKind,
    this.pack,
  });

  /// The same line with what the shopkeeper changed on the review screen.
  CartEntry edited({required double qty, required double rate, Discount? discount, double? available}) => CartEntry(
        productBatchId: productBatchId,
        productName: productName,
        batchNo: batchNo,
        qty: qty,
        rate: rate,
        gstPct: gstPct,
        discount: discount,
        available: available ?? this.available,
        loose: loose,
        unitKind: unitKind,
        pack: pack,
      );

  /// "20 tablets", "2 strips", "1 pc": [saleQtyText].
  String get qtyText => saleQtyText(qty, loose: loose, unitKind: unitKind, pack: pack);

  double get lineAmount => qty * rate;

  /// The short form of [stockNote] for the review list, or null.
  String? get shortStockNote {
    final a = available;
    if (a == null || qty <= a) return null;
    return '${_haveText(a, loose, unitKind)} in inventory · still billed';
  }

  SaleLineInput get input => SaleLineInput(qty: qty, rate: rate, gstPct: gstPct, discount: discount);
}

class SaleLineItemDetail {
  final String productName;
  final double qty;
  final double rate;
  final double gstPct;
  final double cgstAmount;
  final double sgstAmount;

  /// What the customer paid for this line before any discount (qty × rate).
  final double lineAmount;

  /// ₹ off this line (DAS-111): its own discount, and its share of a whole-sale
  /// one. 0 on a server that has no discounts, and on a sale made before them.
  final double discountAmount;
  final double saleDiscountShare;

  /// What the bill prints about the medicine (DAS-121). Null from a server
  /// older than the bill, and where the shop never recorded it.
  final String? hsn;
  final String? batchNo;
  final String? expiryDate;
  final double? mrp;
  final String? pack;

  /// Sold by the tablet (DAS-160): `qty` is tablets and `rate` is a tablet's.
  /// False on a pack line and from a server older than the field.
  final bool loose;
  final String? unitKind;

  /// DAS-214: what the edit form needs to send the line back. Null from a
  /// server older than the edit route. The discount comes back as rupees
  /// (the server does not keep whether it was typed as a percent).
  final int? productBatchId;
  final Discount? discount;

  SaleLineItemDetail({
    required this.productName,
    required this.qty,
    required this.rate,
    required this.gstPct,
    required this.cgstAmount,
    required this.sgstAmount,
    required this.lineAmount,
    this.discountAmount = 0,
    this.saleDiscountShare = 0,
    this.hsn,
    this.batchNo,
    this.expiryDate,
    this.mrp,
    this.pack,
    this.loose = false,
    this.unitKind,
    this.productBatchId,
    this.discount,
  });

  /// This line as the edit form holds it, or null when the server did not say
  /// which batch it came from.
  CartEntry? toCartEntry() {
    final batch = productBatchId;
    if (batch == null) return null;
    return CartEntry(
      productBatchId: batch,
      productName: productName,
      batchNo: batchNo,
      qty: qty,
      rate: rate,
      gstPct: gstPct,
      discount: discount,
      loose: loose,
      unitKind: unitKind,
      pack: pack,
    );
  }

  /// "20 tablets", "2 strips", "1 pc": [saleQtyText].
  String get qtyText => saleQtyText(qty, loose: loose, unitKind: unitKind, pack: pack);

  /// The batch the printed bill shows: a manufacturer's batch as the shop
  /// typed it, nothing for a placeholder. The server names a batch `MANUAL-…`
  /// when the shop adds an item without stock from the Sell tab and `STOCK-…`
  /// when it sets a stock count (DAS-172); neither is a batch the customer can
  /// use, and either wraps the Batch column. `VOICE-…` still prints (the
  /// user's call, 2026-11-08).
  String? get billBatchNo => isPlaceholderBatch(batchNo) ? null : batchNo;

  static bool isPlaceholderBatch(String? batch) =>
      batch != null && (batch.startsWith('MANUAL-') || batch.startsWith('STOCK-'));

  double get discountTotal => discountAmount + saleDiscountShare;

  /// What the line came to after every discount — GST included.
  double get netAmount => lineAmount - discountTotal;

  /// [netAmount] without its GST: what the tax was charged on.
  double get taxableValue => netAmount - cgstAmount - sgstAmount;

  factory SaleLineItemDetail.fromJson(Map<String, dynamic> json) => SaleLineItemDetail(
        productName: json.strReq('product_name'),
        qty: json.dblReq('qty'),
        rate: json.dblReq('rate'),
        gstPct: json.dblReq('gst_pct'),
        cgstAmount: json.dblReq('cgst_amount'),
        sgstAmount: json.dblReq('sgst_amount'),
        lineAmount: json.dblReq('line_amount'),
        discountAmount: json.dblOr('discount_amount'),
        saleDiscountShare: json.dblOr('sale_discount_share'),
        hsn: json.str('hsn'),
        batchNo: json.str('batch_no'),
        expiryDate: json.dateOnly('expiry_date'),
        mrp: json.dbl('mrp'),
        pack: json.str('pack'),
        loose: json.str('unit') == 'loose',
        unitKind: json.str('unit_kind'),
        productBatchId: json.integer('product_batch_id'),
        discount: parseWireDiscount(json['discount']),
      );
}

/// A discount as the server sends it: `{"type": "amount", "value": 5}`, or null.
Discount? parseWireDiscount(Object? raw) {
  if (raw is! Map) return null;
  final value = (raw['value'] as num?)?.toDouble();
  if (value == null || value <= 0) return null;
  final kind = raw['type'] == 'percentage' ? DiscountKind.percentage : DiscountKind.amount;
  return Discount(kind, value);
}

/// One row of GET /sales — the sales-history list.
class SaleSummary {
  final int id;
  final String saleNo;
  final String saleDate;

  /// The date as the server sent it: what the next page is asked from.
  final String saleDateRaw;
  final String? buyerName;
  final double grandTotal;

  /// Changed after it was made (DAS-214). False from an older server.
  final bool edited;

  SaleSummary({
    required this.id,
    required this.saleNo,
    required this.saleDate,
    String? saleDateRaw,
    this.buyerName,
    required this.grandTotal,
    this.edited = false,
  }) : saleDateRaw = saleDateRaw ?? saleDate;

  factory SaleSummary.fromJson(Map<String, dynamic> json) => SaleSummary(
        id: json.intReq('id'),
        saleNo: json.strReq('sale_no'),
        saleDate: json.dateOnlyReq('sale_date'),
        saleDateRaw: json.strReq('sale_date'),
        buyerName: json.str('buyer_name'),
        grandTotal: json.dblReq('grand_total'),
        edited: json.boolOr('edited'),
      );
}

/// How the customer paid (DAS-150). The wire names are the server's; a sale
/// from an older build, or before the field, has none ("not recorded").
enum PaymentMode {
  cash('cash', 'Cash'),
  online('online', 'Online');

  final String wire;
  final String label;
  const PaymentMode(this.wire, this.label);

  static PaymentMode? fromWire(String? value) => switch (value) {
        'cash' => cash,
        'online' => online,
        _ => null,
      };
}

/// GET /sales/{id} — used for the post-sale receipt.
class SaleDetail {
  final int id;
  final String saleNo;
  final String saleDate;
  final String? buyerName;
  final String? buyerGstin;
  final double subtotal;
  final double totalCgst;
  final double totalSgst;
  final double grandTotal;

  /// ₹ off the whole sale, and everything taken off (items + whole sale).
  /// 0 from a server without discounts (DAS-111).
  final double discountAmount;
  final double totalDiscount;
  final List<SaleLineItemDetail> lineItems;

  /// Recorded at the sale when the shopkeeper gave them (DAS-150): the
  /// customer's phone as its 10 digits, the prescribing doctor, and how the
  /// customer paid. Null from a server older than the fields.
  final String? buyerPhone;
  final String? doctorName;
  final PaymentMode? paymentMode;

  /// The customer and prescription the bill is linked to (customers-rx); null
  /// when unlinked or from an older server.
  final int? customerId;
  final int? prescriptionId;

  /// The whole-sale discount, in rupees (DAS-214); null when there is none.
  final Discount? discount;

  /// Changed after it was made (DAS-214): how often, when last (UTC), and the
  /// total before the first edit. Not edited from an older server.
  final bool edited;
  final int editCount;
  final DateTime? lastEditedAt;
  final double? originalGrandTotal;

  SaleDetail({
    required this.id,
    required this.saleNo,
    required this.saleDate,
    this.buyerName,
    this.buyerGstin,
    required this.subtotal,
    required this.totalCgst,
    required this.totalSgst,
    required this.grandTotal,
    this.discountAmount = 0,
    this.totalDiscount = 0,
    required this.lineItems,
    this.buyerPhone,
    this.doctorName,
    this.paymentMode,
    this.customerId,
    this.prescriptionId,
    this.discount,
    this.edited = false,
    this.editCount = 0,
    this.lastEditedAt,
    this.originalGrandTotal,
  });

  /// The GST inside [grandTotal].
  double get tax => totalCgst + totalSgst;

  /// Before any discount: what the lines add up to.
  double get itemsTotal => lineItems.fold(0.0, (sum, li) => sum + li.lineAmount);

  factory SaleDetail.fromJson(Map<String, dynamic> json) => SaleDetail(
        id: json.intReq('id'),
        saleNo: json.strReq('sale_no'),
        saleDate: json.dateOnlyReq('sale_date'),
        buyerName: json.str('buyer_name'),
        buyerGstin: json.str('buyer_gstin'),
        subtotal: json.dblReq('subtotal'),
        totalCgst: json.dblReq('total_cgst'),
        totalSgst: json.dblReq('total_sgst'),
        grandTotal: json.dblReq('grand_total'),
        discountAmount: json.dblOr('discount_amount'),
        totalDiscount: json.dblOr('total_discount'),
        lineItems: json.listOf('line_items', SaleLineItemDetail.fromJson),
        buyerPhone: json.str('buyer_phone'),
        doctorName: json.str('doctor_name'),
        paymentMode: PaymentMode.fromWire(json.str('payment_mode')),
        customerId: json.integer('customer_id'),
        prescriptionId: json.integer('prescription_id'),
        discount: parseWireDiscount(json['discount']),
        edited: json.boolOr('edited'),
        editCount: json.integer('edit_count') ?? 0,
        lastEditedAt: json.utc('last_edited_at'),
        originalGrandTotal: json.dbl('original_grand_total'),
      );
}
