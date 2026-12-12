// شاشات النواة: دخول بالرقم السري، أدوية وبحث، إضافة/تعديل، مخزون، بيع، تنبيهات انتهاء، مستخدمون.
// الشاشات تنادي دوال db.dart ولا تكتب SQL بنفسها. الشرح في EXPLAIN.md،
// وتوثيق المشروع بهيكل فصول مستند التخرج في docs/ (الفصلان الرابع والخامس).
import 'package:flutter/material.dart';

import 'db.dart';

void main() => runApp(const PharmacyApp());

class PharmacyApp extends StatelessWidget {
  const PharmacyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'نظام الصيدليات',
      debugShowCheckedModeBanner: false,
      // العربية واتجاه RTL لكل التطبيق
      locale: const Locale('ar'),
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child!,
      ),
      theme: ThemeData(
        fontFamily: 'Tajawal',
        colorSchemeSeed: const Color(0xFF0E7C66),
        useMaterial3: true,
      ),
      home: const HomeScreen(),
    );
  }
}

/// تنسيق مبلغ بالجنيه السوداني.
String sdg(double v) =>
    '${v == v.roundToDouble() ? v.toInt() : v.toStringAsFixed(2)} ج.س';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  PharmacyDb? db;
  AppUser? currentUser; // فارغ = لم يسجل أحد دخوله بعد
  int tab = 0;

  @override
  void initState() {
    super.initState();
    // فتح قاعدة البيانات مرة واحدة عند بدء التطبيق،
    // وعند اكتمال الفتح نعيد بناء الشاشة بـ setState.
    PharmacyDb.open().then((opened) => setState(() {
          db = opened;
          // الجلسة تبقى حتى الخروج اليدوي: إن سجّل أحد دخوله قبل إغلاق
          // التطبيق ولم يخرج، يرجع مسجلاً كما كان (قرار عمار).
          currentUser = opened.restoreSession();
        }));
  }

  @override
  Widget build(BuildContext context) {
    if (db == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    // أول تشغيل: لا مستخدمين بعد، ننشئ حساب المالك أولاً.
    if (!db!.hasUsers) {
      return SetupOwnerScreen(
        db: db!,
        onCreated: (user) => setState(() {
          db!.saveSession(user.id);
          currentUser = user;
        }),
      );
    }
    // لا دخول دون رقم سري.
    if (currentUser == null) {
      return LoginScreen(
        db: db!,
        onLoggedIn: (user) => setState(() {
          db!.saveSession(user.id);
          currentUser = user;
        }),
      );
    }
    final user = currentUser!;
    // التبويبات حسب الصلاحية: الكاشير بيع فقط، الصيدلي بلا تبويب مستخدمين،
    // المالك كل شيء. والإخفاء وحده لا يكفي: منطق العمل في db.dart يتحقق أيضاً.
    final tabs = <(NavigationDestination, Widget)>[
      if (user.canEditMedicines)
        (
          const NavigationDestination(
              icon: Icon(Icons.medication), label: 'الأدوية'),
          MedicinesScreen(db: db!, currentUser: user),
        ),
      (
        const NavigationDestination(
            icon: Icon(Icons.point_of_sale), label: 'البيع'),
        SellScreen(db: db!, seller: user, onSold: () => setState(() {})),
      ),
      if (user.canManageStock)
        (
          const NavigationDestination(
              icon: Icon(Icons.event_busy), label: 'الانتهاء'),
          ExpiryScreen(db: db!, currentUser: user),
        ),
      if (user.canManageUsers)
        (
          const NavigationDestination(
              icon: Icon(Icons.people), label: 'المستخدمون'),
          UsersScreen(db: db!, currentUser: user),
        ),
    ];
    if (tab >= tabs.length) tab = 0;
    return Scaffold(
      appBar: AppBar(
        title: Text('نظام الصيدليات — ${user.name} (${user.roleLabel})'),
        actions: [
          IconButton(
            icon: const Icon(Icons.logout),
            tooltip: 'تسجيل الخروج',
            onPressed: () => setState(() {
              db!.clearSession(); // الخروج اليدوي ينهي الجلسة المحفوظة
              currentUser = null;
              tab = 0;
            }),
          ),
        ],
      ),
      body: tabs[tab].$2,
      bottomNavigationBar: tabs.length < 2
          ? null
          : NavigationBar(
              selectedIndex: tab,
              onDestinationSelected: (i) => setState(() => tab = i),
              destinations: [for (final t in tabs) t.$1],
            ),
    );
  }
}

