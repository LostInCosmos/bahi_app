import '../../../core/api/api_client.dart';
import '../../../core/utils/json.dart';
import '../models/product.dart';

/// The whole product list and the `ETag` it came with, to send back next time.
class ProductListPage {
  final List<ProductSummary> products;
  final String? etag;
  const ProductListPage(this.products, {this.etag});
}

extension InventoryApi on ApiClient {
  Future<List<ProductSummary>> searchProducts({String? q}) async {
    final res = await get('/inventory/products', query: {if (q != null && q.isNotEmpty) 'q': q});
    return ApiClient.listOf(res, ProductSummary.fromJson);
  }

  /// The shop's whole list (DAS-94), conditionally: with [ifNoneMatch] (the
  /// `etag` of the list already held) an unchanged list is a `304` with no
  /// body, returned as null — no bytes on cellular, no parse (DAS-105). A
  /// server without ETags answers the full list every time, as before.
  Future<ProductListPage?> fetchProducts({String? ifNoneMatch}) async {
    final res = await get('/inventory/products', ifNoneMatch: ifNoneMatch);
    if (res.statusCode == 304) return null;
    return ProductListPage(ApiClient.listOf(res, ProductSummary.fromJson), etag: res.headers['etag']);
  }

  Future<ProductDetail> getProductDetail(int productId) async =>
      ProductDetail.fromJson(ApiClient.jsonObject(await get('/inventory/products/$productId')));

  /// Corrects one batch's MRP (DAS-111): what a sale prefills and every list
  /// shows. It changes only this batch, and the purchase bill keeps what it
  /// printed. Throws ApiException: 422 `bad_mrp`, 404 for a batch that is gone
  /// (merged by our team, DAS-93) or another shop's.
  /// Remembers the price and discount a shop billed this medicine at, to start
  /// from next time (DAS-229). A null field clears that field. Throws
  /// ApiException: 422 `bad_mrp` or `bad_discount`, 404 for a product that is
  /// gone or another shop's.
  Future<void> saveSaleDefaults(int productId, {double? mrp, SavedDiscount? discount}) async {
    await putJson('/inventory/products/$productId/sale-defaults', {'mrp': mrp, 'discount': discount?.toJson()});
  }

  /// Forgets what was remembered for this medicine (204 with or without a row).
  Future<void> clearSaleDefaults(int productId) async {
    await delete('/inventory/products/$productId/sale-defaults');
  }

  /// Sets a product's drug schedule, `H`, `H1` or `X`, or clears it with
  /// null (DAS-183). Returns what the server now holds.
  Future<String?> setProductSchedule(int productId, String? schedule) async {
    final res = await patchJson('/inventory/products/$productId', {'schedule': schedule ?? ''});
    return ApiClient.jsonObject(res).str('schedule');
  }

  Future<double> setBatchMrp(int batchId, double mrp) async {
    final res = await patchJson('/inventory/batches/$batchId/mrp', {'mrp': mrp});
    final body = ApiClient.jsonObject(res);
    // The answer lists every batch changed: `{batches: [{id, mrp, mrp_edited}]}`.
    final changed = body.listOf('batches', (j) => j).where((j) => j.integer('id') == batchId);
    return (changed.isEmpty ? body : changed.first).dblReq('mrp');
  }

  /// Creates a product that doesn't exist yet, plus its first batch — for a
  /// screen (like voice order "Add item") that expected to just pick an
  /// existing one from search but got a real not-in-inventory name instead.
  /// From the Sell tab (DAS-172) [quantity] is 0 and [source] is `sale`: the
  /// item starts with no stock and is billed at once from the batch the
  /// answer names. Throws ApiException(409) if the name already matches
  /// something in the catalog — the caller should have the shopkeeper pick
  /// that one instead.
  Future<CreatedProduct> createProduct({
    required String name,
    required double mrp,
    required double quantity,
    required String unit,
    double gstPct = 0,
    String? source,
    String? batchNo,
    String? expiryDate,
    double? purchaseRate,
  }) async {
    final res = await postJson('/inventory/products', {
      'name': name,
      'mrp': mrp,
      'quantity': quantity,
      'unit': unit,
      'gst_pct': gstPct,
      // DAS-231, all optional; an older server ignores them (blank batch = the server makes one).
      if (batchNo != null && batchNo.trim().isNotEmpty) 'batch_no': batchNo.trim(),
      if (expiryDate != null && expiryDate.isNotEmpty) 'expiry_date': expiryDate,
      if (purchaseRate != null) 'purchase_rate': purchaseRate,
      // An older server ignores it; it only sends 0 from the Sell tab.
      if (source != null) 'source': source,
    });
    final body = ApiClient.jsonObject(res);
    return CreatedProduct(ProductSummary.fromJson(body),
        batchId: body.integer('batch_id'), batchNo: body.str('batch_no'), expiryDate: body.str('expiry_date'));
  }

