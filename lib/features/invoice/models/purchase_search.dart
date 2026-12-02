import '../../capture/models/bill_search.dart' show normaliseSearch;
import 'invoice.dart';

/// The Purchases tab's text search, ported from the web's PurchasesScreen.jsx:
/// the supplier's name matches ANYWHERE in it ("Medicose" finds "Aryan
/// Medicose"; unlike the capture grid, which matches a shop by its start,
/// because this list is the shop's own suppliers) and the invoice number by
/// what it contains. [query] is already [normaliseSearch]ed; empty matches all.
bool matchesPurchaseSearch(String query, {required String vendorName, required String invoiceNo}) {
  if (query.isEmpty) return true;
  return vendorName.toLowerCase().contains(query) || invoiceNo.toLowerCase().contains(query);
}

/// The bills of [all] that [typed] finds; all of them for an empty search.
List<InvoiceSummary> searchPurchases(List<InvoiceSummary> all, String typed) {
  final query = normaliseSearch(typed);
  if (query.isEmpty) return all;
  return all.where((i) => matchesPurchaseSearch(query, vendorName: i.vendorName, invoiceNo: i.invoiceNo)).toList();
}

/// The card above matching bills: how many, from which supplier, and what they
/// add up to. The sum is kept in paise (each total rounded to paise first) so a
/// long list does not drift by a fraction of a rupee, as on the web.
class PurchaseTotal {
  final int count;
  final int paise;

  /// The supplier's name when every bill is from the same one, else null.
  final String? vendor;

  const PurchaseTotal({required this.count, required this.paise, this.vendor});

  double get rupeesTotal => paise / 100;

  /// Null when there are no bills to total.
  static PurchaseTotal? of(List<InvoiceSummary> bills) {
    if (bills.isEmpty) return null;
    final first = bills.first.vendorName;
    return PurchaseTotal(
      count: bills.length,
      paise: bills.fold(0, (sum, i) => sum + (i.grandTotal * 100).round()),
      vendor: bills.every((i) => i.vendorName == first) ? first : null,
    );
  }
}