// ================= أول تشغيل: إنشاء حساب المالك =================

class SetupOwnerScreen extends StatefulWidget {
  final PharmacyDb db;
  final void Function(AppUser) onCreated;
  const SetupOwnerScreen(
      {super.key, required this.db, required this.onCreated});
  @override
  State<SetupOwnerScreen> createState() => _SetupOwnerScreenState();
}

class _SetupOwnerScreenState extends State<SetupOwnerScreen> {
  final name = TextEditingController();
  final pin = TextEditingController();
  final pinAgain = TextEditingController();

  void create() {
    if (pin.text != pinAgain.text) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('الرقمان السريان غير متطابقين')));
      return;
    }
    try {
      final user = widget.db
          .createUser(name: name.text, role: 'owner', pin: pin.text);
      widget.onCreated(user);
    } on StateError catch (e) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('أهلاً بك — إنشاء حساب المالك')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('هذا أول تشغيل. أنشئ حساب مالك الصيدلية، '
              'وهو من يضيف باقي المستخدمين لاحقاً.'),
          const SizedBox(height: 16),
          TextField(
            controller: name,
            decoration: const InputDecoration(
                labelText: 'اسم المالك', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          PinField(controller: pin, label: 'رقم سري من 4 إلى 6 أرقام'),
          const SizedBox(height: 12),
          PinField(controller: pinAgain, label: 'أعد كتابة الرقم السري'),
          const SizedBox(height: 16),
          FilledButton(onPressed: create, child: const Text('إنشاء الحساب والدخول')),
        ],
      ),
    );
  }
}

/// خانة رقم سري: أرقام فقط، ومخفية أثناء الكتابة.
class PinField extends StatelessWidget {
  final TextEditingController controller;
  final String label;
  const PinField({super.key, required this.controller, required this.label});

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      keyboardType: TextInputType.number,
      obscureText: true,
      maxLength: 6,
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
        counterText: '',
      ),
    );
  }
}

// ================= تسجيل الدخول =================

class LoginScreen extends StatefulWidget {
  final PharmacyDb db;
  final void Function(AppUser) onLoggedIn;
  const LoginScreen({super.key, required this.db, required this.onLoggedIn});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  AppUser? selected;
  final pin = TextEditingController();

  void login() {
    if (selected == null) return;
    final result = widget.db.verifyPin(selected!.id, pin.text);
    if (!result.ok) {
      // الرسالة من منطق العمل: خطأ مع عدد المحاولات الباقية، أو قفل مؤقت.
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(result.error!)));
      pin.clear();
      return;
    }
    widget.onLoggedIn(result.user!);
  }

  @override
  Widget build(BuildContext context) {
    final users = widget.db.listUsers();
    selected ??= users.isEmpty ? null : users.first;
    return Scaffold(
      appBar: AppBar(title: const Text('تسجيل الدخول')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('من أنت؟ اختر اسمك ثم اكتب رقمك السري.'),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            children: [
              for (final u in users)
                ChoiceChip(
                  label: Text('${u.name} (${u.roleLabel})'),
                  selected: selected?.id == u.id,
                  onSelected: (_) => setState(() => selected = u),
                ),
            ],
          ),
          const SizedBox(height: 16),
          PinField(controller: pin, label: 'الرقم السري'),
          const SizedBox(height: 16),
          FilledButton(onPressed: login, child: const Text('دخول')),
        ],
      ),
    );
  }
}

// ================= تنبيهات قرب الانتهاء =================

class ExpiryScreen extends StatefulWidget {
  final PharmacyDb db;
  final AppUser currentUser;
  const ExpiryScreen({super.key, required this.db, required this.currentUser});
  @override
  State<ExpiryScreen> createState() => _ExpiryScreenState();
}

