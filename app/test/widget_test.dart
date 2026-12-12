import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_system/db.dart';

void main() {
  test('بصمة الرقم السري: نفس الرقم والملح يعطيان نفس البصمة', () {
    expect(PharmacyDb.hashPin('1234', 'salt-a'),
        PharmacyDb.hashPin('1234', 'salt-a'));
  });

  test('بصمة الرقم السري: ملح مختلف أو رقم مختلف يعطيان بصمة مختلفة', () {
    expect(PharmacyDb.hashPin('1234', 'salt-a'),
        isNot(PharmacyDb.hashPin('1234', 'salt-b')));
    expect(PharmacyDb.hashPin('1234', 'salt-a'),
        isNot(PharmacyDb.hashPin('1235', 'salt-a')));
  });

  test('تنبيه الانتهاء: المنتهي سالب الأيام والقريب موجبها', () {
    final now = DateTime.now();
    ExpiryAlert alert(DateTime d) => ExpiryAlert(
          medicineName: 'دواء',
          quantityStrips: 5,
          stripsPerBox: 10,
          batchNo: null,
          expiryDate: DateTime(d.year, d.month, d.day),
        );
    expect(alert(now.subtract(const Duration(days: 3))).expired, isTrue);
    expect(alert(now.subtract(const Duration(days: 3))).daysLeft, -3);
    expect(alert(now.add(const Duration(days: 10))).daysLeft, 10);
    expect(alert(now).daysLeft, 0);
  });
}
