import 'dart:typed_data';

import '../../../core/api/api_client.dart';
import '../../../core/utils/format.dart';
import '../models/sale.dart';
import '../models/sale_totals.dart';
import '../../../core/api/idempotency.dart';

extension SaleApi on ApiClient {
  Future<Map<String, dynamic>> createSale({
    String? buyerName,
    String? buyerGstin,
    String? buyerPhone,
    String? doctorName,
    int? customerId,
    int? prescriptionId,
    PaymentMode? paymentMode,
    DateTime? saleDate,
    required List<CartEntry> lineItems,
    Discount? discount,
    IdempotencyKey? idempotency,
  }) async {
    // Keyed: a sale whose answer was lost is sent again, not made twice.
    final res = await postJson(
        '/sales',
        idempotency: idempotency,
        _saleBody(
          buyerName: buyerName,
          buyerGstin: buyerGstin,
          buyerPhone: buyerPhone,
          doctorName: doctorName,
          customerId: customerId,
          prescriptionId: prescriptionId,
          paymentMode: paymentMode,
          saleDate: saleDate,
          lineItems: lineItems,
          discount: discount,
        ));
    return ApiClient.jsonObject(res);
  }

  /// DAS-214: PUT /sales/{id} REPLACES the sale, so this is the whole bill as
  /// it should now be, not what changed. Answers `{sale_id, sale_no,
  /// grand_total, total_discount, oversold, edited, edit_count}`. [saleDate]
  /// null keeps the bill's date; the server refuses another month
  /// (`date_outside_month`). Stock below 0 is floored, never refused.
  Future<Map<String, dynamic>> editSale(
    int saleId, {
    String? buyerName,
    String? buyerGstin,
    String? buyerPhone,
    String? doctorName,
    int? customerId,
    int? prescriptionId,
    PaymentMode? paymentMode,
    DateTime? saleDate,
    required List<CartEntry> lineItems,
    Discount? discount,
    IdempotencyKey? idempotency,
  }) async {
    final res = await putJson(
        '/sales/$saleId',
        idempotency: idempotency,
        _saleBody(
          buyerName: buyerName,
          buyerGstin: buyerGstin,
          buyerPhone: buyerPhone,
          doctorName: doctorName,
          customerId: customerId,
          prescriptionId: prescriptionId,
          paymentMode: paymentMode,
          saleDate: saleDate,
          lineItems: lineItems,
          discount: discount,
        ));
    return ApiClient.jsonObject(res);
  }

  static Map<String, dynamic> _saleBody({
    String? buyerName,
    String? buyerGstin,
    String? buyerPhone,
    String? doctorName,
    int? customerId,
    int? prescriptionId,
    PaymentMode? paymentMode,
    DateTime? saleDate,
    required List<CartEntry> lineItems,
    Discount? discount,
  }) {
    String? orNull(String? v) => (v == null || v.isEmpty) ? null : v;
    return {
      'buyer_name': orNull(buyerName),
      'buyer_gstin': orNull(buyerGstin),
      // DAS-150. The server cleans the phone to 10 digits and refuses anything
      // else (422 "Enter a 10-digit phone number."). An older server ignores
      // all three, so the server ships first.
      if (orNull(buyerPhone) != null) 'buyer_phone': buyerPhone,
      if (orNull(doctorName) != null) 'doctor_name': doctorName,
      // The customer and the prescription picked on the review (customers-rx).
      // Absent, the server finds or makes the customer from `buyer_phone`; on
      // an edit, absent keeps the bill's current link. An older server
      // ignores both.
      if (customerId != null) 'customer_id': customerId,
      if (prescriptionId != null) 'prescription_id': prescriptionId,
      if (paymentMode != null) 'payment_mode': paymentMode.wire,
      // Only when the shopkeeper picked another day: absent, the server dates
      // the sale its own today (India), so a phone with a wrong clock cannot
      // move today's sales. An older server ignores it.
      if (saleDate != null) 'sale_date': isoDate(saleDate),
      // `rate` is GST-inclusive and a discount is sent as typed; the server
      // converts it to rupees and decides every total (DAS-111).
      if (Discount.wireOf(discount) != null)
        'discount': Discount.wireOf(discount),
      // A line may ask for more than its batch holds (DAS-111): the shopkeeper
      // was told on the phone, and the server floors the batch at 0 and records
      // the shortfall. An older server ignores this and refuses as before.
      'allow_oversell': true,
      'line_items': lineItems
          .map((c) => {
                'product_batch_id': c.productBatchId,
                // Tablets and a tablet's price (DAS-160). Absent means packs,
                // as from every older build.
                if (c.loose) 'unit': 'loose',
                'qty': c.qty,
                'rate': c.rate,
                if (Discount.wireOf(c.discount) != null)
                  'discount': Discount.wireOf(c.discount),
              })
          .toList(),
    };
  }

  Future<SaleDetail> getSaleDetail(int saleId) async =>
      SaleDetail.fromJson(ApiClient.jsonObject(await get('/sales/$saleId')));

  /// Without [limit] the whole list, as old builds ask. With it, one page of
  /// that many rows, newest first; [before] is the last row of the page
  /// before (DAS-219).
  Future<List<SaleSummary>> listSales(
      {String? startDate,
      String? endDate,
      int? limit,
      SaleSummary? before,
      String? q}) async {
    final res = await get('/sales', query: {
      ...ApiClient.dateRange(startDate, endDate),
      // DAS-194: buyer name, phone, bill number or a medicine on the bill; the
      // server ignores under 2 characters and an old server ignores it all.
      if (q != null && q.trim().length >= 2) 'q': q.trim(),
      if (limit != null) 'limit': '$limit',
      if (before != null) ...{
        'before_date': before.saleDateRaw,
        'before_id': '${before.id}',
      },
    });
    return ApiClient.listOf(res, SaleSummary.fromJson);
  }

  /// GET /sales/summary (DAS-222): one row per day with a sale or a purchase
  /// bill, summed on the server, plus `totals`. Both dates are required and
  /// inclusive; the server allows at most 400 days.
  Future<Map<String, dynamic>> salesSummary({required String startDate, required String endDate}) async =>
      ApiClient.jsonObject(await get('/sales/summary', query: ApiClient.dateRange(startDate, endDate)));

  /// GET /sales/day-items: a page of the medicines sold on one day, with
  /// purchase rate, MRP and margin (DAS-222). A 404 is a server without it.
  Future<Map<String, dynamic>> salesDayItems({required String date, required int limit, required int offset}) async =>
      ApiClient.jsonObject(await get('/sales/day-items', query: {'date': date, 'limit': '$limit', 'offset': '$offset'}));

  Future<Uint8List> exportSalesExcel(
          {String? startDate, String? endDate}) async =>
      (await get('/export/sales-excel',
              query: ApiClient.dateRange(startDate, endDate),
              timeout: ApiClient.transferTimeout))
          .bodyBytes;
}