class _ExpiryScreenState extends State<ExpiryScreen> {
  @override
  Widget build(BuildContext context) {
    final days = widget.db.expiryAlertDays;
    final alerts = widget.db.expiringBatches(withinDays: days);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Text(widget.currentUser.canChangeSettings
                  ? 'ننبّه قبل الانتهاء بـ: '
                  : 'ننبّه قبل الانتهاء بـ $days يوماً (يضبطها المالك)'),
              if (widget.currentUser.canChangeSettings)
                DropdownButton<int>(
                  value: days,
                  items: const [
                    DropdownMenuItem(value: 30, child: Text('30 يوماً')),
                    DropdownMenuItem(value: 60, child: Text('60 يوماً')),
                    DropdownMenuItem(value: 90, child: Text('90 يوماً')),
                    DropdownMenuItem(value: 180, child: Text('180 يوماً')),
                  ],
                  onChanged: (v) => setState(() => widget.db
                      .setExpiryAlertDays(v!, actor: widget.currentUser)),
                ),
            ],
          ),
        ),
        Expanded(
          child: alerts.isEmpty
              ? const Center(
                  child: Text('لا تشغيلات منتهية أو قريبة الانتهاء. تمام.'))
              : ListView.builder(
                  itemCount: alerts.length,
                  itemBuilder: (context, i) {
                    final a = alerts[i];
                    return ListTile(
                      leading: Icon(
                        a.expired ? Icons.dangerous : Icons.warning_amber,
                        color: a.expired ? Colors.red : Colors.orange,
                      ),
                      title: Text(a.medicineName),
                      subtitle: Text(
                        'الكمية: ${a.quantityLabel}'
                        '${a.batchNo == null || a.batchNo!.isEmpty ? '' : ' • تشغيلة ${a.batchNo}'}'
                        '\nينتهي في ${a.expiryDate.toIso8601String().substring(0, 10)}'
                        ' — ${a.expired ? 'انتهى قبل ${-a.daysLeft} يوم' : a.daysLeft == 0 ? 'ينتهي اليوم' : 'تبقى ${a.daysLeft} يوم'}',
                      ),
                      isThreeLine: true,
                    );
                  },
                ),
        ),
      ],
    );
  }
}

// ================= المستخدمون =================

class UsersScreen extends StatefulWidget {
  final PharmacyDb db;
  final AppUser currentUser;
  const UsersScreen({super.key, required this.db, required this.currentUser});
  @override
  State<UsersScreen> createState() => _UsersScreenState();
}

class _UsersScreenState extends State<UsersScreen> {
  Future<void> addUser() async {
    final name = TextEditingController();
    final pin = TextEditingController();
    var role = 'cashier';
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('مستخدم جديد'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: name,
                decoration: const InputDecoration(
                    labelText: 'الاسم', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: role,
                decoration: const InputDecoration(
                    labelText: 'الدور', border: OutlineInputBorder()),
                items: const [
                  DropdownMenuItem(value: 'pharmacist', child: Text('صيدلي')),
                  DropdownMenuItem(value: 'cashier', child: Text('كاشير')),
                  DropdownMenuItem(value: 'owner', child: Text('مالك')),
                ],
                onChanged: (v) => setDialogState(() => role = v!),
              ),
              const SizedBox(height: 12),
              PinField(controller: pin, label: 'رقم سري من 4 إلى 6 أرقام'),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('رجوع')),
            FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('إضافة')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    try {
      widget.db.createUser(
          name: name.text, role: role, pin: pin.text, actor: widget.currentUser);
      setState(() {});
    } on StateError catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  /// المالك يعيد تعيين رقم سري مستخدم نسي رقمه، فيُرفع قفله أيضاً.
  Future<void> resetPin(AppUser target) async {
    final pin = TextEditingController();
    final pinAgain = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('رقم سري جديد لـ${target.name}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            PinField(controller: pin, label: 'رقم سري من 4 إلى 6 أرقام'),
            const SizedBox(height: 12),
            PinField(controller: pinAgain, label: 'أعد كتابة الرقم السري'),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('رجوع')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('تعيين')),
        ],
      ),
    );
    if (ok != true) return;
    if (pin.text != pinAgain.text) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('الرقمان السريان غير متطابقين')));
      }
      return;
    }
    try {
      widget.db.resetPin(
          actor: widget.currentUser,
          targetUserId: target.id,
          newPin: pin.text);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('عُيّن رقم سري جديد لـ${target.name} ورُفع قفله')));
      }
    } on StateError catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final users = widget.db.listUsers();
    return Scaffold(
      body: ListView.builder(
        itemCount: users.length,
        itemBuilder: (context, i) {
          final u = users[i];
          return ListTile(
            leading: const Icon(Icons.person),
            title: Text(u.name),
            subtitle: Text(u.roleLabel),
            trailing: u.id == widget.currentUser.id
                ? const Chip(label: Text('أنت'))
                : IconButton(
                    icon: const Icon(Icons.lock_reset),
                    tooltip: 'إعادة تعيين الرقم السري',
                    onPressed: () => resetPin(u),
                  ),
          );
        },
      ),
      floatingActionButton: widget.currentUser.isOwner
          ? FloatingActionButton.extended(
              icon: const Icon(Icons.person_add),
              label: const Text('مستخدم جديد'),
              onPressed: addUser,
            )
          : null,
    );
  }
}

