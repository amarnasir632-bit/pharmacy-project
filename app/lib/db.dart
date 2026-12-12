// طبقة قاعدة البيانات المحلية (SQLite مباشرة).
// كل دالة هنا تقرأ أو تكتب في جداول الدفتر، والصلاحيات تُفرض هنا قبل أي كتابة.
// الشرح البسيط في EXPLAIN.md، وتصميم الجداول في DB-DESIGN.md،
// وتوثيق المشروع بهيكل فصول مستند التخرج في docs/ (الفصلان الرابع والخامس).
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

/// توليد رقم تعريف فريد محلياً (UUID) دون إنترنت ودون حزمة خارجية.
String newId() {
  final r = Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40; // إصدار 4
  b[8] = (b[8] & 0x3f) | 0x80;
  String h(int i) => b[i].toRadixString(16).padLeft(2, '0');
  return '${h(0)}${h(1)}${h(2)}${h(3)}-${h(4)}${h(5)}-${h(6)}${h(7)}-'
      '${h(8)}${h(9)}-${h(10)}${h(11)}${h(12)}${h(13)}${h(14)}${h(15)}';
}

String _now() => DateTime.now().toIso8601String();

/// دواء واحد كما يظهر في التطبيق.
class Medicine {
  final String id;
  String nameAr;
  String nameEn;
  String genericName;
  String form;
  String strength;
  String barcode;
  int stripsPerBox; // عدد الشرائط في العلبة (1 = لا يُجزأ)
  double boxPrice; // سعر العلبة بالجنيه السوداني
  double? stripPrice; // سعر الشريط، فارغ = محسوب من سعر العلبة
  bool publish; // هل يظهر للمواطن؟
  int stockStrips; // المخزون الحالي بالشرائط (محسوب من جدول stock)

  Medicine({
    required this.id,
    required this.nameAr,
    this.nameEn = '',
    this.genericName = '',
    this.form = '',
    this.strength = '',
    this.barcode = '',
    this.stripsPerBox = 1,
    this.boxPrice = 0,
    this.stripPrice,
    this.publish = true,
    this.stockStrips = 0,
  });

  /// سعر الشريط الفعلي: المدخل يدوياً، وإلا سعر العلبة مقسوماً على الشرائط.
  double get effectiveStripPrice =>
      stripPrice ?? (stripsPerBox > 0 ? boxPrice / stripsPerBox : boxPrice);

  /// المخزون بصيغة مقروءة: علب وشرائط.
  String get stockLabel {
    if (stripsPerBox <= 1) return '$stockStrips';
    final boxes = stockStrips ~/ stripsPerBox;
    final strips = stockStrips % stripsPerBox;
    if (boxes == 0) return '$strips شريط';
    if (strips == 0) return '$boxes علبة';
    return '$boxes علبة و$strips شريط';
  }
}

/// سطر واحد في فاتورة البيع قبل الحفظ.
///
/// تعديل السعر والخصم (إضافة عمار 2026-12-12) يخصان هذه البيعة فقط:
/// لا يمسّان سعر الدواء في جدول medicines إطلاقاً، ويُحفظان في sale_items
/// حتى تبقى الفاتورة شاهدة على ما حدث فعلاً.
class CartLine {
  final Medicine medicine;
  String unit; // 'box' أو 'strip'
  int quantity;

  /// سعر وحدة بديل لهذه البيعة فقط، فارغ = سعر المنتج الأصلي.
  double? priceOverride;

  /// خصم بالنسبة المئوية على هذا الصنف في هذه البيعة (0 = لا خصم).
  double discountPercent;

  CartLine(this.medicine,
      {this.unit = 'strip', this.quantity = 1, this.discountPercent = 0});

  /// سعر المنتج الأصلي للوحدة المختارة، قبل أي تعديل أو خصم.
  double get listUnitPrice =>
      unit == 'box' ? medicine.boxPrice : medicine.effectiveStripPrice;

  /// السعر قبل الخصم: المعدّل يدوياً إن وُجد، وإلا الأصلي.
  double get baseUnitPrice => priceOverride ?? listUnitPrice;

