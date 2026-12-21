"""ERP modullari xaritasi: Namuna AI va dasturchilar uchun qo'lda TEKSHIRILGAN bilimlar.

Har bir fakt koddan tasdiqlangan; `source` maydonida qaysi fayldan olingani yozilgan.
API yo'llari, jadvallar va rollar bu yerda emas: ular `builder.py` orqali koddan avtomatik
olinadi (eskirib qolmasligi uchun). Modul qo'shilsa yoki o'zgarsa, shu ro'yxatni yangilang va
`python scripts/build_ai_knowledge.py` ni ishga tushiring.
"""

# menu_key: ilova menyusidagi ruxsat kaliti (app/lib/data/role_permissions_store.dart)
# routers: server routerlari (backend/app/routers/*.py)
# tables: asosiy jadvallar (backend/app/models.py)
MODULES: list[dict] = [
    {
        "key": "dashboard",
        "title": "Asosiy oyna (Dashboard)",
        "words": ["asosiy oyna", "dashboard", "bosh sahifa"],
        "purpose": "Davr (bugun/hafta/oy/yil/barchasi) bo'yicha savdo, kassaga tushgan pul, nasiya va "
                   "sof foyda kartalari; savdo grafigi; ombor holati; so'nggi buyurtmalar; ishlab chiqarish navbati.",
        "menu_key": "dashboard",
        "screens": ["app/lib/ui/dashboard_screen.dart"],
        "routers": ["finance", "sales", "products", "production"],
        "tables": ["sales", "payments", "expenses", "products", "production_tasks"],
        "links": ["finance", "sales", "debts", "stock", "production"],
        "notes": [
            "«Barchasi» davrida raqamlar /finance/summary dan olinadi; boshqa davrlarda ilova cheklar "
            "ro'yxatidan o'zi hisoblaydi (to'langan qism = kassaga, qolgani = nasiya).",
            "Davr kartasidagi «Sof foyda» xarajatlarni ayirmaydi; tannarxi yo'q tovarda tannarx narxning "
            "65% i deb olinadi. Moliya va Namuna AI esa haqiqiy tannarx va xarajatlar bilan hisoblaydi.",
        ],
        "source": "app/lib/ui/dashboard_screen.dart (_getPeriodFinanceStats)",
    },
    {
        "key": "pos",
        "title": "Savdo (POS / kassa)",
        "words": ["savdo pos", "pos", "kassa oynasi", "sotish oynasi"],
        "purpose": "Chek yaratish: mahsulot tanlash yoki QR skanerlash, miqdor (m2/dona/pachka), sort, "
                   "narxni qalam bilan o'zgartirish, xizmatlar (kesish, faska, silliqlash), to'lov "
                   "(naqd/karta, so'm/dollar), nasiya yoki buyurtma.",
        "menu_key": "pos",
        "screens": ["app/lib/ui/pos_screen.dart", "app/lib/ui/stone_services_dialog.dart",
                    "app/lib/ui/receipt_dialog.dart", "app/lib/ui/qr_scanner_screen.dart"],
        "routers": ["sales", "products", "customers", "settings"],
        "tables": ["sales", "sale_items", "payments", "stock_movements", "customers", "notifications",
                   "sale_sync_keys"],
        "links": ["stock", "customers", "debts", "orders", "finance"],
        "notes": [
            "Nasiya yoki buyurtma uchun mijoz majburiy (server 400 qaytaradi).",
            "Narx tannarxdan past bo'lsa sotuv bloklanadi; narx oshirilsa rahbariyatga xabar ketadi.",
            "Internet yo'q bo'lsa savdo ilova navbatiga yoziladi va keyin offline_id bilan bir marta yuboriladi.",
            "Omborda yetarli bo'lmasa sotib bo'lmaydi; xizmat mahsulotlari omborga ta'sir qilmaydi.",
        ],
        "source": "backend/app/services/sales.py (create_sale), app/lib/data/api_repositories.dart (createSale)",
    },
    {
        "key": "orders",
        "title": "Buyurtmalar",
        "words": ["buyurtma", "zakaz"],
        "purpose": "status='order' bo'lgan cheklar: avans olinadi, tovar keyin topshiriladi (fulfill).",
        "menu_key": "orders",
        "screens": ["app/lib/ui/orders_screen.dart"],
        "routers": ["sales"],
        "tables": ["sales", "sale_items", "payments", "stock_movements"],
        "links": ["pos", "deliveries", "production"],
        "notes": ["Topshirilganda (/sales/{id}/fulfill) tovar ombordan chiqadi va qabul qiluvchi yoziladi."],
        "source": "backend/app/services/sales.py (fulfill_order)",
    },
    {
        "key": "deliveries",
        "title": "Yetkazib berish",
        "words": ["yetkaz", "dostavka", "haydovchi"],
        "purpose": "Haydovchi, mashina, manzil va yuk ro'yxati bilan yetkazish; holatlar: yuklanmoqda, "
                   "yo'lda, yetkazildi, bekor qilindi.",
        "menu_key": "deliveries",
        "screens": ["app/lib/ui/deliveries_screen.dart"],
        "routers": ["deliveries"],
        "tables": ["deliveries", "delivery_items", "sales"],
        "links": ["orders", "sales"],
        "notes": ["Yetkazishni o'chirish faqat admin; qolgan amallar har qanday kirgan xodimga ochiq."],
        "source": "backend/app/routers/deliveries.py",
    },
    {
        "key": "sales",
        "title": "Savdolar (cheklar tarixi)",
        "words": ["savdolar", "cheklar", "chek tarixi"],
        "purpose": "Barcha cheklar: qidirish, chekni qayta chop etish, bekor qilish (sabab bilan), qaytarish "
                   "(vozvrat), tiklash.",
        "menu_key": "sales",
        "screens": ["app/lib/ui/sales_history_screen.dart", "app/lib/ui/return_product_dialog.dart",
                    "app/lib/ui/cancel_reason_dialog.dart"],
        "routers": ["sales"],
        "tables": ["sales", "sale_items", "payments", "expenses", "stock_movements"],
        "links": ["finance", "stock", "debts"],
        "notes": [
            "Bekor qilish: tovar omborga qaytadi, to'langan pul «refund» chiqimi bo'lib yoziladi.",
            "Qaytarish muddati chek izohidagi «[Qaytarish: N kun]» dan olinadi (bo'lmasa 14 kun).",
            "Bekor qilingan chekni tiklash faqat admin.",
            "Kassir ham hamma xodimlarning cheklarini ko'radi (sotuvchi nomi bilan).",
        ],
        "source": "backend/app/services/sales.py (cancel_order, process_return, restore_cancelled), "
                  "backend/app/routers/sales.py (list_sales)",
    },
    {
        "key": "customers",
        "title": "Mijozlar",
        "words": ["mijozlar", "klient", "xaridor"],
        "purpose": "Mijoz kartasi: ism, telefon, pasport, rasm; xaridlar tarixi va qarzi.",
        "menu_key": "customers",
        "screens": ["app/lib/ui/customers_screen.dart"],
        "routers": ["customers"],
        "tables": ["customers", "sales"],
        "links": ["sales", "debts", "studio"],
        "notes": ["Mijozni o'chirish faqat admin."],
        "source": "backend/app/routers/customers.py",
    },
    {
        "key": "debts",
        "title": "Nasiyalar (mijozlar qarzi)",
        "words": ["nasiya", "qarz undirish", "qarzdorlar"],
        "purpose": "To'lanmagan cheklar: qarz undirish (qisman ham), SMS eslatma yuborish.",
        "menu_key": "debts",
        "screens": ["app/lib/ui/debts_screen.dart", "app/lib/core/sms.dart"],
        "routers": ["sales"],
        "tables": ["sales", "payments", "customers", "notifications"],
        "links": ["sales", "customers", "finance"],
        "notes": ["Qarz = chek summasi − to'langan; bekor qilingan cheklar hisobga olinmaydi."],
        "source": "backend/app/routers/sales.py (/sales/debts), backend/app/services/sales.py (add_payment)",
    },
    {
        "key": "purchases",
        "title": "Xaridlar (ta'minotchidan kirim)",
        "words": ["xarid", "kirim", "taminotchi", "postavshik"],
        "purpose": "Ta'minotchidan tovar kirimi: miqdor, tannarx, to'lov turi, ta'minotchiga qarz va uni to'lash.",
        "menu_key": "purchases",
        "screens": ["app/lib/ui/purchases_screen.dart"],
        "routers": ["stock"],
        "tables": ["stock_movements", "purchase_payments", "products", "product_price_logs"],
        "links": ["stock", "products", "finance"],
        "notes": [
            "Tannarx o'rtacha tortilgan usulda yangilanadi; narx o'zgarishlari tarixga yoziladi.",
            "«Barcha xaridlarni o'chirish» (/stock/clean-purchases) qoldiqni ham kamaytiradi: xavfli amal.",
        ],
        "source": "backend/app/routers/stock.py (purchase, pay_purchase_debt, clean_all_purchases)",
    },
    {
        "key": "finance",
        "title": "Moliya",
        "words": ["moliya", "xarajat", "chiqim", "foyda"],
        "purpose": "Davr bo'yicha savdo, kassaga tushgan pul, tannarx, xarajatlar, sof foyda; kirim-chiqim "
                   "jurnali; davrlarni solishtirish; nimadan ko'p pul tushgani; CSV eksport; dollar kursi.",
        "menu_key": "finance",
        "screens": ["app/lib/ui/finance_screen.dart"],
        "routers": ["finance"],
        "tables": ["sales", "payments", "expenses"],
        "links": ["dashboard", "sales", "users", "purchases"],
        "notes": [
            "Kassaga tushgan = to'lovlar − mijozlarga qaytarilgan (refund); sof foyda = savdo − tannarx − xarajat.",
            "Qarzdorlik (receivables) davrga bog'liq emas: hozirgi umumiy qarz.",
            "Dollar kursi Markaziy bankdan (cbu.uz) 10 daqiqa keshlab olinadi.",
        ],
        "source": "backend/app/routers/finance.py (summary)",
    },
    {
        "key": "analytics",
        "title": "Analitika",
        "words": ["analitika", "statistika", "tahlil"],
        "purpose": "Alohida analitika bo'limi YO'Q. Tahliliy ma'lumotlar: Asosiy oyna (kartalar, grafik), "
                   "Moliya (/finance/monthly-comparison, /finance/revenue-breakdown) va Namuna AI.",
        "menu_key": None,
        "screens": [],
        "routers": ["finance", "ai"],
        "tables": [],
        "links": ["dashboard", "finance", "ai"],
        "notes": [],
        "source": "app/lib/ui/home_shell.dart (_destinationsFor)",
    },
    {
        "key": "products",
        "title": "Mahsulotlar",
        "words": ["mahsulotlar", "tovarlar", "katalog"],
        "purpose": "Mahsulot kartasi: nom, tur, kod/QR, birlik, o'lchamlar (bo'yi, eni, qalinlik, pachka), "
                   "narx, sort narxlari, tannarx, rasm; o'chirish (savatga), tiklash, narx tarixi.",
        "menu_key": "products",
        "screens": ["app/lib/ui/products_screen.dart", "app/lib/ui/deleted_products_screen.dart",
                    "app/lib/ui/price_history_dialog.dart"],
        "routers": ["products"],
        "tables": ["products", "product_price_logs", "stock_movements"],
        "links": ["stock", "pos", "purchases", "studio"],
        "notes": ["Mahsulot qo'shish/tahrirlash/o'chirish faqat admin (server)."],
        "source": "backend/app/routers/products.py",
    },
    {
        "key": "stock",
        "title": "Ombor",
        "words": ["ombor", "sklad", "qoldiq", "inventarizatsiya"],
        "purpose": "Qoldiqlar, kam qolgan/tugaganlar, ombor harakatlari tarixi, inventarizatsiya (tuzatish).",
        "menu_key": "stock",
        "screens": ["app/lib/ui/stock_screen.dart"],
        "routers": ["stock"],
        "tables": ["products", "stock_movements"],
        "links": ["products", "purchases", "pos", "production"],
        "notes": [
            "Qoldiq products.stock ustunida saqlanadi; har o'zgarish stock_movements ga yoziladi "
            "(opening, purchase, sale, production, raw_consumption, return, adjustment).",
            "Tuzatish va xarid faqat admin yoki ish boshqaruvchi.",
        ],
        "source": "backend/app/models.py (MV_*), backend/app/services/stock.py, backend/app/routers/stock.py",
    },
    {
        "key": "production",
        "title": "Ishlab chiqarish (sex)",
        "words": ["ishlab chiqarish", "sex", "topshiriq", "otk"],
        "purpose": "Ishchiga topshiriq (kesish o'lchami, reja), ishchi hisobot beradi, ish boshqaruvchi/admin "
                   "sifat nazoratidan (OTK) o'tkazib tasdiqlaydi yoki qaytaradi.",
        "menu_key": "production",
        "screens": ["app/lib/ui/production_screen.dart"],
        "routers": ["production"],
        "tables": ["production_tasks", "stock_movements", "products", "notifications"],
        "links": ["stock", "orders", "users"],
        "notes": ["Tasdiqlanganda tayyor mahsulot omborga kiradi (production); mahsulotga xomashyo "
                  "(raw_material_id) biriktirilgan bo'lsa, xomashyo sarfi ham yoziladi (raw_consumption)."],
        "source": "backend/app/routers/production.py (approve, _apply_production_and_bom)",
    },
    {
        "key": "users",
        "title": "Xodimlar, davomat va maosh",
        "words": ["xodim", "ishchi", "davomat", "maosh", "oylik"],
        "purpose": "Xodim qo'shish/tahrirlash/arxivlash, login va parol, smena; davomat (kelish/ketish), "
                   "bonus, maosh to'lash va maosh hisoboti.",
        "menu_key": "users",
        "screens": ["app/lib/ui/users_screen.dart", "app/lib/ui/archived_users_screen.dart"],
        "routers": ["users", "attendance"],
        "tables": ["users", "attendance", "expenses"],
        "links": ["finance", "production"],
        "notes": [
            "Maosh to'langanda «Ish haqi / Avans» chiqimi yoziladi.",
            "Xodim ro'yxatini faqat master, admin, boshliq va ish boshqaruvchi to'liq ko'radi.",
        ],
        "source": "backend/app/routers/users.py, backend/app/routers/attendance.py (pay_salary)",
    },
    {
        "key": "studio",
        "title": "AI Reklama Studio",
        "words": ["studio", "reklama studio", "interyer", "poster"],
        "purpose": "Mahsulot katalogi (old/orqa/yon rasmlar), tayyor mahsulotlar, AI interyer dizayn, "
                   "galereya, mijoz dizaynlari va reklama posterlari. Alohida «--studio» rejimida ham ochiladi.",
        "menu_key": "studio",
        "screens": ["app/lib/ui/studio/"],
        "routers": ["studio"],
        "tables": ["studio_product_meta", "studio_finished_products", "studio_designs"],
        "links": ["products", "customers", "pos"],
        "notes": ["AI kalit (GEMINI_API_KEY) serverda bo'lmasa demo rejimda ishlaydi."],
        "source": "backend/app/routers/studio.py, backend/app/services/ai_studio.py",
    },
    {
        "key": "settings",
        "title": "Sozlamalar",
        "words": ["sozlama", "rekvizit", "printer", "pin", "ruxsatlar matritsasi"],
        "purpose": "Kunduzgi/tungi rejim, PIN qulf, chek printeri, korxona rekvizitlari, xizmat narxlari, "
                   "rollar ruxsatlari (master), zaxira nusxa, dastur versiyasi va yangilanish.",
        "menu_key": None,
        "screens": ["app/lib/ui/home_shell.dart (sozlamalar oynasi)", "app/lib/ui/master_permissions_screen.dart",
                    "app/lib/ui/backup_restore_dialog.dart"],
        "routers": ["settings", "backup"],
        "tables": ["app_settings"],
        "links": ["users"],
        "notes": [
            "Zaxira (SQL/Excel) va tiklash faqat admin/master.",
            "Ilova menyusi app_settings dagi role_permissions jadvaliga qarab ko'rsatiladi; server esa "
            "har bir API'da rolni alohida tekshiradi.",
        ],
        "source": "backend/app/routers/settings.py, backend/app/routers/backup.py",
    },
    {
        "key": "ai",
        "title": "Namuna AI",
        "words": ["namuna ai", "sun'iy intellekt", "yordamchi"],
        "purpose": "Admin savollariga dastur ma'lumotlaridan javob beradi (bazani faqat o'qiydi) va oynalarni "
                   "ochadi; savollar tarixi va «javob noto'g'ri» belgilari saqlanadi.",
        "menu_key": None,
        "screens": ["app/lib/ui/namuna_ai_screen.dart", "app/lib/ui/namuna_ai_history.dart",
                    "app/lib/ui/namuna_ai_panel.dart"],
        "routers": ["ai"],
        "tables": ["ai_question_logs", "ai_actions", "ai_contexts", "ai_user_prefs", "ai_learned_phrases",
                   "notifications", "app_settings"],
        "links": ["dashboard", "finance", "sales", "stock"],
        "notes": [
            "Faqat admin rolida ishlaydi (master ham kira olmaydi).",
            "Vositalar ro'yxati: backend/app/services/ai_tools.py (TOOLS). O'qish, hisobot va oyna ochish bevosita; "
            "savdo yaratish, to'lov kiritish, mijozni tahrirlash va chekni bekor qilish faqat reja bo'lib "
            "ai_actions ga yoziladi va foydalanuvchi tasdiqlagandan keyin oddiy server funksiyalari bilan bajariladi.",
            "Har bir vosita tegishli API yo'lining ruxsatiga bog'langan; o'chirish AI orqali qilinmaydi.",
            "Biznes tahlili (backend/app/services/ai_insights.py): ombor (tugagan, kam qolgan, necha kunga "
            "yetishi — taxminiy), muddati o'tgan va muddatsiz eski nasiyalar, hisob-kitob xatolari, takroriy "
            "cheklar/to'lovlar/xaridlar/mijozlar, qoldiq va harakatlar farqi, savdo pasayishi, xarajat keskin "
            "oshishi, ishlab chiqarish. Har muammoga daraja (jiddiy/ogohlantirish/ma'lumot), dalil va tavsiya. "
            "GET /ai/insights, GET /ai/daily-report.",
            "Ogohlantirishlar (backend/app/services/ai_events.py): savdoda yangi nasiya va qoldiq eng kam "
            "miqdordan pastga tushishi yoki tugashi; kuniga bir marta jiddiy muammolar. Faqat bildirishnoma "
            "(kind = ai_alert), faqat master/admin/boshliq ko'radi. AI hech qanday qarorni o'zi bajarmaydi.",
            "Suhbat konteksti (ai_contexts, 30 daqiqa): «endi faqat 1-sortlarini ko'rsat» oldingi so'rovni filtrlaydi; "
            "bir nechta topshiriqli so'rov («savdoni ko'rsatib, qarzdorlarni ham chiqar») qismlarga bo'linadi; "
            "qisqartma va imlo xatolari tushuniladi.",
            "Doimiy xotira (ai_user_prefs): javob shakli (qisqa/oddiy/batafsil), ogohlantirishlar. Boshqaruv paneli: "
            "GET /ai/panel (faoliyat, vositalar, amallar, xatolar, tezlik, baholar, bilimlar holati, token sarfi = 0).",
            "Nazorat ostida o'rganish (ai_learned_phrases): fikr-mulohazadan faqat taklif; admin tasdiqlamaguncha "
            "ishlatilmaydi; faqat o'qish/hisobot/oyna ochishga bog'lanadi. Kod va baza tuzilmasi o'zgarmaydi.",
            "Xotira 5 turda (services/ai_memory.py, GET /ai/memory): qisqa (suhbat konteksti), uzoq (eslatma, "
            "afzallik, oxirgi va tez-tez savollar), biznes bilimlari, foydalanuvchi konteksti, amallar tarixi. "
            "Har foydalanuvchiniki alohida; parol, karta, pasport, token yozilmaydi.",
            "Ma'no bo'yicha qidiruv (services/ai_semantic.py): «Omborda nima kam?», «Qaysi mahsulot tugayapti?», "
            "«Qayta olib kelish kerak bo'lgan mahsulotlar» — bitta niyat. Tashqi xizmatsiz.",
            "Bilimlar holati (GET /ai/knowledge/status): kod yoki baza o'zgarsa bilim «eskirgan» bo'ladi va "
            "AI javobida ogohlantiradi; tavsifsiz yangi modul haqida taxmin qilmaydi.",
        ],
        "source": "backend/app/routers/ai.py, backend/app/services/namuna_ai.py",
    },
]