// ================= قائمة الأدوية =================

class MedicinesScreen extends StatefulWidget {
  final PharmacyDb db;
  final AppUser currentUser;
  const MedicinesScreen(
      {super.key, required this.db, required this.currentUser});
  @override
  State<MedicinesScreen> createState() => _MedicinesScreenState();
}

class _MedicinesScreenState extends State<MedicinesScreen> {
  String query = '';

  @override
  Widget build(BuildContext context) {
    // كل إعادة بناء تقرأ القائمة طازجة من قاعدة البيانات.
    final medicines = widget.db.listMedicines(query: query);
    return Scaffold(
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              decoration: const InputDecoration(
                hintText: 'ابحث بالاسم العربي أو الإنجليزي أو العلمي',
                prefixIcon: Icon(Icons.search),
                border: OutlineInputBorder(),
              ),
              onChanged: (v) => setState(() => query = v.trim()),
            ),
          ),
          Expanded(
            child: medicines.isEmpty
                ? const Center(child: Text('لا توجد أدوية بعد. أضف أول دواء.'))
                : ListView.builder(
                    itemCount: medicines.length,
                    itemBuilder: (context, i) {
                      final m = medicines[i];
                      return ListTile(
                        title: Text(m.nameAr),
                        subtitle: Text(
                          '${m.genericName} ${m.strength}\n'
                          'المخزون: ${m.stockLabel} • العلبة ${sdg(m.boxPrice)}'
                          '${m.stripsPerBox > 1 ? ' • الشريط ${sdg(m.effectiveStripPrice)}' : ''}'
                          '${m.publish ? '' : ' • غير منشور'}',
                        ),
                        isThreeLine: true,
                        trailing: widget.currentUser.canManageStock
                            ? IconButton(
                                icon: const Icon(Icons.add_box_outlined),
                                tooltip: 'إدخال مخزون',
                                onPressed: () async {
                                  await Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => AddStockScreen(
                                          db: widget.db,
                                          medicine: m,
                                          currentUser: widget.currentUser),
                                    ),
                                  );
                                  setState(() {}); // تحديث القائمة بعد الرجوع
                                },
                              )
                            : null,
                        onTap: widget.currentUser.canEditMedicines
                            ? () async {
                                await Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => MedicineFormScreen(
                                        db: widget.db,
                                        medicine: m,
                                        currentUser: widget.currentUser),
                                  ),
                                );
                                setState(() {});
                              }
                            : null,
                      );
                    },
                  ),
          ),
        ],
      ),
      floatingActionButton: widget.currentUser.canEditMedicines
          ? FloatingActionButton.extended(
              icon: const Icon(Icons.add),
              label: const Text('دواء جديد'),
              onPressed: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => MedicineFormScreen(
                          db: widget.db, currentUser: widget.currentUser)),
                );
                setState(() {});
              },
            )
          : null,
    );
  }
}

// ================= إضافة / تعديل دواء =================