  /// سعر البيع الفعلي للوحدة بعد الخصم — هذا ما يُحفظ في unit_price.
  double get unitPrice => baseUnitPrice * (1 - discountPercent / 100);

  double get lineTotal => unitPrice * quantity;

  /// قيمة الخصم بالجنيه على السطر كله (الفرق عن السعر الأصلي).
  double get discountAmount => (listUnitPrice - unitPrice) * quantity;

  bool get hasAdjustment => priceOverride != null || discountPercent > 0;

  /// كم شريطاً سيُخصم من المخزون لهذا السطر.
  int get stripsNeeded =>
      unit == 'box' ? quantity * medicine.stripsPerBox : quantity;
}


/// مستخدم الصيدلية: مالك أو صيدلي أو كاشير.
/// الرقم السري لا يُحفظ أبداً كما هو، بل بصمته المشفرة فقط (انظر hashPin).
class AppUser {
  final String id;
  final String name;
  final String role; // 'owner' مالك / 'pharmacist' صيدلي / 'cashier' كاشير

  const AppUser({required this.id, required this.name, required this.role});

  String get roleLabel => switch (role) {
        'owner' => 'مالك',
        'pharmacist' => 'صيدلي',
        _ => 'كاشير',
      };

  bool get isOwner => role == 'owner';
  bool get isPharmacist => role == 'pharmacist';

  // صلاحيات الأدوار (اعتمدها عمار 2026-12-12 22:49):
  // الكاشير بيع فقط، الصيدلي بيع ومخزون وتعديل أدوية، المالك كل شيء.
  bool get canSell => true; // كل الأدوار تبيع
  bool get canManageStock => isOwner || isPharmacist;
  bool get canEditMedicines => isOwner || isPharmacist;
  bool get canManageUsers => isOwner;
  bool get canChangeSettings => isOwner;
  // الخصم وتعديل سعر البيعة جزء من البيع، فيبقى للكاشير.
  // قرار يحتاج تأكيد عمار إن رآه حساساً (انظر التقرير).
  bool get canDiscount => canSell;
}

/// نتيجة محاولة دخول: مستخدم عند النجاح، أو رسالة عربية عند الرفض
/// (رقم خاطئ، أو حساب مقفل مؤقتاً مع كم تبقى من القفل).
class LoginResult {
  final AppUser? user;
  final String? error;
  const LoginResult.ok(this.user) : error = null;
  const LoginResult.fail(this.error) : user = null;
  bool get ok => user != null;
}

/// تشغيلة قريبة الانتهاء أو منتهية، لشاشة التنبيهات.
class ExpiryAlert {
  final String medicineName;
  final int quantityStrips;
  final int stripsPerBox;
  final String? batchNo;
  final DateTime expiryDate;

  const ExpiryAlert({
    required this.medicineName,
    required this.quantityStrips,
    required this.stripsPerBox,
    required this.batchNo,
    required this.expiryDate,
  });

  /// كم يوماً تبقى حتى الانتهاء (سالب = انتهت فعلاً).
  int get daysLeft {
    final today = DateTime.now();
    final start = DateTime(today.year, today.month, today.day);
    return expiryDate.difference(start).inDays;
  }

  bool get expired => daysLeft < 0;

  String get quantityLabel {
    if (stripsPerBox <= 1) return '$quantityStrips';
    final boxes = quantityStrips ~/ stripsPerBox;
    final strips = quantityStrips % stripsPerBox;
    if (boxes == 0) return '$strips شريط';
    if (strips == 0) return '$boxes علبة';
    return '$boxes علبة و$strips شريط';
  }
}

class PharmacyDb {
  final Database _db;
  PharmacyDb._(this._db);

  /// قاعدة بيانات في الذاكرة للاختبارات فقط، بنفس الجداول تماماً.
  factory PharmacyDb.inMemory() {
    final db = sqlite3.openInMemory();
    _initSchema(db);
    return PharmacyDb._(db);
  }

  /// للاختبارات: تغليف قاعدة جاهزة (لتجربة ترقية بيانات قديمة مثلاً).
  factory PharmacyDb.fromDatabase(Database db) {
    _initSchema(db);
    return PharmacyDb._(db);
  }

