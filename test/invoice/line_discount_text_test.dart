import 'package:flutter_test/flutter_test.dart';
import 'package:gst_bill_app/features/invoice/models/invoice.dart';
import 'package:gst_bill_app/features/invoice/presentation/invoice_detail_screen.dart';

void main() {
  LineItem line({double? qty = 1, double? rate = 152.88, double? pct, double? amt}) =>
      LineItem(productName: 'X', qty: qty, rate: rate, discountPct: pct, discountAmount: amt);

  test('works out the rupees from a percent', () {
    expect(lineDiscountText(line(pct: 5)), 'Discount ₹7.64 (5%)');
  });
  test('works out the percent from rupees', () {
    expect(lineDiscountText(line(rate: 35.88, amt: 10.5)), 'Discount ₹10.50 (29.26%)');
  });
  test('uses the quantity: the amount is for the whole line', () {
    expect(lineDiscountText(line(qty: 5, rate: 12.9, pct: 12.5)), 'Discount ₹8.06 (12.50%)');
  });
  test('keeps both figures the server sent', () {
    expect(lineDiscountText(line(pct: 5, amt: 7.64)), 'Discount ₹7.64 (5%)');
  });
  test('shows what is known when there is no amount to work from', () {
    expect(lineDiscountText(line(qty: null, pct: 5)), 'Discount 5%');
    expect(lineDiscountText(line(rate: null, amt: 10.5)), 'Discount ₹10.50');
  });
  test('nothing when there is no discount', () {
    expect(lineDiscountText(line()), isNull);
    expect(lineDiscountText(line(pct: 0, amt: 0)), isNull);
  });
}