class MedicineFormScreen extends StatefulWidget {
  final PharmacyDb db;
  final AppUser currentUser;
  final Medicine? medicine; // فارغ = إضافة، موجود = تعديل
  const MedicineFormScreen(
      {super.key, required this.db, required this.currentUser, this.medicine});
  @override
  State<MedicineFormScreen> createState() => _MedicineFormScreenState();
}

class _MedicineFormScreenState extends State<MedicineFormScreen> {
  final nameAr = TextEditingController();
  final nameEn = TextEditingController();
  final generic = TextEditingController();
  final form = TextEditingController();
  final strength = TextEditingController();
  final barcode = TextEditingController();
  final stripsPerBox = TextEditingController(text: '1');
  final boxPrice = TextEditingController();
  final stripPrice = TextEditingController();
  bool publish = true;

  @override
  void initState() {
    super.initState();
    final m = widget.medicine;
    if (m != null) {
      nameAr.text = m.nameAr;
      nameEn.text = m.nameEn;
      generic.text = m.genericName;
      form.text = m.form;
      strength.text = m.strength;
      barcode.text = m.barcode;
      stripsPerBox.text = '${m.stripsPerBox}';
      boxPrice.text = '${m.boxPrice}';
      stripPrice.text = m.stripPrice == null ? '' : '${m.stripPrice}';
      publish = m.publish;
    }
  }

  void save() {
    if (nameAr.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('اسم الدواء بالعربية مطلوب')));
      return;
    }
    final m = widget.medicine ?? Medicine(id: newId(), nameAr: '');
    m.nameAr = nameAr.text.trim();
    m.nameEn = nameEn.text.trim();
    m.genericName = generic.text.trim();
    m.form = form.text.trim();
    m.strength = strength.text.trim();
    m.barcode = barcode.text.trim();
    m.stripsPerBox = int.tryParse(stripsPerBox.text) ?? 1;
    if (m.stripsPerBox < 1) m.stripsPerBox = 1;
    m.boxPrice = double.tryParse(boxPrice.text) ?? 0;
    m.stripPrice = double.tryParse(stripPrice.text); // فارغ = محسوب تلقائياً
    m.publish = publish;
    try {
      widget.db.saveMedicine(m, actor: widget.currentUser);
    } on StateError catch (e) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
      return;
    }
    Navigator.pop(context);
  }

  Widget field(TextEditingController c, String label,
          {TextInputType? keyboard}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          controller: c,
          keyboardType: keyboard,
          decoration:
              InputDecoration(labelText: label, border: const OutlineInputBorder()),
        ),
      );

  @override
  Widget build(BuildContext context) {
    const number = TextInputType.numberWithOptions(decimal: true);
    return Scaffold(
      appBar: AppBar(
          title: Text(widget.medicine == null ? 'دواء جديد' : 'تعديل دواء')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          field(nameAr, 'الاسم التجاري بالعربية *'),
          field(nameEn, 'الاسم بالإنجليزية'),
          field(generic, 'الاسم العلمي (المادة الفعالة)'),
          field(form, 'الشكل (أقراص، شراب، حقن...)'),
          field(strength, 'التركيز (500mg مثلاً)'),
          field(barcode, 'الباركود إن وجد'),
          field(stripsPerBox, 'عدد الشرائط في العلبة (1 = لا يُجزأ)',
              keyboard: TextInputType.number),
          field(boxPrice, 'سعر العلبة بالجنيه السوداني', keyboard: number),
          field(stripPrice, 'سعر الشريط (اختياري، فارغ = محسوب من العلبة)',
              keyboard: number),
          SwitchListTile(
            title: const Text('يظهر للمواطن في البحث'),
            value: publish,
            onChanged: (v) => setState(() => publish = v),
          ),
          const SizedBox(height: 16),
          FilledButton(onPressed: save, child: const Text('حفظ')),
        ],
      ),
    );
  }
}

// ================= إدخال مخزون =================

class AddStockScreen extends StatefulWidget {
  final PharmacyDb db;
  final Medicine medicine;
  final AppUser currentUser;
  const AddStockScreen(
      {super.key,
      required this.db,
      required this.medicine,
      required this.currentUser});
  @override
  State<AddStockScreen> createState() => _AddStockScreenState();
}