  /// فتح قاعدة البيانات في مجلد مستندات التطبيق وإنشاء الجداول إن لم توجد.
  static Future<PharmacyDb> open() async {
    final dir = await getApplicationDocumentsDirectory();
    final file = File(p.join(dir.path, 'pharmacy.db'));
    final db = sqlite3.open(file.path);
    _initSchema(db);
    return PharmacyDb._(db);
  }

  static void _initSchema(Database db) {
    db.execute('PRAGMA foreign_keys = ON;');
    db.execute('''
      CREATE TABLE IF NOT EXISTS medicines (
        id TEXT PRIMARY KEY,
        name_ar TEXT NOT NULL,
        name_en TEXT NOT NULL DEFAULT '',
        generic_name TEXT NOT NULL DEFAULT '',
        form TEXT NOT NULL DEFAULT '',
        strength TEXT NOT NULL DEFAULT '',
        barcode TEXT NOT NULL DEFAULT '',
        strips_per_box INTEGER NOT NULL DEFAULT 1,
        box_price REAL NOT NULL DEFAULT 0,
        strip_price REAL,
        publish INTEGER NOT NULL DEFAULT 1,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );
      CREATE TABLE IF NOT EXISTS stock (
        id TEXT PRIMARY KEY,
        medicine_id TEXT NOT NULL REFERENCES medicines(id),
        quantity_strips INTEGER NOT NULL DEFAULT 0,
        expiry_date TEXT,
        batch_no TEXT,
        received_at TEXT NOT NULL
      );
      CREATE TABLE IF NOT EXISTS sales (
        id TEXT PRIMARY KEY,
        total REAL NOT NULL,
        payment_method TEXT NOT NULL,
        sold_at TEXT NOT NULL,
        sold_by TEXT REFERENCES users(id)
      );
      CREATE TABLE IF NOT EXISTS sale_items (
        id TEXT PRIMARY KEY,
        sale_id TEXT NOT NULL REFERENCES sales(id),
        medicine_id TEXT NOT NULL REFERENCES medicines(id),
        unit TEXT NOT NULL,
        quantity INTEGER NOT NULL,
        list_price REAL NOT NULL DEFAULT 0,
        unit_price REAL NOT NULL,
        discount_percent REAL NOT NULL DEFAULT 0,
        discount_amount REAL NOT NULL DEFAULT 0,
        strips_deducted INTEGER NOT NULL
      );
      CREATE TABLE IF NOT EXISTS users (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        role TEXT NOT NULL,
        pin_hash TEXT NOT NULL DEFAULT '',
        failed_attempts INTEGER NOT NULL DEFAULT 0,
        locked_until TEXT
      );
      CREATE TABLE IF NOT EXISTS settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      );
      CREATE TABLE IF NOT EXISTS outbox (
        id TEXT PRIMARY KEY,
        entity TEXT NOT NULL,
        entity_id TEXT NOT NULL,
        operation TEXT NOT NULL,
        payload TEXT NOT NULL,
        created_at TEXT NOT NULL,
        synced_at TEXT
      );
    ''');
    // ترقية قواعد بيانات أُنشئت قبل إضافة أعمدة الخصم: نضيف الناقص فقط.
    final cols = db
        .select('PRAGMA table_info(sale_items)')
        .map((r) => r['name'] as String)
        .toSet();
    for (final col in ['list_price', 'discount_percent', 'discount_amount']) {
      if (!cols.contains(col)) {
        db.execute(
            'ALTER TABLE sale_items ADD COLUMN $col REAL NOT NULL DEFAULT 0');
      }
    }
    // ترقية قواعد أُنشئت قبل قفل المحاولات: نضيف أعمدة القفل إن نقصت.
    final userCols = db
        .select('PRAGMA table_info(users)')
        .map((r) => r['name'] as String)
        .toSet();
    if (!userCols.contains('failed_attempts')) {
      db.execute(
          'ALTER TABLE users ADD COLUMN failed_attempts INTEGER NOT NULL DEFAULT 0');
    }
    if (!userCols.contains('locked_until')) {
      db.execute('ALTER TABLE users ADD COLUMN locked_until TEXT');
    }
  }