# Kod tahlilida topilgan, hali tuzatilmagan xavf va kamchiliklar (2026-12-21)
KNOWN_ISSUES: list[dict] = [
    {"title": "Pachka o'lchami yo'q mahsulot pachkada sotilsa 1.44 deb olinadi",
     "detail": "to_base_qty: box_m2 ham, pachkadagi dona va o'lcham ham bo'lmasa 1 pachka = 1.44 deb hisoblanadi — "
               "dona yoki kg mahsulotda ham. Ilova odatda pachkani faqat m2 mahsulotga taklif qiladi, lekin server "
               "buni tekshirmaydi. Namuna AI bu holatda taxmin qilmaydi, m2 da so'raydi.",
     "source": "backend/app/services/sales.py (to_base_qty)"},
    {"title": "products.sort maydonida sortdan boshqa qiymatlar bor",
     "detail": "Bazadagi nusxada (2026-11-21, 191 mahsulot) sort maydonida «1», «2», «sort 1» bilan birga «125», "
               "«#500», «qora», «boz» kabi kod va ranglar ham bor. Namuna AI faqat 1, 1.5, 2, 3, oliy ni sort deb oladi.",
     "source": "remote_products.json (serverdan olingan nusxa), backend/app/services/namuna_ai.py (sort_key)"},
    {"title": "Ba'zi API'lar rolni funksiya ichida tekshiradi",
     "detail": "Masalan GET /users: rahbar bo'lmaganlarga faqat ishchilar ro'yxati beriladi, lekin bu tekshiruv "
               "dekoratorda emas, funksiya ichida. Bilimlar bazasi uni «kirgan har kim» deb ko'rsatadi. Namuna AI "
               "xodim, maosh va davomat vositalarida aniq rollarni (master, admin, boshliq, ish_boshqaruvchi) ishlatadi.",
     "source": "backend/app/routers/users.py (list_users), backend/app/services/ai_tools.py (Tool.roles)"},
    {"title": "Rollar ruxsatini har qanday xodim o'zgartira oladi",
     "detail": "POST /settings/permissions izohida «faqat Master va Admin» deyilgan, lekin kodda rol "
               "tekshiruvi yo'q. Ilova menyusiga ta'sir qiladi; server API'lari rolni alohida tekshiradi.",
     "source": "backend/app/routers/settings.py (update_role_permissions)"},
    {"title": "Master parolini almashtirish ishlamaydi",
     "detail": "Ilova PATCH /users/change-password-master ni chaqiradi, serverda bunday yo'l yo'q.",
     "source": "app/lib/ui/master_permissions_screen.dart:133"},
    {"title": "Ruxsat kaliti yo'q bo'lsa «ruxsat bor» deb olinadi",
     "detail": "RolePermissionsStore.can kalit topilmasa true qaytaradi: kassir va ish boshqaruvchida "
               "'studio' kaliti yo'q, shuning uchun AI REKLAMA STUDIO menyusi ularga ko'rinadi.",
     "source": "app/lib/data/role_permissions_store.dart (can, _defaultPermissions)"},
    {"title": "/setup-db ochiq",
     "detail": "Baza bo'sh bo'lsagina ishlaydi va javobda boshlang'ich parollarni qaytaradi; ma'lumot "
               "bor bazada hech narsa qilmaydi.",
     "source": "backend/app/main.py (setup_db)"},
]