class _AddStockScreenState extends State<AddStockScreen> {
  final boxes = TextEditingController(text: '0');
  final strips = TextEditingController(text: '0');
  final batchNo = TextEditingController();
  DateTime? expiry; // اختياري

  Future<void> pickExpiry() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime.now().add(const Duration(days: 365)),
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 3650)),
    );
    if (picked != null) setState(() => expiry = picked);
  }

  void save() {
    final b = int.tryParse(boxes.text) ?? 0;
    final s = int.tryParse(strips.text) ?? 0;
    if (b == 0 && s == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('أدخل كمية بالعلب أو الشرائط')));
      return;
    }
    try {
      widget.db.addStock(
        medicine: widget.medicine,
        boxes: b,
        strips: s,
        expiryDate: expiry?.toIso8601String().substring(0, 10),
        batchNo: batchNo.text.trim(),
        actor: widget.currentUser,
      );
    } on StateError catch (e) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
      return;
    }
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.medicine;
    return Scaffold(
      appBar: AppBar(title: Text('إدخال مخزون: ${m.nameAr}')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('المخزون الحالي: ${m.stockLabel}'),
          const SizedBox(height: 16),
          TextField(
            controller: boxes,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
                labelText: 'عدد العلب', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          if (m.stripsPerBox > 1)
            TextField(
              controller: strips,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                  labelText: 'شرائط إضافية', border: OutlineInputBorder()),
            ),
          const SizedBox(height: 12),
          TextField(
            controller: batchNo,
            decoration: const InputDecoration(
                labelText: 'رقم التشغيلة (اختياري)',
                border: OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          ListTile(
            title: Text(expiry == null
                ? 'تاريخ الانتهاء (اختياري)'
                : 'ينتهي في ${expiry!.toIso8601String().substring(0, 10)}'),
            trailing: const Icon(Icons.calendar_month),
            onTap: pickExpiry,
          ),
          const SizedBox(height: 16),
          FilledButton(onPressed: save, child: const Text('إضافة للمخزون')),
        ],
      ),
    );
  }
}

// ================= البيع =================

class SellScreen extends StatefulWidget {
  final PharmacyDb db;
  final AppUser seller; // من يبيع الآن، يُسجل في الفاتورة sold_by
  final VoidCallback onSold;
  const SellScreen(
      {super.key, required this.db, required this.seller, required this.onSold});
  @override
  State<SellScreen> createState() => _SellScreenState();
}

class _SellScreenState extends State<SellScreen> {
  String query = '';
  final List<CartLine> cart = [];
  String payment = 'cash'; // كاش / تحويل بنكي فقط، الدين مؤجل

  double get total => cart.fold(0, (sum, l) => sum + l.lineTotal);

  void addToCart(Medicine m) {
    setState(() {
      final existing = cart.where((l) => l.medicine.id == m.id);
      if (existing.isEmpty) {
        cart.add(CartLine(m,
            unit: m.stripsPerBox > 1 ? 'strip' : 'box'));
      } else {
        existing.first.quantity++;
      }
    });
  }

