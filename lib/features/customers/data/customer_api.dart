import 'package:http/http.dart' as http;

import '../../../core/api/api_client.dart';
import '../models/customer.dart';

const int kCustomerPage = 50;

/// The customer and prescription endpoints (backend branch `customers-rx`).
extension CustomerApi on ApiClient {
  String? _orNull(String? v) =>
      (v == null || v.trim().isEmpty) ? null : v.trim();

  /// A-Z, keyset paged: pass the last row as [after] for the next page. [q]
  /// is a prefix of the name or the phone.
  Future<List<Customer>> listCustomers(
      {String? q, int limit = kCustomerPage, Customer? after}) async {
    final res = await get('/customers', query: {
      if (_orNull(q) != null) 'q': q!.trim(),
      'limit': '$limit',
      if (after != null) ...{
        'after_name': after.name ?? '',
        'after_id': '${after.id}'
      },
    });
    return ApiClient.listOf(res, Customer.fromJson);
  }

  /// Makes the customer; a phone that exists answers with that customer.
  Future<Customer> createCustomer({String? name, String? phone}) async {
    final res = await postJson('/customers', {
      if (_orNull(name) != null) 'name': name!.trim(),
      if (_orNull(phone) != null) 'phone': phone!.trim(),
    });
    return Customer.fromJson(ApiClient.jsonObject(res));
  }

  /// 409 `phone_taken` when another customer has the phone.
  Future<Customer> updateCustomer(int id, {String? name, String? phone}) async {
    final res = await patchJson('/customers/$id', {
      if (name != null) 'name': name,
      if (phone != null) 'phone': phone,
    });
    return Customer.fromJson(ApiClient.jsonObject(res));
  }

  /// The customer plus the latest 20 prescriptions.
  Future<Customer> getCustomer(int id) async =>
      Customer.fromJson(ApiClient.jsonObject(await get('/customers/$id')));

  /// Newest first; the next page is asked from the last row's date and id.
  Future<List<CustomerSale>> customerSales(int id,
      {int limit = 20, CustomerSale? before}) async {
    final res = await get('/customers/$id/sales', query: {
      'limit': '$limit',
      if (before != null) ...{
        'before_date': before.saleDateRaw,
        'before_id': '${before.id}'
      },
    });
    return ApiClient.listOf(res, CustomerSale.fromJson);
  }

  Future<List<Prescription>> customerPrescriptions(int id,
      {int limit = 20, int? beforeId}) async {
    final res = await get('/customers/$id/prescriptions', query: {
      'limit': '$limit',
      if (beforeId != null) 'before_id': '$beforeId',
    });
    return ApiClient.listOf(res, Prescription.fromJson);
  }

  /// One prescription, for the bill that carries it (404 for another customer's
  /// or another shop's). Shown without opening the customer's whole list.
  Future<Prescription> getPrescription(
          int customerId, int prescriptionId) async =>
      Prescription.fromJson(ApiClient.jsonObject(
          await get('/customers/$customerId/prescriptions/$prescriptionId')));

  /// [photos] are JPEG bytes (at most [kMaxRxPhotos]). Needs a photo or a
  /// description.
  Future<Prescription> addPrescription(
    int customerId, {
    List<List<int>> photos = const [],
    String? description,
    String? doctorName,
    String? rxDate,
  }) async {
    final res =
        await multipart('/customers/$customerId/prescriptions', (request) {
      for (var i = 0; i < photos.length; i++) {
        request.files.add(http.MultipartFile.fromBytes('photos', photos[i],
            filename: 'rx${i + 1}.jpg'));
      }
      if (_orNull(description) != null) {
        request.fields['description'] = description!.trim();
      }
      if (_orNull(doctorName) != null) {
        request.fields['doctor_name'] = doctorName!.trim();
      }
      if (rxDate != null) request.fields['rx_date'] = rxDate;
    });
    return Prescription.fromJson(ApiClient.jsonObject(res));
  }

  Future<void> deletePrescription(int customerId, int prescriptionId) async {
    await delete('/customers/$customerId/prescriptions/$prescriptionId');
  }

  /// Links or unlinks a saved bill: nulls unlink; a prescription needs its
  /// customer.
  Future<void> linkSaleCustomer(int saleId,
      {int? customerId, int? prescriptionId}) async {
    await patchJson('/sales/$saleId/customer',
        {'customer_id': customerId, 'prescription_id': prescriptionId});
  }
}