  /// Another batch of a medicine the shop already has (DAS-231). Left-out
  /// [mrp] and [gstPct] come from the medicine's latest batch. Throws
  /// ApiException: 409 `batch_exists` (the number is taken on this medicine;
  /// the detail carries `batch_id`), 422 `bad_batch` / `bad_expiry` /
  /// `bad_mrp`, 404.
  Future<AddedBatch> addBatch(
    int productId, {
    required double quantity,
    double? mrp,
    String? batchNo,
    String? expiryDate,
    double? purchaseRate,
    double? gstPct,
  }) async {
    final res = await postJson('/inventory/products/$productId/batches', {
      'quantity': quantity,
      if (mrp != null) 'mrp': mrp,
      if (batchNo != null && batchNo.trim().isNotEmpty) 'batch_no': batchNo.trim(),
      if (expiryDate != null && expiryDate.isNotEmpty) 'expiry_date': expiryDate,
      if (purchaseRate != null) 'purchase_rate': purchaseRate,
      if (gstPct != null) 'gst_pct': gstPct,
    });
    return AddedBatch.fromJson(ApiClient.jsonObject(res));
  }

  /// Tops up an existing batch by [quantity] (> 0): the "Add stock to batch"
  /// of a repeated batch number (DAS-231). 404, 422 `bad_quantity`.
  Future<AddedBatch> addStockToBatch(int productId, int batchId, double quantity) async {
    final res = await postJson('/inventory/products/$productId/batches/$batchId/add-stock', {'quantity': quantity});
    return AddedBatch.fromJson(ApiClient.jsonObject(res));
  }

  /// Sets a product's stock count (DAS-172): [unitsOnHand] in whole tablets
  /// for a product sold loose, else [quantityOnHand] in packs — exactly one.
  /// The server records who, when, from and to. Throws ApiException: 422
  /// `bad_quantity`, 404 for another shop's product or one merged away.
  Future<StockEditResult> setProductStock(int productId, {double? quantityOnHand, int? unitsOnHand}) async {
    assert((quantityOnHand == null) != (unitsOnHand == null), 'one of packs or tablets');
    final res = await patchJson('/inventory/products/$productId/stock', {
      if (unitsOnHand != null) 'units_on_hand': unitsOnHand else 'quantity_on_hand': quantityOnHand,
    });
    return StockEditResult.fromJson(ApiClient.jsonObject(res));
  }
}

/// What `POST /inventory/products` made: the product and, from a server with
/// DAS-172, its one manual batch to sell from.
class CreatedProduct {
  final ProductSummary product;
  final int? batchId;

  /// The batch as the server kept it (DAS-231); null from an older server.
  final String? batchNo;
  final String? expiryDate;
  const CreatedProduct(this.product, {this.batchId, this.batchNo, this.expiryDate});
}

/// One batch as `POST …/batches` and `…/add-stock` answer it (DAS-231).
class AddedBatch {
  final int batchId;
  final String? batchNo;
  final String? expiryDate;
  final double? mrp;
  final double? gstPct;
  final double quantityOnHand;
  const AddedBatch({required this.batchId, this.batchNo, this.expiryDate, this.mrp, this.gstPct, required this.quantityOnHand});

  factory AddedBatch.fromJson(Map<String, dynamic> json) => AddedBatch(
        batchId: json.integer('batch_id') ?? json.integer('id') ?? 0,
        batchNo: json.str('batch_no'),
        expiryDate: json.str('expiry_date'),
        mrp: json.dbl('mrp'),
        gstPct: json.dbl('gst_pct'),
        quantityOnHand: json.dblOr('quantity_on_hand', 0),
      );
}

/// The answer to a stock edit: the counts as the server now holds them.
class StockEditResult {
  final double quantityOnHand;
  final int? unitsOnHand;
  final StockEdit edit;
  const StockEditResult({required this.quantityOnHand, this.unitsOnHand, required this.edit});

  factory StockEditResult.fromJson(Map<String, dynamic> json) => StockEditResult(
        quantityOnHand: json.dblReq('quantity_on_hand'),
        unitsOnHand: json.integer('units_on_hand'),
        edit: json.objOf('edit', StockEdit.fromJson)!,
      );
}
