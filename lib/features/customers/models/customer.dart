import '../../../core/utils/json.dart';

/// Photos one prescription may hold (the server refuses a sixth).
const int kMaxRxPhotos = 5;

/// One row of GET /customers, and the head of GET /customers/{id}.
/// [prescriptions] only comes with the detail.
class Customer {
  final int id;
  final String? name;
  final String? phone;
  final int saleCount;
  final String? lastSaleDate;
  final double totalSpent;
  final List<Prescription> prescriptions;

  const Customer({
    required this.id,
    this.name,
    this.phone,
    this.saleCount = 0,
    this.lastSaleDate,
    this.totalSpent = 0,
    this.prescriptions = const [],
  });

  factory Customer.fromJson(Map<String, dynamic> json) => Customer(
        id: json.intReq('id'),
        name: json.text('name'),
        phone: json.text('phone'),
        saleCount: json.intOr('sale_count'),
        lastSaleDate: json.dateOnly('last_sale_date'),
        totalSpent: json.dblOr('total_spent'),
        prescriptions: json.listOf('prescriptions', Prescription.fromJson),
      );

  /// What a row or a heading calls the customer: the name, else the phone.
  String get label => name ?? phone ?? 'Customer';

  /// A customer with only a name gets a short code in the phone field
  /// ("0001", unique per shop). It is shown as it comes, with no phone
  /// formatting, and labelled so it is not read as a number to call.
  bool get phoneIsCode => isShopCode(phone);

  /// The phone as a line of text: a code is labelled "Code 0001".
  String? get phoneLine => phoneIsCode ? 'Code $phone' : phone;
}

/// A prescription: up to [kMaxRxPhotos] photos (server paths) and/or a
/// description.
class Prescription {
  final int id;
  final int customerId;
  final List<String> images;
  final String? description;
  final String? doctorName;
  final String? rxDate;
  final String? createdAt;

  const Prescription({
    required this.id,
    required this.customerId,
    this.images = const [],
    this.description,
    this.doctorName,
    this.rxDate,
    this.createdAt,
  });

  factory Prescription.fromJson(Map<String, dynamic> json) => Prescription(
        id: json.intReq('id'),
        customerId: json.intReq('customer_id'),
        images: json.strList('images'),
        description: json.text('description'),
        doctorName: json.text('doctor_name'),
        rxDate: json.dateOnly('rx_date'),
        createdAt: json.dateOnly('created_at'),
      );

  /// One line for a list: the date and the doctor.
  String get label {
    final doctor = doctorName == null
        ? null
        : 'Dr ${doctorName!.replaceFirst(RegExp(r'^dr\.?\s+', caseSensitive: false), '')}';
    final bits = [rxDate ?? createdAt, doctor].whereType<String>();
    return bits.isEmpty ? 'Prescription' : bits.join(' · ');
  }
}

/// One row of GET /customers/{id}/sales. [saleDateRaw] is what the next page
/// is asked from.
class CustomerSale {
  final int id;
  final String saleNo;
  final String saleDate;
  final String saleDateRaw;
  final String? paymentMode;
  final double grandTotal;
  final String? doctorName;
  final int? prescriptionId;

  const CustomerSale({
    required this.id,
    required this.saleNo,
    required this.saleDate,
    required this.saleDateRaw,
    this.paymentMode,
    required this.grandTotal,
    this.doctorName,
    this.prescriptionId,
  });

  factory CustomerSale.fromJson(Map<String, dynamic> json) => CustomerSale(
        id: json.intReq('id'),
        saleNo: json.strReq('sale_no'),
        saleDate: json.dateOnlyReq('sale_date'),
        saleDateRaw: json.strReq('sale_date'),
        paymentMode: json.str('payment_mode'),
        grandTotal: json.dblOr('grand_total'),
        doctorName: json.text('doctor_name'),
        prescriptionId: json.integer('prescription_id'),
      );
}

final _shopCode = RegExp(r'^0\d{3,4}$');

/// Whether [text] is a shop's own short code ("0001"), not a phone number.
bool isShopCode(String? text) =>
    text != null && _shopCode.hasMatch(text.trim());

/// A phone as the server keeps it: digits only, 6 to 15 (a leading `+` or
/// `00` is dropped), or null when what was typed is not one. `+91`, `91` or `0`
/// in front of ten digits folds to the ten, as on the server, so an Indian
/// number is the same customer however it was typed. A short code (`0001`) is
/// kept as it is.
String? cleanPhone(String? text) {
  // The form pre-fills a coded customer's code, so it must pass as it is.
  if (isShopCode(text)) {
    return text!.trim();
  }
  var digits = (text ?? '').replaceAll(RegExp(r'\D'), '');
  if (digits.startsWith('00')) digits = digits.substring(2);
  for (final prefix in const ['91', '0']) {
    if (digits.startsWith(prefix) && digits.length == prefix.length + 10) {
      digits = digits.substring(prefix.length);
      break;
    }
  }
  return digits.length >= 6 && digits.length <= 15 ? digits : null;
}
