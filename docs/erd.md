# مخطط علاقات قاعدة البيانات (ERD) — نواة نظام الصيدليات

المخطط يعكس الجداول السبعة المنفذة فعلاً في النواة (ديسمبر 2026)،
وتفاصيل كل جدول في DB-DESIGN.md. صورة جاهزة للإدراج: `erd.png` بجانب هذا الملف.

```mermaid
erDiagram
    medicines ||--o{ stock : "له تشغيلات"
    medicines ||--o{ sale_items : "يُباع في"
    sales ||--|{ sale_items : "تحتوي أصنافاً"
    users ||--o{ sales : "باع"

    medicines {
        text id PK "UUID محلي"
        text name_ar "الاسم التجاري بالعربية"
        text name_en "الاسم بالإنجليزية"
        text generic_name "الاسم العلمي"
        text form "الشكل: أقراص، شراب..."
        text strength "التركيز"
        text barcode "اختياري"
        int strips_per_box "أشرطة العلبة"
        real box_price "سعر العلبة جنيه"
        real strip_price "سعر الشريط اختياري"
        int publish "يظهر للمواطن؟"
        text created_at
        text updated_at
    }
    stock {
        text id PK
        text medicine_id FK
        int quantity_strips "الكمية بالشرائط دائماً"
        text expiry_date "اختياري"
        text batch_no "رقم التشغيلة اختياري"
        text received_at "وقت الدخول"
    }
    sales {
        text id PK
        real total "المجموع جنيه"
        text payment_method "كاش / تحويل"
        text sold_at
        text sold_by FK "من باع"
    }
    sale_items {
        text id PK
        text sale_id FK
        text medicine_id FK
        text unit "علبة / شريط"
        int quantity
        real list_price "السعر الأصلي وقت البيع"
        real unit_price "سعر البيع الفعلي"
        real discount_percent "نسبة الخصم"
        real discount_amount "قيمة الخصم جنيه"
        int strips_deducted "شرائط خُصمت فعلياً"
    }
    users {
        text id PK
        text name "فريد"
        text role "مالك / صيدلي / كاشير"
        text pin_hash "PBKDF2 بملح"
        int failed_attempts "محاولات خاطئة"
        text locked_until "قفل مؤقت"
    }
    settings {
        text key PK "اسم الإعداد"
        text value "قيمته نصاً"
    }
    outbox {
        text id PK
        text entity "نوع السجل"
        text entity_id
        text operation "إنشاء / تعديل / حذف"
        text payload "نسخة البيانات"
        text created_at
        text synced_at "فارغ حتى المزامنة"
    }
```

## شرح العلاقات

- **medicines ← stock (واحد إلى كثير):** الدواء الواحد له تشغيلات كثيرة،
  وكل صف في stock تشغيلة واحدة دخلت الصيدلية بتاريخ انتهاء ورقم تشغيلة
  اختياريين. المخزون يُحسب دائماً بالشريط، والخصم عند البيع من التشغيلة
  الأقرب انتهاءً أولاً (FEFO).
- **sales ← sale_items (واحد إلى كثير):** الفاتورة الواحدة تحتوي أصنافاً
  كثيرة، وكل صنف يحفظ سعره الأصلي وسعر بيعه الفعلي وخصمه وقت البيع،
  فلا يتأثر تاريخ المبيعات بتغيّر أسعار الأدوية لاحقاً.
- **medicines ← sale_items (واحد إلى كثير):** الدواء الواحد يظهر في فواتير كثيرة.
- **users ← sales (واحد إلى كثير):** كل فاتورة مسجلة باسم من باعها،
  لأغراض المتابعة والتدقيق.
- **settings:** جدول مفتاح/قيمة لإعدادات الصيدلية (مدة تنبيه الانتهاء،
  جلسة الدخول الحالية)، بلا علاقات.
- **outbox:** صندوق مزامنة مجهز فارغاً في النواة؛ عند تفعيل المزامنة
  سيحمل نسخ السجلات المتغيرة لإرسالها إلى الخادم، لذلك علاقته بالجداول
  منطقية (entity + entity_id) لا مفتاح خارجي صارم.

## أفكار محورية يقوم عليها التصميم

1. المخزون بالشريط دائماً: دقة حساب مهما اختلط البيع بالعلبة والشريط.
2. سعر الفاتورة يثبت وقت البيع: التاريخ المالي لا يتغير بتغير الأسعار.
3. الانتهاء والتشغيلة يخصان التشغيلة لا الدواء، وهما اختياريان بقرار عمار.
4. UUID يولد محلياً: العمل الكامل دون إنترنت، والمزامنة لاحقاً دون تعارض معرفات.