  /// حارس الصلاحيات: يُنادى في منطق العمل نفسه، لا في الواجهة فقط،
  /// فحتى لو ظهر زر بالخطأ لمن لا صلاحية له، العملية تُرفض هنا.
  void _require(bool allowed, String action) {
    if (!allowed) {
      throw StateError('ليست لديك صلاحية $action');
    }
  }

  // ---------- الأدوية ----------

  /// قراءة كل الأدوية مع مجموع مخزون كل دواء بالشرائط.
  List<Medicine> listMedicines({String query = ''}) {
    final rows = _db.select('''
      SELECT m.*, COALESCE(SUM(s.quantity_strips), 0) AS stock_strips
      FROM medicines m
      LEFT JOIN stock s ON s.medicine_id = m.id
      WHERE m.name_ar LIKE ? OR m.name_en LIKE ? OR m.generic_name LIKE ?
      GROUP BY m.id
      ORDER BY m.name_ar
    ''', ['%$query%', '%$query%', '%$query%']);
    return rows.map(_medicineFromRow).toList();
  }

  Medicine _medicineFromRow(Row r) => Medicine(
        id: r['id'] as String,
        nameAr: r['name_ar'] as String,
        nameEn: r['name_en'] as String,
        genericName: r['generic_name'] as String,
        form: r['form'] as String,
        strength: r['strength'] as String,
        barcode: r['barcode'] as String,
        stripsPerBox: r['strips_per_box'] as int,
        boxPrice: (r['box_price'] as num).toDouble(),
        stripPrice: (r['strip_price'] as num?)?.toDouble(),
        publish: (r['publish'] as int) == 1,
        stockStrips: (r['stock_strips'] as num).toInt(),
      );

  /// إضافة دواء جديد أو تعديل دواء موجود (نفس الدالة، الفرق وجود الصف).
  /// الصيدلي والمالك فقط؛ الكاشير لا يعدّل أدوية ولا أسعاراً.
  void saveMedicine(Medicine m, {required AppUser actor}) {
    _require(actor.canEditMedicines, 'تعديل الأدوية والأسعار');
    final exists =
        _db.select('SELECT id FROM medicines WHERE id = ?', [m.id]).isNotEmpty;
    if (exists) {
      _db.execute('''
        UPDATE medicines SET name_ar=?, name_en=?, generic_name=?, form=?,
          strength=?, barcode=?, strips_per_box=?, box_price=?, strip_price=?,
          publish=?, updated_at=?
        WHERE id=?
      ''', [
        m.nameAr, m.nameEn, m.genericName, m.form, m.strength, m.barcode,
        m.stripsPerBox, m.boxPrice, m.stripPrice, m.publish ? 1 : 0, _now(),
        m.id,
      ]);
    } else {
      _db.execute('''
        INSERT INTO medicines (id, name_ar, name_en, generic_name, form,
          strength, barcode, strips_per_box, box_price, strip_price, publish,
          created_at, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ''', [
        m.id, m.nameAr, m.nameEn, m.genericName, m.form, m.strength,
        m.barcode, m.stripsPerBox, m.boxPrice, m.stripPrice,
        m.publish ? 1 : 0, _now(), _now(),
      ]);
    }
  }

  // ---------- المخزون ----------

  /// إدخال تشغيلة جديدة: الكمية بالعلب والشرائط تتحول لشرائط قبل الحفظ.
  /// تاريخ الانتهاء ورقم التشغيلة اختياريان (قرار عمار).
  void addStock({
    required Medicine medicine,
    required int boxes,
    required int strips,
    String? expiryDate,
    String? batchNo,
    required AppUser actor,
  }) {
    _require(actor.canManageStock, 'إدخال المخزون');
    final totalStrips = boxes * medicine.stripsPerBox + strips;
    _db.execute('''
      INSERT INTO stock (id, medicine_id, quantity_strips, expiry_date,
        batch_no, received_at)
      VALUES (?, ?, ?, ?, ?, ?)
    ''', [
      newId(),
      medicine.id,
      totalStrips,
      (expiryDate == null || expiryDate.isEmpty) ? null : expiryDate,
      (batchNo == null || batchNo.isEmpty) ? null : batchNo,
      _now(),
    ]);
  }

