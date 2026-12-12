import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_system/db.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  test('بصمة PBKDF2: نفس الرقم والملح يعطيان نفس البصمة', () {
    expect(
        PharmacyDb.hashPin('1234', 'aabbccdd', iterations: 1000),
        PharmacyDb.hashPin('1234', 'aabbccdd', iterations: 1000));
  });

  test('بصمة PBKDF2: ملح مختلف أو رقم مختلف يعطيان بصمة مختلفة', () {
    expect(PharmacyDb.hashPin('1234', 'aabbccdd', iterations: 1000),
        isNot(PharmacyDb.hashPin('1234', '11223344', iterations: 1000)));
    expect(PharmacyDb.hashPin('1234', 'aabbccdd', iterations: 1000),
        isNot(PharmacyDb.hashPin('1235', 'aabbccdd', iterations: 1000)));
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

  group('الصلاحيات والقفل والجلسة', () {
    late PharmacyDb db;
    late AppUser owner;
    late AppUser pharmacist;
    late AppUser cashier;

    setUp(() {
      db = PharmacyDb.inMemory();
      owner = db.createUser(name: 'المالك', role: 'owner', pin: '1111');
      pharmacist = db.createUser(
          name: 'الصيدلي', role: 'pharmacist', pin: '2222', actor: owner);
      cashier = db.createUser(
          name: 'الكاشير', role: 'cashier', pin: '3333', actor: owner);
    });

    Medicine med() => Medicine(
        id: newId(), nameAr: 'بنادول', stripsPerBox: 10, boxPrice: 5000);

    test('الكاشير بيع فقط: لا أدوية ولا مخزون ولا مستخدمين ولا إعدادات', () {
      expect(cashier.canSell, isTrue);
      expect(() => db.saveMedicine(med(), actor: cashier), throwsStateError);
      expect(
          () => db.addStock(
              medicine: med(), boxes: 1, strips: 0, actor: cashier),
          throwsStateError);
      expect(
          () => db.createUser(
              name: 'جديد', role: 'cashier', pin: '4444', actor: cashier),
          throwsStateError);
      expect(() => db.setExpiryAlertDays(30, actor: cashier),
          throwsStateError);
      expect(
          () => db.resetPin(
              actor: cashier, targetUserId: pharmacist.id, newPin: '9999'),
          throwsStateError);
    });

    test('الصيدلي يعدّل الأدوية والمخزون، ولا يدير مستخدمين أو إعدادات', () {
      final m = med();
      db.saveMedicine(m, actor: pharmacist);
      db.addStock(medicine: m, boxes: 1, strips: 0, actor: pharmacist);
      expect(db.listMedicines().single.stockStrips, 10);
      expect(
          () => db.createUser(
              name: 'جديد', role: 'cashier', pin: '4444', actor: pharmacist),
          throwsStateError);
      expect(() => db.setExpiryAlertDays(30, actor: pharmacist),
          throwsStateError);
    });

    test('الكاشير يبيع وبخصم، ويُسجل البيع باسمه', () {
      final m = med();
      db.saveMedicine(m, actor: owner);
      db.addStock(medicine: m, boxes: 1, strips: 0, actor: owner);
      final line = CartLine(m, unit: 'strip', quantity: 2)
        ..discountPercent = 10;
      db.sell([line], 'cash', actor: cashier);
      expect(db.listMedicines().single.stockStrips, 8);
    });

    test('قفل بعد 5 محاولات خاطئة، ويُرفع بعد مدة القفل', () {
      final t0 = DateTime(2026, 12, 12, 22, 0);
      for (var i = 0; i < 4; i++) {
        expect(db.verifyPin(cashier.id, '0000', now: t0).ok, isFalse);
      }
      final fifth = db.verifyPin(cashier.id, '0000', now: t0);
      expect(fifth.ok, isFalse);
      expect(fifth.error, contains('قُفل'));
      // حتى الرقم الصحيح مرفوض أثناء القفل.
      expect(db.verifyPin(cashier.id, '3333', now: t0).ok, isFalse);
      // بعد انتهاء القفل يدخل بالرقم الصحيح.
      final after = t0.add(PharmacyDb.lockDuration);
      expect(db.verifyPin(cashier.id, '3333', now: after).ok, isTrue);
    });

    test('الدخول الناجح يصفّر عدّاد الأخطاء', () {
      final t0 = DateTime(2026, 12, 12, 22, 0);
      for (var i = 0; i < 4; i++) {
        db.verifyPin(cashier.id, '0000', now: t0);
      }
      expect(db.verifyPin(cashier.id, '3333', now: t0).ok, isTrue);
      for (var i = 0; i < 4; i++) {
        expect(db.verifyPin(cashier.id, '0000', now: t0).error,
            isNot(contains('قُفل')));
      }
    });

    test('المالك يعيد تعيين رقم غيره ويرفع قفله', () {
      final t0 = DateTime(2026, 12, 12, 22, 0);
      for (var i = 0; i < 5; i++) {
        db.verifyPin(cashier.id, '0000', now: t0);
      }
      db.resetPin(actor: owner, targetUserId: cashier.id, newPin: '7777');
      expect(db.verifyPin(cashier.id, '3333', now: t0).ok, isFalse);
      expect(db.verifyPin(cashier.id, '7777', now: t0).ok, isTrue);
    });

    test('بصمة قديمة SHA-256 تُرقّى إلى PBKDF2 عند أول دخول ناجح', () {
      final raw = sqlite3.openInMemory();
      final legacyDb = PharmacyDb.fromDatabase(raw);
      const salt = 'aabbccddeeff00112233445566778899';
      raw.execute(
        'INSERT INTO users (id, name, role, pin_hash) VALUES (?, ?, ?, ?)',
        ['u1', 'قديم', 'owner', '$salt:${PharmacyDb.legacyHashPin('4321', salt)}'],
      );
      expect(legacyDb.verifyPin('u1', '4321').ok, isTrue);
      final stored = raw
          .select('SELECT pin_hash FROM users WHERE id = ?', ['u1'])
          .first['pin_hash'] as String;
      expect(stored, startsWith('pbkdf2:'));
      // والدخول الثاني يعمل بالبصمة الجديدة.
      expect(legacyDb.verifyPin('u1', '4321').ok, isTrue);
    });

    test('الجلسة تبقى حتى الخروج اليدوي', () {
      expect(db.restoreSession(), isNull);
      db.saveSession(cashier.id);
      expect(db.restoreSession()?.id, cashier.id);
      db.clearSession();
      expect(db.restoreSession(), isNull);
    });
  });
}