  /// تعديل سعر صنف أو إضافة خصم لهذه البيعة فقط، دون مساس بسعر المنتج.
  Future<void> adjustLine(CartLine line) async {
    final priceCtrl = TextEditingController(
        text: line.priceOverride == null ? '' : '${line.priceOverride}');
    final discountCtrl = TextEditingController(
        text: line.discountPercent == 0 ? '' : '${line.discountPercent}');
    const number = TextInputType.numberWithOptions(decimal: true);
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('سعر وخصم: ${line.medicine.nameAr}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('سعر المنتج الأصلي: ${sdg(line.listUnitPrice)} '
                'لـ${line.unit == 'box' ? 'العلبة' : 'الشريط'}، '
                'ولن يتغير بهذا التعديل.'),
            const SizedBox(height: 12),
            TextField(
              controller: priceCtrl,
              keyboardType: number,
              decoration: const InputDecoration(
                labelText: 'سعر بديل لهذه البيعة (اختياري)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: discountCtrl,
              keyboardType: number,
              decoration: const InputDecoration(
                labelText: 'خصم بالنسبة المئوية % (اختياري)',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              priceCtrl.clear();
              discountCtrl.clear();
              Navigator.pop(context, true);
            },
            child: const Text('إلغاء التعديل'),
          ),
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('رجوع')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('تطبيق')),
        ],
      ),
    );
    if (result != true) return;
    final percent = double.tryParse(discountCtrl.text) ?? 0;
    if (percent < 0 || percent > 100) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('نسبة الخصم يجب أن تكون بين 0 و100')));
      }
      return;
    }
    setState(() {
      line.priceOverride = double.tryParse(priceCtrl.text);
      line.discountPercent = percent;
    });
  }

  void confirmSale() {
    if (cart.isEmpty) return;
    try {
      widget.db.sell(cart, payment, actor: widget.seller);
      setState(cart.clear);
      widget.onSold();
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم البيع وخُصم من المخزون')));
    } on StateError catch (e) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final medicines = widget.db.listMedicines(query: query);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            decoration: const InputDecoration(
              hintText: 'ابحث عن دواء لإضافته للفاتورة',
              prefixIcon: Icon(Icons.search),
              border: OutlineInputBorder(),
            ),
            onChanged: (v) => setState(() => query = v.trim()),
          ),
        ),
        SizedBox(
          height: 180,
          child: ListView.builder(
            itemCount: medicines.length,
            itemBuilder: (context, i) {
              final m = medicines[i];
              return ListTile(
                dense: true,
                title: Text(m.nameAr),
                subtitle: Text('المتوفر: ${m.stockLabel}'),
                trailing: const Icon(Icons.add_shopping_cart),
                onTap: () => addToCart(m),
              );
            },
          ),
        ),
        const Divider(),
        Expanded(
          child: cart.isEmpty
              ? const Center(child: Text('الفاتورة فارغة'))
              : ListView.builder(
                  itemCount: cart.length,
                  itemBuilder: (context, i) {
                    final line = cart[i];
                    final m = line.medicine;
                    return ListTile(
                      title: Text(m.nameAr),
                      subtitle: Text(line.hasAdjustment
                          ? 'الأصلي ${sdg(line.listUnitPrice)} ← '
                              '${sdg(line.unitPrice)}'
                              '${line.discountPercent > 0 ? ' (خصم ${line.discountPercent}%)' : ''}'
                              ' × ${line.quantity} = ${sdg(line.lineTotal)}'
                          : '${sdg(line.unitPrice)} × ${line.quantity} = ${sdg(line.lineTotal)}'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.percent),
                            tooltip: 'تعديل السعر أو خصم لهذه البيعة',
                            onPressed: () => adjustLine(line),
                          ),
                          if (m.stripsPerBox > 1)
                            DropdownButton<String>(
                              value: line.unit,
                              items: const [
                                DropdownMenuItem(
                                    value: 'strip', child: Text('شريط')),
                                DropdownMenuItem(
                                    value: 'box', child: Text('علبة')),
                              ],
                              // تغيير الوحدة يلغي السعر البديل،
                              // لأنه كان محسوباً على الوحدة السابقة.
                              onChanged: (v) => setState(() {
                                line.unit = v!;
                                line.priceOverride = null;
                              }),
                            ),
                          IconButton(
                            icon: const Icon(Icons.remove),
                            onPressed: () => setState(() {
                              line.quantity--;
                              if (line.quantity <= 0) cart.removeAt(i);
                            }),
                          ),
                          Text('${line.quantity}'),
                          IconButton(
                            icon: const Icon(Icons.add),
                            onPressed: () =>
                                setState(() => line.quantity++),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              Row(
                children: [
                  const Text('طريقة الدفع: '),
                  ChoiceChip(
                    label: const Text('كاش'),
                    selected: payment == 'cash',
                    onSelected: (_) => setState(() => payment = 'cash'),
                  ),
                  const SizedBox(width: 8),
                  ChoiceChip(
                    label: const Text('تحويل بنكي'),
                    selected: payment == 'bank_transfer',
                    onSelected: (_) =>
                        setState(() => payment = 'bank_transfer'),
                  ),
                  const Spacer(),
                  Text('المجموع: ${sdg(total)}',
                      style: Theme.of(context).textTheme.titleMedium),
                ],
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: cart.isEmpty ? null : confirmSale,
                  child: const Text('تأكيد البيع'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