  // ---------- البيع ----------

  /// تنفيذ عملية بيع كاملة داخل معاملة واحدة (Transaction):
  /// إما تنجح كلها أو لا يتغير شيء. الخصم من التشغيلة الأقرب انتهاءً أولاً.
  /// ترمي StateError برسالة عربية إن كان المخزون لا يكفي.
  void sell(List<CartLine> lines, String paymentMethod,
      {required AppUser actor}) {
    _require(actor.canSell, 'البيع');
    // فحص التعديلات أولاً: خصم بين 0 و100، وسعر بديل لا يكون سالباً.
    // الخصم للكاشير أيضاً لأنه جزء من البيعة (قرار موثق يحتاج تأكيد عمار).
    for (final line in lines) {
      if (line.hasAdjustment) _require(actor.canDiscount, 'الخصم');
      if (line.discountPercent < 0 || line.discountPercent > 100) {
        throw StateError('نسبة الخصم يجب أن تكون بين 0 و100');
      }
      if ((line.priceOverride ?? 0) < 0) {
        throw StateError('السعر المعدّل لا يمكن أن يكون سالباً');
      }
    }
    // فحص المخزون قبل أي كتابة.
    for (final line in lines) {
      final available = _db.select(
        'SELECT COALESCE(SUM(quantity_strips),0) AS q FROM stock WHERE medicine_id = ?',
        [line.medicine.id],
      ).first['q'] as int;
      if (available < line.stripsNeeded) {
        throw StateError(
            'مخزون ${line.medicine.nameAr} لا يكفي: المتوفر ${line.medicine.stockLabel}');
      }
    }

    final total = lines.fold<double>(0, (sum, l) => sum + l.lineTotal);
    final saleId = newId();

    _db.execute('BEGIN');
    try {
      _db.execute(
        'INSERT INTO sales (id, total, payment_method, sold_at, sold_by) '
        'VALUES (?, ?, ?, ?, ?)',
        [saleId, total, paymentMethod, _now(), actor.id],
      );
      for (final line in lines) {
        _db.execute('''
          INSERT INTO sale_items (id, sale_id, medicine_id, unit, quantity,
            list_price, unit_price, discount_percent, discount_amount,
            strips_deducted)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ''', [
          newId(), saleId, line.medicine.id, line.unit, line.quantity,
          line.listUnitPrice, // سعر المنتج الأصلي وقت البيع
          line.unitPrice, // سعر البيع الفعلي بعد التعديل والخصم
          line.discountPercent,
          line.discountAmount,
          line.stripsNeeded,
        ]);
        _deductStock(line.medicine.id, line.stripsNeeded);
      }
      _db.execute('COMMIT');
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }

  // ---------- المستخدمون والدخول بالرقم السري ----------

  /// عدد مرات تكرار التشفير في PBKDF2. كلما زاد صار تخمين الرقم أبطأ
  /// على من يسرق ملف قاعدة البيانات، وصار الدخول أبطأ قليلاً علينا أيضاً
  /// (نحو نصف ثانية). الرقم محفوظ داخل البصمة نفسها، فرفعه لاحقاً لا يكسر
  /// الحسابات القديمة: تُرقّى بصماتها عند أول دخول ناجح.
  static const int pinIterations = 100000;

  /// محاولات خاطئة متتالية قبل القفل المؤقت، ومدة القفل.
  static const int maxFailedAttempts = 5;
  static const Duration lockDuration = Duration(minutes: 5);

  /// بصمة الرقم السري بدالة بطيئة اسمها PBKDF2:
  /// نخلط الرقم بملح عشوائي خاص بكل مستخدم، ثم نعيد تشفيره 100 ألف مرة.
  /// الفكرة: الدخول الصحيح يتحمل نصف ثانية، لكن من يسرق الدفتر ويجرّب
  /// كل أرقام 4 خانات (10 آلاف احتمال) يدفع نصف ثانية عن كل احتمال،
  /// فيصير التخمين أياماً بدل ثوانٍ كما كان مع SHA-256 السريع وحده.
  /// الصيغة المحفوظة: "pbkdf2:عدد التكرارات:الملح:البصمة".
  static String hashPin(String pin, String salt,
      {int iterations = pinIterations}) {
    final hmac = Hmac(sha256, utf8.encode(pin));
    // كتلة واحدة تكفي لأن بصمة SHA-256 طولها 32 بايتاً وهو ما نريده.
    var u = hmac.convert([..._hexToBytes(salt), 0, 0, 0, 1]).bytes;
    final out = List<int>.from(u);
    for (var i = 1; i < iterations; i++) {
      u = hmac.convert(u).bytes;
      for (var j = 0; j < out.length; j++) {
        out[j] ^= u[j];
      }
    }
    return out.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  /// البصمة القديمة السريعة (SHA-256 مرة واحدة)، للتحقق من حسابات
  /// أُنشئت قبل التشديد فقط، وتُستبدل تلقائياً عند أول دخول ناجح.
  static String legacyHashPin(String pin, String salt) =>
      sha256.convert(utf8.encode('$salt:$pin')).toString();

  static List<int> _hexToBytes(String hex) => [
        for (var i = 0; i + 1 < hex.length; i += 2)
          int.parse(hex.substring(i, i + 2), radix: 16),
      ];

  static String _newSalt() {
    final r = Random.secure();
    return List<int>.generate(16, (_) => r.nextInt(256))
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
  }

  /// بصمة جديدة كاملة الصيغة لرقم سري، بملح جديد كل مرة.
  static String _newPinHash(String pin) {
    final salt = _newSalt();
    return 'pbkdf2:$pinIterations:$salt:${hashPin(pin, salt)}';
  }

  /// هل يوجد مستخدمون أصلاً؟ فارغ = أول تشغيل، ننشئ حساب المالك.
  bool get hasUsers =>
      _db.select('SELECT COUNT(*) AS c FROM users').first['c'] as int > 0;

  List<AppUser> listUsers() => _db
      .select('SELECT id, name, role FROM users ORDER BY name')
      .map((r) => AppUser(
            id: r['id'] as String,
            name: r['name'] as String,
            role: r['role'] as String,
          ))
      .toList();

  /// إنشاء مستخدم برقم سري من 4 إلى 6 أرقام. يرمي StateError برسالة عربية عند الخطأ.
  /// أول مستخدم (المالك عند أول تشغيل) يُنشأ بلا فاعل، وبعدها المالك وحده يضيف.
  AppUser createUser({
    required String name,
    required String role,
    required String pin,
    AppUser? actor,
  }) {
    if (hasUsers) {
      if (actor == null) throw StateError('ليست لديك صلاحية إضافة مستخدمين');
      _require(actor.canManageUsers, 'إضافة مستخدمين');
    }
    if (name.trim().isEmpty) throw StateError('اسم المستخدم مطلوب');
    if (!RegExp(r'^\d{4,6}$').hasMatch(pin)) {
      throw StateError('الرقم السري يجب أن يكون من 4 إلى 6 أرقام');
    }
    final duplicate = _db
        .select('SELECT id FROM users WHERE name = ?', [name.trim()])
        .isNotEmpty;
    if (duplicate) throw StateError('يوجد مستخدم بهذا الاسم أصلاً');
    final user = AppUser(id: newId(), name: name.trim(), role: role);
    _db.execute(
      'INSERT INTO users (id, name, role, pin_hash) VALUES (?, ?, ?, ?)',
      [user.id, user.name, user.role, _newPinHash(pin)],
    );
    return user;
  }

  /// التحقق من الرقم السري مع قفل المحاولات:
  /// 5 أخطاء متتالية تقفل الحساب 5 دقائق، حتى لو كُتب الرقم الصحيح أثناء القفل.
  /// الدخول الناجح يصفّر عدّاد الأخطاء، ويرقّي البصمة القديمة إلى PBKDF2 إن وجدت.
  /// [now] للاختبارات فقط، حتى نجرّب القفل دون انتظار حقيقي.
  LoginResult verifyPin(String userId, String pin, {DateTime? now}) {
    final moment = now ?? DateTime.now();
    final rows = _db.select(
        'SELECT id, name, role, pin_hash, failed_attempts, locked_until '
        'FROM users WHERE id = ?',
        [userId]);
    if (rows.isEmpty) return const LoginResult.fail('المستخدم غير موجود');
    final row = rows.first;

    final lockedUntilText = row['locked_until'] as String?;
    if (lockedUntilText != null) {
      final lockedUntil = DateTime.parse(lockedUntilText);
      if (moment.isBefore(lockedUntil)) {
        final remain = lockedUntil.difference(moment);
        final minutes = remain.inMinutes + (remain.inSeconds % 60 > 0 ? 1 : 0);
        return LoginResult.fail(
            'الحساب مقفل مؤقتاً لكثرة المحاولات الخاطئة. حاول بعد $minutes دقيقة');
      }
    }

    final stored = row['pin_hash'] as String;
    var matched = false;
    var needsUpgrade = false;
    if (stored.startsWith('pbkdf2:')) {
      final parts = stored.split(':');
      if (parts.length == 4) {
        final iterations = int.tryParse(parts[1]) ?? pinIterations;
        matched = hashPin(pin, parts[2], iterations: iterations) == parts[3];
        needsUpgrade = matched && iterations < pinIterations;
      }
    } else {
      // صيغة قديمة "ملح:بصمة SHA-256".
      final parts = stored.split(':');
      if (parts.length == 2) {
        matched = legacyHashPin(pin, parts[0]) == parts[1];
        needsUpgrade = matched;
      }
    }

    if (!matched) {
      final attempts = (row['failed_attempts'] as int) + 1;
      if (attempts >= maxFailedAttempts) {
        _db.execute(
          'UPDATE users SET failed_attempts = 0, locked_until = ? WHERE id = ?',
          [moment.add(lockDuration).toIso8601String(), userId],
        );
        return const LoginResult.fail(
            'أخطأت 5 مرات. قُفل الحساب 5 دقائق، ثم حاول من جديد');
      }
      _db.execute('UPDATE users SET failed_attempts = ? WHERE id = ?',
          [attempts, userId]);
      return LoginResult.fail(
          'الرقم السري غير صحيح. تبقى ${maxFailedAttempts - attempts} محاولات قبل القفل');
    }

    // نجاح: صفّر العدّاد والقفل، ورقِّ البصمة القديمة أو الضعيفة.
    _db.execute(
      'UPDATE users SET failed_attempts = 0, locked_until = NULL'
      '${needsUpgrade ? ', pin_hash = ?' : ''} WHERE id = ?',
      [if (needsUpgrade) _newPinHash(pin), userId],
    );
    return LoginResult.ok(AppUser(
      id: row['id'] as String,
      name: row['name'] as String,
      role: row['role'] as String,
    ));
  }

  /// المالك يعيد تعيين الرقم السري لمستخدم آخر (نسي رقمه مثلاً)،
  /// ويُرفع عنه القفل وعدّاد الأخطاء معاً. لا يعيد تعيين رقمه هو من هنا.
  void resetPin({
    required AppUser actor,
    required String targetUserId,
    required String newPin,
  }) {
    _require(actor.canManageUsers, 'إعادة تعيين الأرقام السرية');
    if (actor.id == targetUserId) {
      throw StateError('لا تعيد تعيين رقمك أنت من هنا');
    }
    if (!RegExp(r'^\d{4,6}$').hasMatch(newPin)) {
      throw StateError('الرقم السري يجب أن يكون من 4 إلى 6 أرقام');
    }
    final exists = _db
        .select('SELECT id FROM users WHERE id = ?', [targetUserId])
        .isNotEmpty;
    if (!exists) throw StateError('المستخدم غير موجود');
    _db.execute(
      'UPDATE users SET pin_hash = ?, failed_attempts = 0, locked_until = NULL '
      'WHERE id = ?',
      [_newPinHash(newPin), targetUserId],
    );
  }

  // ---------- الجلسة: تبقى حتى الخروج اليدوي ----------

  /// حفظ من سجّل دخوله في جدول settings، فيبقى مسجلاً بعد إغلاق التطبيق
  /// وفتحه، حتى يضغط زر الخروج بنفسه (قرار عمار).
  /// المقايضة الأمنية: من يمسك التلفون مفتوحاً يدخل باسم آخر من سجّل دخوله،
  /// لذلك زر الخروج مهم عند تبديل الوردية. لا يُحفظ الرقم السري ولا بصمته هنا،
  /// فقط رقم تعريف المستخدم.
  void saveSession(String userId) {
    _db.execute(
      'INSERT INTO settings (key, value) VALUES (?, ?) '
      'ON CONFLICT(key) DO UPDATE SET value = excluded.value',
      ['session_user_id', userId],
    );
  }

  /// المستخدم المسجل من جلسة سابقة، إن وجد وما زال حسابه موجوداً.
  AppUser? restoreSession() {
    final rows = _db.select(
        "SELECT value FROM settings WHERE key = 'session_user_id'");
    if (rows.isEmpty) return null;
    final id = rows.first['value'] as String;
    final users = _db
        .select('SELECT id, name, role FROM users WHERE id = ?', [id]);
    if (users.isEmpty) {
      clearSession();
      return null;
    }
    final r = users.first;
    return AppUser(
      id: r['id'] as String,
      name: r['name'] as String,
      role: r['role'] as String,
    );
  }

  void clearSession() {
    _db.execute("DELETE FROM settings WHERE key = 'session_user_id'");
  }

  // ---------- تنبيهات قرب الانتهاء ----------

  /// مدة التنبيه بالأيام (افتراضي 90) محفوظة في جدول settings.
  int get expiryAlertDays {
    final rows =
        _db.select("SELECT value FROM settings WHERE key = 'expiry_alert_days'");
    if (rows.isEmpty) return 90;
    return int.tryParse(rows.first['value'] as String) ?? 90;
  }

  /// تغيير مدة التنبيه إعدادٌ يخص المالك وحده.
  void setExpiryAlertDays(int days, {required AppUser actor}) {
    _require(actor.canChangeSettings, 'تغيير الإعدادات');
    _db.execute(
      'INSERT INTO settings (key, value) VALUES (?, ?) '
      'ON CONFLICT(key) DO UPDATE SET value = excluded.value',
      ['expiry_alert_days', '$days'],
    );
  }

  /// التشغيلات المنتهية فعلاً والتي تنتهي خلال [withinDays] يوماً،
  /// مرتبة بالأقرب انتهاءً. التشغيلات الفارغة أو بلا تاريخ لا تظهر.
  List<ExpiryAlert> expiringBatches({required int withinDays}) {
    final limit = DateTime.now().add(Duration(days: withinDays));
    final limitText = limit.toIso8601String().substring(0, 10);
    final rows = _db.select("""
      SELECT m.name_ar, m.strips_per_box, s.quantity_strips, s.batch_no,
             s.expiry_date
      FROM stock s
      JOIN medicines m ON m.id = s.medicine_id
      WHERE s.quantity_strips > 0
        AND s.expiry_date IS NOT NULL
        AND s.expiry_date <= ?
      ORDER BY s.expiry_date
    """, [limitText]);
    return rows
        .map((r) => ExpiryAlert(
              medicineName: r['name_ar'] as String,
              quantityStrips: r['quantity_strips'] as int,
              stripsPerBox: r['strips_per_box'] as int,
              batchNo: r['batch_no'] as String?,
              expiryDate: DateTime.parse(r['expiry_date'] as String),
            ))
        .toList();
  }

  /// خصم شرائط من تشغيلات دواء: الأقرب انتهاءً أولاً، وبلا تاريخ أخيراً.
  void _deductStock(String medicineId, int strips) {
    var remaining = strips;
    final batches = _db.select('''
      SELECT id, quantity_strips FROM stock
      WHERE medicine_id = ? AND quantity_strips > 0
      ORDER BY (expiry_date IS NULL), expiry_date, received_at
    ''', [medicineId]);
    for (final batch in batches) {
      if (remaining <= 0) break;
      final available = batch['quantity_strips'] as int;
      final take = remaining < available ? remaining : available;
      _db.execute('UPDATE stock SET quantity_strips = quantity_strips - ? WHERE id = ?',
          [take, batch['id']]);
      remaining -= take;
    }
  }
}
