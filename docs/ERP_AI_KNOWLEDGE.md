# ERP_AI_KNOWLEDGE — Namuna Tosh Jilo (StoneX ERP) bilimlar bazasi

Bu hujjat Namuna AI yordamchisi va dasturchilar uchun. Undagi har bir fakt **koddan tasdiqlangan**:
qo'lda yozilgan qismlarda manba fayl ko'rsatilgan, pastdagi «Avtomatik qism» esa ishlab turgan
koddan skript bilan olinadi. Tasdiqlab bo'lmagan narsalar «Aniqlanmagan» bo'limida alohida yozilgan.

- **Mashina o'qiydigan nusxa:** `backend/app/ai_knowledge/erp_knowledge.json` — Namuna AI server
  ishga tushganda shu tayyor faylni o'qiydi, tizimni har safar boshidan o'rganmaydi.
- **Yangilash:** `backend` papkasida `python scripts/build_ai_knowledge.py` (JSON va pastdagi
  avtomatik qism yangilanadi) yoki admin uchun `POST /ai/knowledge/refresh`.
- **Modullar tavsifini o'zgartirish:** `backend/app/ai_knowledge/modules.py` (qo'lda tekshiriladi).

## 1. Umumiy arxitektura

| Qism | Texnologiya | Manba |
|---|---|---|
| Ilova (kompyuter, telefon, sayt) | Flutter/Dart; Windows EXE, Android APK, veb | `app/lib/main.dart`, `app/pubspec.yaml` |
| Holat boshqaruvi | `provider` + ChangeNotifier: Auth, AppLock (PIN), Cart, Currency, Theme | `app/lib/main.dart` |
| Ma'lumot qatlami | Repository naqshi: `Api*Repository` (server), `Mock*Repository` (testlar) | `app/lib/data/repositories.dart`, `api_repositories.dart` |
| Oflayn ish | Savdolar navbatga yoziladi va `offline_id` bilan bir marta yuboriladi; mahsulot va mijozlar keshlanadi | `app/lib/data/offline_sync_engine.dart`, `offline_cache_store.dart` |
| Server | FastAPI + SQLAlchemy 2.0, Pydantic | `backend/app/main.py`, `backend/requirements.txt` |
| Ma'lumotlar bazasi | `DATABASE_URL` orqali (testlarda SQLite) | `backend/app/config.py`, `backend/app/database.py` |
| Vaqt | Server vaqti Toshkent (UTC+5), bazada vaqt mintaqasiz saqlanadi | `backend/app/models.py` (`get_server_now`) |
| Joylashtirish | GitHub `main` → Render (server, `render.yaml`) va Vercel (sayt, `public/`) | `render.yaml`, `vercel.json` |
| Ilova yangilanishi | GitHub Releases'dagi `version.json`; Windows o'zini almashtiradi, Android o'rnatish oynasini ochadi | `app/lib/data/app_updater.dart`, `app/lib/core/app_version.dart` |

Server bazani ishga tushishda o'zi yaratadi va yetishmayotgan ustunlarni qo'shadi
(`Base.metadata.create_all` + `ensure_migrations`, `backend/app/database.py`).

## 2. Kirish (authentication) va ruxsatlar (authorization)

- **Kirish:** `POST /auth/login` → 12 soatlik access token (`TOKEN_MINUTES`, standart 720) va 30 kunlik
  refresh token (`REFRESH_MINUTES`, standart 43200). Ilova eskirgan access tokenni `POST /auth/refresh`
  bilan login so'ramasdan yangilaydi. Parol o'zgarsa yoki xodim bloklansa/arxivlansa, refresh ishlamaydi
  (`backend/app/routers/auth.py`, `backend/app/security.py`).
- **Himoya:** 10 daqiqada 8 marta xato paroldan keyin 5 daqiqa blok; eski/soxta parollar bilan urinishda
  adminga «Shubhali kirish urinishi» xabari (`backend/app/routers/auth.py`).
- **Parollar** PBKDF2 xesh bilan saqlanadi; admin va master xeshlari muhit o'zgaruvchilaridan bir marta
  qo'yiladi (`backend/app/security.py`, `backend/app/account_secrets.py`).
- **PIN qulf** faqat ilovada (qurilmada) ishlaydi, serverga bog'liq emas (`app/lib/ui/pin_lock_screen.dart`).
- **Ruxsat ikki qavatli:**
  1. **Server** — har bir API'da rol tekshiriladi (`require_roles`, `backend/app/deps.py`); `master` roli
     har doim o'tadi. Namuna AI faqat `admin` (master ham emas).
  2. **Ilova menyusi** — `role_permissions` jadvali (`app_settings`), master «Ruxsatlar matritsasi»da
     sozlaydi; kalit topilmasa «ruxsat bor» deb olinadi (`app/lib/data/role_permissions_store.dart`).
  Menyudan yashirilgan bo'lim server tomonida ham yopiq bo'lishi shart emas — haqiqiy chegara serverda.

## 3. Asosiy biznes jarayonlari (koddan)

1. **Savdo** (`backend/app/services/sales.py` → `create_sale`): mahsulotlar qulflanadi; miqdor bazaviy
   birlikka o'tkaziladi (m2/dona/pachka); narx tannarxdan past bo'lsa — rad; narx oshirilsa — rahbariyatga
   xabar; nasiya yoki buyurtma bo'lsa mijoz majburiy; omborda yetarli bo'lishi shart (xizmatlardan
   tashqari); `sales`, `sale_items`, `stock_movements` (sale), `payments` yoziladi. Dastlabki to'lov chek
   sanasi bilan yoziladi.
2. **Nasiya va qarz to'lovi** (`add_payment`): qarz = `total − paid`; to'lov `payments` ga yoziladi va
   `sales.paid` oshadi.
3. **Buyurtma** (`status='order'`, `fulfill_order`): tovar topshirilganda ombordan chiqadi.
4. **Bekor qilish** (`cancel_order`): tovar omborga qaytadi (`return`), to'langan pul `expenses`ga
   `type='refund'` bo'lib yoziladi; faqat admin tiklay oladi (`restore_cancelled`).
5. **Qaytarish (vozvrat)** (`process_return`): muddat chek izohidagi «[Qaytarish: N kun]» dan
   (standart 14 kun); qaytgan tovar omborga, qaytarilgan pul `refund` chiqimiga.
6. **Xarid** (`backend/app/routers/stock.py` → `purchase`): qoldiq oshadi, tannarx o'rtacha tortilgan
   usulda yangilanadi, narx o'zgarishi `product_price_logs`ga; ta'minotchi qarzi `purchase_payments` bilan
   to'lanadi.
7. **Ishlab chiqarish** (`backend/app/routers/production.py`): topshiriq → ishchi hisoboti → OTK tasdig'i;
   tasdiqda tayyor mahsulot omborga kiradi, xomashyo biriktirilgan bo'lsa sarfi yoziladi.
8. **Maosh** (`backend/app/routers/attendance.py` → `pay_salary`): «Ish haqi / Avans» chiqimi yoziladi.
9. **Moliya formulalari** (`backend/app/routers/finance.py` → `summary`): savdo = bekor qilinmagan cheklar
   summasi; kassaga tushgan = to'lovlar − qaytarilgan; sof foyda = savdo − tannarx − xarajatlar;
   qarzdorlik — davrga bog'liq bo'lmagan umumiy qarz.

## 4. Namuna AI nimani tushunadi

Manba: `backend/app/services/namuna_ai.py`, `backend/app/routers/ai.py`.

- **Ma'lumot savollari** (bazani faqat o'qiydi): umumiy hisobot, savdo, foyda, kassa (to'langan, nasiya,
  eski qarzlardan undirilgan, qaytarilgan), qarzdorlar, ta'minotchi qarzi, xarajatlar, xaridlar, ombor,
  kam qolgan va sotilmagan tovarlar, eng ko'p sotilgan mahsulotlar va mijozlar, xodimlar, davomat, maosh,
  buyurtmalar, bekor qilingan cheklar, yetkazish, ishlab chiqarish, dollar kursi, oyma-oy taqqoslash;
  nom bo'yicha mijoz, mahsulot, xodim, chek raqami; davrlar (bugun, kecha, hafta, oy, yil, sana, oy nomi).
- **Biznes tahlil (2-bosqich):** o'lcham bo'yicha qoldiq va sotuv («120x60», «30×60» = «60×30»);
  m2 qoldiq pachka va donaga aylantirib ko'rsatiladi, turli birliklar qo'shilmaydi; naqd / karta / bank
  to'lovlari; qisman to'langan cheklar; muddati o'tgan nasiyalar (chek izohidagi «Nasiya muddati»);
  to'lov tarixi (umumiy va mijoz bo'yicha); mahsulot bo'yicha foyda (sotuv paytidagi tannarx); uzoq
  vaqtdan beri sotilmagan mahsulotlar; takroriy mijoz yozuvlari; «haftalik» = oxirgi 7 kun;
  «X qanday hisoblanadi?» — formulalar. Aniq raqamli testlar: `backend/tests/test_ai_business.py`.
- **Dastur haqidagi savollar** (shu bilimlar bazasidan): «Qanday bo'limlar bor?», «Ombor bo'limi nima
  qiladi?», «Kassir nimalar qila oladi?».
- **Buyruqlar:** «X oynasini och», «dasturni yangila».
- **Amallar (3-bosqich, `backend/app/services/ai_tools.py`, `ai_planner.py`):** «Aliga Krea 044 dan
  2 kv sot, to'liq naqd», «Validan 200 ming qarz to'lovi qabul qil», «Alining telefonini … ga
  o'zgartir», «#12 chekni bekor qil, sabab: …». AI faqat reja tuzadi (`ai_actions`, holati
  `pending`); amal **faqat foydalanuvchi «Tasdiqlash»ni bosgandan keyin** (`POST /ai/actions/{id}/confirm`)
  ilova ishlatadigan server funksiyalari bilan bajariladi. Reja 15 daqiqada eskiradi, ikki marta
  bajarilmaydi, xato bo'lsa «Bajarilmadi: sababi» deyiladi. O'chirish AI orqali qilinmaydi.
  Jurnal: `GET /ai/actions`. Testlar: `backend/tests/test_ai_agent.py`.
- **Avtonom biznes tahlili (4-bosqich, `backend/app/services/ai_insights.py`):** «Muammolar bormi?»,
  «Kunlik hisobot», «Nega savdo kamaydi?», «Qaysi mahsulotga ko'proq e'tibor berishimiz kerak?»,
  «Qarzdorlik bo'yicha qanday muammolar bor?», «Qaysi mahsulotlar foydaliroq?». Tekshiruvlar: tugagan va
  kam qolgan tovar (necha kunga yetishi — oxirgi 30 kunlik o'rtacha bo'yicha, *taxminiy*), muddati o'tgan
  va 60 kundan eski muddatsiz nasiyalar, hisob xatolari (chek summasi qatorlardan kam, ortiqcha to'lov,
  to'lovlar yig'indisi farqi, manfiy qoldiq, tannarxdan arzon yoki tannarxsiz sotuv), takroriy chek /
  to'lov / xarid / mijoz, `products.stock` va `stock_movements` farqi, savdo pasayishi, xarajat keskin
  oshishi, ishlab chiqarish (tasdiq kutayotgan, uzoq ochiq, chiqindi ko'p). Har biriga daraja (jiddiy /
  ogohlantirish / ma'lumot), dalil va tavsiya beriladi. Oldingi davrda ma'lumot kam bo'lsa xulosa
  chiqarilmaydi; «nega» savollarida tashqi sabablar (mavsum, raqobat) fakt sifatida aytilmaydi.
  Kunlik hisobotda Savdo, Tushum va Foyda alohida va formulasi bilan ko'rsatiladi.
  API: `GET /ai/insights`, `GET /ai/daily-report?day=YYYY-MM-DD`. Testlar: `backend/tests/test_ai_insights.py`.
- **Ogohlantirishlar (`backend/app/services/ai_events.py`):** savdo saqlanganda — yangi nasiya, qoldiq eng
  kam miqdordan pastga tushdi yoki tugadi; kuniga bir marta (rahbar bildirishnomalarni birinchi ochganda) —
  jiddiy muammolar va qisqa xulosa. Faqat bildirishnoma (`kind = ai_alert`), faqat master, admin, boshliq
  ko'radi; bir xil muammo qayta yozilmaydi. **AI hech qanday biznes qarorini o'zi bajarmaydi.**
- **Professional agent (5-bosqich):** suhbat konteksti («endi faqat 1-sortlarini ko'rsat»), bir nechta
  topshiriqli so'rovlar, qisqartma va imlo xatolari, rolga qarab ruxsat, javob shakli sozlamasi, AI
  boshqaruv paneli (`GET /ai/panel`) va nazorat ostida o'rganish (`/ai/learning`, faqat admin tasdig'i
  bilan). To'liq tavsif: `docs/NAMUNA_AI_AGENT.md`. Testlar: `backend/tests/test_ai_final.py` (119 holat).
- **Phase 1 (ilg'or bilim va xotira):** 12 bo'lim mexanizmi (`ai_knowledge/domains.py`: «Qarzdorlik qanday
  ishlaydi?»), katalog tarkibi bazadan jonli («Qanday mahsulot turlari / o'lchamlar / sortlar bor?»), birlik
  hisoblari mahsulotning o'z ma'lumoti bilan («5 pachka Krea 044 necha m2?»), 5 turdagi xotira
  (`services/ai_memory.py`), ma'no bo'yicha qidiruv (`services/ai_semantic.py`), bilimlar holati va
  tekshiruvi (`builder.status()`, `verify()`). Testlar: `backend/tests/test_ai_brain.py` (39 ta).
- **Xotira:** savollar va javoblar `ai_question_logs`ga yoziladi; admin «Javob noto'g'ri» deb belgilaydi
  va tarixni CSV qilib oladi.

## 5. Aniqlanmagan yoki AI hali tushunmaydigan narsalar

- **Ishlab turgan baza turi va ma'lumotlari** tekshirilmagan: kod `DATABASE_URL` bilan PostgreSQL ham,
  MySQL ham bo'lishi mumkinligini ko'rsatadi; jadval tuzilmasi faqat `models.py` dan olingan.
- AI **erkin matnni** to'liq tushunmaydi: kalit so'zlar va nomlar bo'yicha ishlaydi, murakkab yoki ko'p
  shartli savollarni («Valining o'tgan oydagi karta bilan to'lagan nasiyasi») ajrata olmaydi.
- AI **o'zi hech narsani o'zgartirmaydi**: savdo, to'lov, mijozni tahrirlash va chekni bekor qilish faqat
  foydalanuvchi tasdiqlagan reja sifatida bajariladi; narx o'zgartirish, xarid va o'chirish AI orqali yo'q.
- Prognozlar (qoldiq necha kunga yetadi) faqat o'tgan sotuvga asoslangan taxmin; mavsum va buyurtmalar
  rejasi hisobga olinmaydi.
- Ilova ichidagi hisob-kitoblarning bir qismi (masalan, Asosiy oynadagi davr kartalari) **ilovada**
  bajariladi va server formulalaridan farq qilishi mumkin (modullar bo'limidagi eslatmalarga qarang).
- Namuna Kafel (alohida dastur) bu hujjatga kirmaydi.

## 6. Avtomatik qism (koddan)

<!-- AVTOMATIK QISM: BOSHI -->

_Koddan avtomatik yig'ildi: 2026-12-30T07:07:32+00:00 (server versiyasi 4.0.2-audit). Qo'lda tahrirlamang — `python scripts/build_ai_knowledge.py` qayta yozadi._

### Modullar (17 ta)

#### Asosiy oyna (Dashboard)

Davr (bugun/hafta/oy/yil/barchasi) bo'yicha savdo, kassaga tushgan pul, nasiya va sof foyda kartalari; savdo grafigi; ombor holati; so'nggi buyurtmalar; ishlab chiqarish navbati.

- **Menyu ruxsat kaliti:** `dashboard`
- **Ekranlar:** `app/lib/ui/dashboard_screen.dart`
- **Server routerlari:** finance, sales, products, production (41 ta yo'l)
- **Jadvallar:** sales, payments, expenses, products, production_tasks
- **Bog'liq bo'limlar:** Moliya, Savdolar (cheklar tarixi), Nasiyalar (mijozlar qarzi), Ombor, Ishlab chiqarish (sex)
- «Barchasi» davrida raqamlar /finance/summary dan olinadi; boshqa davrlarda ilova cheklar ro'yxatidan o'zi hisoblaydi (to'langan qism = kassaga, qolgani = nasiya).
- Davr kartasidagi «Sof foyda» xarajatlarni ayirmaydi; tannarxi yo'q tovarda tannarx narxning 65% i deb olinadi. Moliya va Namuna AI esa haqiqiy tannarx va xarajatlar bilan hisoblaydi.
- _Manba: app/lib/ui/dashboard_screen.dart (_getPeriodFinanceStats)_

#### Savdo (POS / kassa)

Chek yaratish: mahsulot tanlash yoki QR skanerlash, miqdor (m2/dona/pachka), sort, narxni qalam bilan o'zgartirish, xizmatlar (kesish, faska, silliqlash), to'lov (naqd/karta, so'm/dollar), nasiya yoki buyurtma.

- **Menyu ruxsat kaliti:** `pos`
- **Ekranlar:** `app/lib/ui/pos_screen.dart`, `app/lib/ui/stone_services_dialog.dart`, `app/lib/ui/receipt_dialog.dart`, `app/lib/ui/qr_scanner_screen.dart`
- **Server routerlari:** sales, products, customers, settings (40 ta yo'l)
- **Jadvallar:** sales, sale_items, payments, stock_movements, customers, notifications, sale_sync_keys
- **Bog'liq bo'limlar:** Ombor, Mijozlar, Nasiyalar (mijozlar qarzi), Buyurtmalar, Moliya
- Nasiya yoki buyurtma uchun mijoz majburiy (server 400 qaytaradi).
- Narx tannarxdan past bo'lsa sotuv bloklanadi; narx oshirilsa rahbariyatga xabar ketadi.
- Internet yo'q bo'lsa savdo ilova navbatiga yoziladi va keyin offline_id bilan bir marta yuboriladi.
- Omborda yetarli bo'lmasa sotib bo'lmaydi; xizmat mahsulotlari omborga ta'sir qilmaydi.
- _Manba: backend/app/services/sales.py (create_sale), app/lib/data/api_repositories.dart (createSale)_

#### Buyurtmalar

status='order' bo'lgan cheklar: avans olinadi, tovar keyin topshiriladi (fulfill).

- **Menyu ruxsat kaliti:** `orders`
- **Ekranlar:** `app/lib/ui/orders_screen.dart`
- **Server routerlari:** sales (11 ta yo'l)
- **Jadvallar:** sales, sale_items, payments, stock_movements
- **Bog'liq bo'limlar:** Savdo (POS / kassa), Yetkazib berish, Ishlab chiqarish (sex)
- Topshirilganda (/sales/{id}/fulfill) tovar ombordan chiqadi va qabul qiluvchi yoziladi.
- _Manba: backend/app/services/sales.py (fulfill_order)_

#### Yetkazib berish

Haydovchi, mashina, manzil va yuk ro'yxati bilan yetkazish; holatlar: yuklanmoqda, yo'lda, yetkazildi, bekor qilindi.

- **Menyu ruxsat kaliti:** `deliveries`
- **Ekranlar:** `app/lib/ui/deliveries_screen.dart`
- **Server routerlari:** deliveries (8 ta yo'l)
- **Jadvallar:** deliveries, delivery_items, sales
- **Bog'liq bo'limlar:** Buyurtmalar, Savdolar (cheklar tarixi)
- Yetkazishni o'chirish faqat admin; qolgan amallar har qanday kirgan xodimga ochiq.
- _Manba: backend/app/routers/deliveries.py_

#### Savdolar (cheklar tarixi)

Barcha cheklar: qidirish, chekni qayta chop etish, bekor qilish (sabab bilan), qaytarish (vozvrat), tiklash.

- **Menyu ruxsat kaliti:** `sales`
- **Ekranlar:** `app/lib/ui/sales_history_screen.dart`, `app/lib/ui/return_product_dialog.dart`, `app/lib/ui/cancel_reason_dialog.dart`
- **Server routerlari:** sales (11 ta yo'l)
- **Jadvallar:** sales, sale_items, payments, expenses, stock_movements
- **Bog'liq bo'limlar:** Moliya, Ombor, Nasiyalar (mijozlar qarzi)
- Bekor qilish: tovar omborga qaytadi, to'langan pul «refund» chiqimi bo'lib yoziladi.
- Qaytarish muddati chek izohidagi «[Qaytarish: N kun]» dan olinadi (bo'lmasa 14 kun).
- Bekor qilingan chekni tiklash faqat admin.
- Kassir ham hamma xodimlarning cheklarini ko'radi (sotuvchi nomi bilan).
- _Manba: backend/app/services/sales.py (cancel_order, process_return, restore_cancelled), backend/app/routers/sales.py (list_sales)_

#### Mijozlar

Mijoz kartasi: ism, telefon, pasport, rasm; xaridlar tarixi va qarzi.

- **Menyu ruxsat kaliti:** `customers`
- **Ekranlar:** `app/lib/ui/customers_screen.dart`
- **Server routerlari:** customers (8 ta yo'l)
- **Jadvallar:** customers, sales
- **Bog'liq bo'limlar:** Savdolar (cheklar tarixi), Nasiyalar (mijozlar qarzi), AI Reklama Studio
- Mijozni o'chirish faqat admin.
- _Manba: backend/app/routers/customers.py_

#### Nasiyalar (mijozlar qarzi)

To'lanmagan cheklar: qarz undirish (qisman ham), SMS eslatma yuborish.

- **Menyu ruxsat kaliti:** `debts`
- **Ekranlar:** `app/lib/ui/debts_screen.dart`, `app/lib/core/sms.dart`
- **Server routerlari:** sales (11 ta yo'l)
- **Jadvallar:** sales, payments, customers, notifications
- **Bog'liq bo'limlar:** Savdolar (cheklar tarixi), Mijozlar, Moliya
- Qarz = chek summasi − to'langan; bekor qilingan cheklar hisobga olinmaydi.
- _Manba: backend/app/routers/sales.py (/sales/debts), backend/app/services/sales.py (add_payment)_

#### Xaridlar (ta'minotchidan kirim)

Ta'minotchidan tovar kirimi: miqdor, tannarx, to'lov turi, ta'minotchiga qarz va uni to'lash.

- **Menyu ruxsat kaliti:** `purchases`
- **Ekranlar:** `app/lib/ui/purchases_screen.dart`
- **Server routerlari:** stock (8 ta yo'l)
- **Jadvallar:** stock_movements, purchase_payments, products, product_price_logs
- **Bog'liq bo'limlar:** Ombor, Mahsulotlar, Moliya
- Tannarx o'rtacha tortilgan usulda yangilanadi; narx o'zgarishlari tarixga yoziladi.
- «Barcha xaridlarni o'chirish» (/stock/clean-purchases) qoldiqni ham kamaytiradi: xavfli amal.
- _Manba: backend/app/routers/stock.py (purchase, pay_purchase_debt, clean_all_purchases)_

#### Moliya

Davr bo'yicha savdo, kassaga tushgan pul, tannarx, xarajatlar, sof foyda; kirim-chiqim jurnali; davrlarni solishtirish; nimadan ko'p pul tushgani; CSV eksport; dollar kursi.

- **Menyu ruxsat kaliti:** `finance`
- **Ekranlar:** `app/lib/ui/finance_screen.dart`
- **Server routerlari:** finance (10 ta yo'l)
- **Jadvallar:** sales, payments, expenses
- **Bog'liq bo'limlar:** Asosiy oyna (Dashboard), Savdolar (cheklar tarixi), Xodimlar, davomat va maosh, Xaridlar (ta'minotchidan kirim)
- Kassaga tushgan = to'lovlar − mijozlarga qaytarilgan (refund); sof foyda = savdo − tannarx − xarajat.
- Qarzdorlik (receivables) davrga bog'liq emas: hozirgi umumiy qarz.
- Dollar kursi Markaziy bankdan (cbu.uz) 10 daqiqa keshlab olinadi.
- _Manba: backend/app/routers/finance.py (summary)_

#### Analitika

Alohida analitika bo'limi YO'Q. Tahliliy ma'lumotlar: Asosiy oyna (kartalar, grafik), Moliya (/finance/monthly-comparison, /finance/revenue-breakdown) va Namuna AI.

- **Menyu ruxsat kaliti:** yo‘q
- **Ekranlar:** —
- **Server routerlari:** finance, ai (56 ta yo'l)
- **Jadvallar:** —
- **Bog'liq bo'limlar:** Asosiy oyna (Dashboard), Moliya, Namuna AI
- _Manba: app/lib/ui/home_shell.dart (_destinationsFor)_

#### Mahsulotlar

Mahsulot kartasi: nom, tur, kod/QR, birlik, o'lchamlar (bo'yi, eni, qalinlik, pachka), narx, sort narxlari, tannarx, rasm; o'chirish (savatga), tiklash, narx tarixi.

- **Menyu ruxsat kaliti:** `products`
- **Ekranlar:** `app/lib/ui/products_screen.dart`, `app/lib/ui/deleted_products_screen.dart`, `app/lib/ui/price_history_dialog.dart`
- **Server routerlari:** products (15 ta yo'l)
- **Jadvallar:** products, product_price_logs, stock_movements
- **Bog'liq bo'limlar:** Ombor, Savdo (POS / kassa), Xaridlar (ta'minotchidan kirim), AI Reklama Studio
- Mahsulot qo'shish/tahrirlash/o'chirish faqat admin (server).
- _Manba: backend/app/routers/products.py_

#### Ombor

Qoldiqlar, kam qolgan/tugaganlar, ombor harakatlari tarixi, inventarizatsiya (tuzatish).

- **Menyu ruxsat kaliti:** `stock`
- **Ekranlar:** `app/lib/ui/stock_screen.dart`
- **Server routerlari:** stock (8 ta yo'l)
- **Jadvallar:** products, stock_movements
- **Bog'liq bo'limlar:** Mahsulotlar, Xaridlar (ta'minotchidan kirim), Savdo (POS / kassa), Ishlab chiqarish (sex)
- Qoldiq products.stock ustunida saqlanadi; har o'zgarish stock_movements ga yoziladi (opening, purchase, sale, production, raw_consumption, return, adjustment).
- Tuzatish va xarid faqat admin yoki ish boshqaruvchi.
- _Manba: backend/app/models.py (MV_*), backend/app/services/stock.py, backend/app/routers/stock.py_

#### Ishlab chiqarish (sex)

Ishchiga topshiriq (kesish o'lchami, reja), ishchi hisobot beradi, ish boshqaruvchi/admin sifat nazoratidan (OTK) o'tkazib tasdiqlaydi yoki qaytaradi.

- **Menyu ruxsat kaliti:** `production`
- **Ekranlar:** `app/lib/ui/production_screen.dart`
- **Server routerlari:** production (5 ta yo'l)
- **Jadvallar:** production_tasks, stock_movements, products, notifications
- **Bog'liq bo'limlar:** Ombor, Buyurtmalar, Xodimlar, davomat va maosh
- Tasdiqlanganda tayyor mahsulot omborga kiradi (production); mahsulotga xomashyo (raw_material_id) biriktirilgan bo'lsa, xomashyo sarfi ham yoziladi (raw_consumption).
- _Manba: backend/app/routers/production.py (approve, _apply_production_and_bom)_

#### Xodimlar, davomat va maosh

Xodim qo'shish/tahrirlash/arxivlash, login va parol, smena; davomat (kelish/ketish), bonus, maosh to'lash va maosh hisoboti.

- **Menyu ruxsat kaliti:** `users`
- **Ekranlar:** `app/lib/ui/users_screen.dart`, `app/lib/ui/archived_users_screen.dart`
- **Server routerlari:** users, attendance (25 ta yo'l)
- **Jadvallar:** users, attendance, expenses
- **Bog'liq bo'limlar:** Moliya, Ishlab chiqarish (sex)
- Maosh to'langanda «Ish haqi / Avans» chiqimi yoziladi.
- Xodim ro'yxatini faqat master, admin, boshliq va ish boshqaruvchi to'liq ko'radi.
- _Manba: backend/app/routers/users.py, backend/app/routers/attendance.py (pay_salary)_

#### AI Reklama Studio

Mahsulot katalogi (old/orqa/yon rasmlar), tayyor mahsulotlar, AI interyer dizayn, galereya, mijoz dizaynlari va reklama posterlari. Alohida «--studio» rejimida ham ochiladi.

- **Menyu ruxsat kaliti:** `studio`
- **Ekranlar:** `app/lib/ui/studio/`
- **Server routerlari:** studio (16 ta yo'l)
- **Jadvallar:** studio_product_meta, studio_finished_products, studio_designs
- **Bog'liq bo'limlar:** Mahsulotlar, Mijozlar, Savdo (POS / kassa)
- AI kalit (GEMINI_API_KEY) serverda bo'lmasa demo rejimda ishlaydi.
- _Manba: backend/app/routers/studio.py, backend/app/services/ai_studio.py_

#### Sozlamalar

Kunduzgi/tungi rejim, PIN qulf, chek printeri, korxona rekvizitlari, xizmat narxlari, rollar ruxsatlari (master), zaxira nusxa, dastur versiyasi va yangilanish.

- **Menyu ruxsat kaliti:** yo‘q
- **Ekranlar:** `app/lib/ui/home_shell.dart (sozlamalar oynasi)`, `app/lib/ui/master_permissions_screen.dart`, `app/lib/ui/backup_restore_dialog.dart`
- **Server routerlari:** settings, backup (11 ta yo'l)
- **Jadvallar:** app_settings
- **Bog'liq bo'limlar:** Xodimlar, davomat va maosh
- Zaxira (SQL/Excel) va tiklash faqat admin/master.
- Ilova menyusi app_settings dagi role_permissions jadvaliga qarab ko'rsatiladi; server esa har bir API'da rolni alohida tekshiradi.
- _Manba: backend/app/routers/settings.py, backend/app/routers/backup.py_

#### Namuna AI

Admin savollariga dastur ma'lumotlaridan javob beradi (bazani faqat o'qiydi) va oynalarni ochadi; savollar tarixi va «javob noto'g'ri» belgilari saqlanadi.

- **Menyu ruxsat kaliti:** yo‘q
- **Ekranlar:** `app/lib/ui/namuna_ai_screen.dart`, `app/lib/ui/namuna_ai_history.dart`, `app/lib/ui/namuna_ai_panel.dart`
- **Server routerlari:** ai (46 ta yo'l)
- **Jadvallar:** ai_question_logs, ai_actions, ai_contexts, ai_user_prefs, ai_learned_phrases, notifications, app_settings
- **Bog'liq bo'limlar:** Asosiy oyna (Dashboard), Moliya, Savdolar (cheklar tarixi), Ombor
- Faqat admin rolida ishlaydi (master ham kira olmaydi).
- Vositalar ro'yxati: backend/app/services/ai_tools.py (TOOLS). O'qish, hisobot va oyna ochish bevosita; savdo yaratish, to'lov kiritish, mijozni tahrirlash va chekni bekor qilish faqat reja bo'lib ai_actions ga yoziladi va foydalanuvchi tasdiqlagandan keyin oddiy server funksiyalari bilan bajariladi.
- Har bir vosita tegishli API yo'lining ruxsatiga bog'langan; o'chirish AI orqali qilinmaydi.
- Biznes tahlili (backend/app/services/ai_insights.py): ombor (tugagan, kam qolgan, necha kunga yetishi — taxminiy), muddati o'tgan va muddatsiz eski nasiyalar, hisob-kitob xatolari, takroriy cheklar/to'lovlar/xaridlar/mijozlar, qoldiq va harakatlar farqi, savdo pasayishi, xarajat keskin oshishi, ishlab chiqarish. Har muammoga daraja (jiddiy/ogohlantirish/ma'lumot), dalil va tavsiya. GET /ai/insights, GET /ai/daily-report.
- Ogohlantirishlar (backend/app/services/ai_events.py): savdoda yangi nasiya va qoldiq eng kam miqdordan pastga tushishi yoki tugashi; kuniga bir marta jiddiy muammolar. Faqat bildirishnoma (kind = ai_alert), faqat master/admin/boshliq ko'radi. AI hech qanday qarorni o'zi bajarmaydi.
- Suhbat konteksti (ai_contexts, 30 daqiqa): «endi faqat 1-sortlarini ko'rsat» oldingi so'rovni filtrlaydi; bir nechta topshiriqli so'rov («savdoni ko'rsatib, qarzdorlarni ham chiqar») qismlarga bo'linadi; qisqartma va imlo xatolari tushuniladi.
- Doimiy xotira (ai_user_prefs): javob shakli (qisqa/oddiy/batafsil), ogohlantirishlar. Boshqaruv paneli: GET /ai/panel (faoliyat, vositalar, amallar, xatolar, tezlik, baholar, bilimlar holati, token sarfi = 0).
- Nazorat ostida o'rganish (ai_learned_phrases): fikr-mulohazadan faqat taklif; admin tasdiqlamaguncha ishlatilmaydi; faqat o'qish/hisobot/oyna ochishga bog'lanadi. Kod va baza tuzilmasi o'zgarmaydi.
- Xotira 5 turda (services/ai_memory.py, GET /ai/memory): qisqa (suhbat konteksti), uzoq (eslatma, afzallik, oxirgi va tez-tez savollar), biznes bilimlari, foydalanuvchi konteksti, amallar tarixi. Har foydalanuvchiniki alohida; parol, karta, pasport, token yozilmaydi.
- Ma'no bo'yicha qidiruv (services/ai_semantic.py): «Omborda nima kam?», «Qaysi mahsulot tugayapti?», «Qayta olib kelish kerak bo'lgan mahsulotlar» — bitta niyat. Tashqi xizmatsiz.
- Bilimlar holati (GET /ai/knowledge/status): kod yoki baza o'zgarsa bilim «eskirgan» bo'ladi va AI javobida ogohlantiradi; tavsifsiz yangi modul haqida taxmin qilmaydi.
- _Manba: backend/app/routers/ai.py, backend/app/services/namuna_ai.py_

### Rollar

- `master` — Master (tizim muhandisi)
- `admin` — Admin (xo'jayin)
- `boshliq` — Boshliq
- `kassir` — Kassir
- `ishchi` — Ishchi
- `haydovchi` — Haydovchi
- `ish_boshqaruvchi` — Ish boshqaruvchi
- `studio` — Reklama Studio (monitor)

### Kod tahlilida topilgan kamchiliklar

- **Pachka o'lchami yo'q mahsulot pachkada sotilsa 1.44 deb olinadi.** to_base_qty: box_m2 ham, pachkadagi dona va o'lcham ham bo'lmasa 1 pachka = 1.44 deb hisoblanadi — dona yoki kg mahsulotda ham. Ilova odatda pachkani faqat m2 mahsulotga taklif qiladi, lekin server buni tekshirmaydi. Namuna AI bu holatda taxmin qilmaydi, m2 da so'raydi. _(backend/app/services/sales.py (to_base_qty))_
- **products.sort maydonida sortdan boshqa qiymatlar bor.** Bazadagi nusxada (2026-11-21, 191 mahsulot) sort maydonida «1», «2», «sort 1» bilan birga «125», «#500», «qora», «boz» kabi kod va ranglar ham bor. Namuna AI faqat 1, 1.5, 2, 3, oliy ni sort deb oladi. _(remote_products.json (serverdan olingan nusxa), backend/app/services/namuna_ai.py (sort_key))_
- **Ba'zi API'lar rolni funksiya ichida tekshiradi.** Masalan GET /users: rahbar bo'lmaganlarga faqat ishchilar ro'yxati beriladi, lekin bu tekshiruv dekoratorda emas, funksiya ichida. Bilimlar bazasi uni «kirgan har kim» deb ko'rsatadi. Namuna AI xodim, maosh va davomat vositalarida aniq rollarni (master, admin, boshliq, ish_boshqaruvchi) ishlatadi. _(backend/app/routers/users.py (list_users), backend/app/services/ai_tools.py (Tool.roles))_
- **Rollar ruxsatini har qanday xodim o'zgartira oladi.** POST /settings/permissions izohida «faqat Master va Admin» deyilgan, lekin kodda rol tekshiruvi yo'q. Ilova menyusiga ta'sir qiladi; server API'lari rolni alohida tekshiradi. _(backend/app/routers/settings.py (update_role_permissions))_
- **Master parolini almashtirish ishlamaydi.** Ilova PATCH /users/change-password-master ni chaqiradi, serverda bunday yo'l yo'q. _(app/lib/ui/master_permissions_screen.dart:133)_
- **Ruxsat kaliti yo'q bo'lsa «ruxsat bor» deb olinadi.** RolePermissionsStore.can kalit topilmasa true qaytaradi: kassir va ish boshqaruvchida 'studio' kaliti yo'q, shuning uchun AI REKLAMA STUDIO menyusi ularga ko'rinadi. _(app/lib/data/role_permissions_store.dart (can, _defaultPermissions))_

### Biznes bilimlari: tushunchalar va haqiqiy jadvallar

| Tushuncha | Bazada | Tafsilot |
|---|---|---|
| Products (mahsulotlar) | products | name, category, sku/qr_code, unit (asosiy birlik: m2, dona, kg, metr, m), tile_length × tile_width (sm), thickness, box_pieces (pachkadagi dona), box_m2 (pachka m2), dona_m2 (1 dona m2), price (asosiy birlik narxi), cost_price (o'rtacha tannarx), sort, has_sorts, price_sort1/1_5/2, stock, min_stock, is_active, deleted_at |
| Warehouse (ombor) | alohida jadval YO'Q: products.stock + stock_movements | Qoldiq products.stock da; har o'zgarish stock_movements: kind = opening, purchase, sale, production, raw_consumption, return, adjustment; qty_delta asosiy birlikda (+kirim/−chiqim) |
| Sales (savdo) | sales + sale_items | sales: total, total_cost, paid, status (completed / order / cancelled / partially_returned / returned), note, created_at, customer_id, cashier_id, currency_rate, paid_uzs, paid_usd. sale_items: product_id, product_name, quantity (asosiy birlikda), unit_price, unit_cost (sotuv paytidagi tannarx), line_total |
| Customers (mijozlar) | customers | name, phone, passport, photo_url, created_at. Ism va telefon noyob emas — takroriy yozuvlar bo'lishi mumkin |
| Payments (to'lovlar) | payments (mijozdan) + purchase_payments (ta'minotchiga) | payments: sale_id, amount, method (naqd / karta / bank; eski yozuvlarda cash/card), created_at (dastlabki to'lov chek sanasida). purchase_payments: movement_id, amount, method |
| Debts (qarzlar) | alohida jadval YO'Q: sales dan hisoblanadi | Mijoz qarzi = sales.total − sales.paid (paid < total, status ≠ cancelled). Nasiya muddati chek izohida «[Nasiya muddati: dd.mm.yyyy]». Ta'minotchiga qarz = xarid summasi − to'langani |
| Production (ishlab chiqarish) | production_tasks | product_id, assigned_to, planned_qty, produced_qty, waste_qty, status (open / pending_approval / done / rejected), cut_length/cut_width/cut_pieces, order_id |
| Expenses (xarajatlar) | expenses | type: expense (xarajat) / income (qo'shimcha kirim) / refund (mijozga qaytarilgan pul); category, amount, payment_method, created_at |
| Employees (xodimlar) | users + attendance | users: full_name, role, salary, salary_type (monthly / daily / hourly / trip), is_active, is_archived. attendance: date, check_in, check_out, worked_hours, status |
| Finance (moliya) | alohida jadval YO'Q: sales, payments, expenses dan hisoblanadi | Formulalar pastdagi «Ko'rsatkichlar» ro'yxatida |

### O'lchov birliklari qoidalari

- Har mahsulotning bitta ASOSIY birligi bor (products.unit). Narx, tannarx, qoldiq, sale_items.quantity va stock_movements.qty_delta — hammasi shu birlikda.
- Pachka faqat sotishda m2 ga aylantiriladi: m2 = pachka × box_m2 (box_m2 bo'lmasa box_pieces × bo'yi × eni; u ham bo'lmasa 1.44). Dona: m2 = dona × dona_m2 (backend/app/services/sales.py to_base_qty, units.py).
- Javobda m2 qoldiq pachka va donaga AYLANTIRIB ko'rsatiladi, lekin turli birlikdagi (m2, dona, kg) miqdorlar hech qachon bir-biriga qo'shilmaydi.
- O'lcham bo'yi × eni sm da (tile_length × tile_width); 30×60 va 60×30 bir xil o'lcham deb olinadi.
- Pul hamma joyda so'mda (sales.total); dollar to'lovlar paid_usd va currency_rate da alohida saqlanadi.

### Mahsulot qoidalari

- O'lcham bo'yi × eni sm da: 120×60, 60×60, 60×30 (30×60 va 60×30 bir xil o'lcham).
- 1 dona m2 = bo'yi × eni / 10 000 (masalan 120×60 = 0.72 m2, 60×60 = 0.36 m2).
- 1 pachka m2 = box_m2 (bo'lmasa pachkadagi dona × 1 dona m2). Masalan 2 ta 120×60 = 1.44 m2.
- Dona bilan o'lchanadigan mahsulot (kley, bordyur va h.k.) m2 yoki pachkaga aylantirilmaydi.
- Turli birlikdagi miqdorlar (m2, dona, kg) hech qachon qo'shilmaydi.
- Sort: products.sort (1, 1.5, 2 ...). Ba'zi yozuvlarda bu maydonda kod yoki rang turadi — u sort hisoblanmaydi.
- Tannarx xaridda o'rtacha usulda yangilanadi: (eski qoldiq × eski tannarx + yangi miqdor × xarid narxi) ÷ yangi qoldiq (routers/stock.py).
- Sotuv narxi asosiy birlik uchun; sotuvda narx o'zgartirilsa (oshirilsa) rahbarga xabar boradi.

### Bo'limlarning ishlash mexanizmi (12 ta)

#### Ombor

- Qoldiq products.stock ustunida, mahsulotning asosiy birligida (m2, dona, kg) saqlanadi.
- Har o'zgarish stock_movements ga yoziladi va qoldiq shu zahoti o'zgaradi (services/stock.py add_movement).
- Harakat turlari: opening (boshlang'ich), purchase (xarid +), sale (sotuv −), production (tayyor mahsulot +), raw_consumption (xomashyo sarfi −), waste (chiqindi), return (qaytarish/bekor qilish +), adjustment (inventarizatsiya tuzatishi ±).
- Buyurtma (status=order) qoldiqni kamaytirmaydi, faqat reserved_qty ni band qiladi; topshirilganda sotuv harakati yoziladi.
- Kam qolgan: stock ≤ min_stock (min_stock bo'lmasa 15).
- Xaridni o'chirish qoldiq manfiy bo'lib qoladigan bo'lsa rad etiladi (routers/stock.py).

Ma'lumot: products.stock, products.min_stock, products.reserved_qty, stock_movements. Manba: `backend/app/services/stock.py, backend/app/routers/stock.py`.

#### Mahsulotlar

- Mahsulot kartasi: nom, tur (category), birlik (unit), o'lcham bo'yi × eni sm da (tile_length × tile_width), pachkadagi dona (box_pieces), 1 pachka m2 (box_m2), 1 dona m2 (dona_m2), narx, tannarx, sort, rang.
- Narx va tannarx asosiy birlik uchun (masalan 1 m2 uchun).
- Narx yoki tannarx o'zgarsa product_price_logs ga yoziladi (narx tarixi).
- O'chirish — savatga (deleted_at), keyin tiklash mumkin.
- «Xizmat» turidagi mahsulotlar (razmer kesish, faska ...) ombor harakatisiz sotiladi.

Ma'lumot: products, product_price_logs. Manba: `backend/app/routers/products.py, backend/app/models.py (Product)`.

#### Savdo

- Kassada miqdor m2, pachka yoki donada kiritiladi va asosiy birlikka aylantiriladi (services/sales.py to_base_qty).
- Chek summasi = Σ (miqdor × narx) + xizmat haqi; tannarx = Σ (miqdor × sotuv paytidagi tannarx).
- Internet orqali sotuvda narx tannarxdan past bo'lsa rad etiladi; oflayn savdo keyin yuborilsa qabul qilinadi.
- So'mda to'lov butun so'mga yaxlitlanadi; to'lov chek summasidan oshmaydi.
- Bekor qilishda tovar omborga qaytadi, to'langan pul «qaytarilgan» (expenses.type = refund) bo'lib yoziladi, chek summasi 0 bo'ladi.
- Qisman qaytarishda (vozvrat) qator miqdori, chek summasi, tannarx va to'langan qismi kamayadi.
- Oflayn savdolar offline_id bilan ikki marta yozilmaydi (sale_sync_keys).

Ma'lumot: sales, sale_items, payments, sale_sync_keys. Manba: `backend/app/services/sales.py`.

#### Mijozlar

- Mijoz: ism, telefon, pasport, rasm. Kassada ism va telefon yozilsa mijoz yaratiladi.
- Mijozning cheklari va qarzi sales jadvalidan hisoblanadi (alohida qarz ustuni yo'q).
- Takroriy yozuvlar: telefonning oxirgi 9 raqami yoki ismi bir xil bo'lsa (Namuna AI tekshiradi).

Ma'lumot: customers, sales.customer_id. Manba: `backend/app/routers/customers.py`.

#### Qarzdorlik

- Chek qarzi = sales.total − sales.paid; bekor qilingan cheklar hisobga olinmaydi.
- To'lov muddati chek izohida «[Nasiya muddati: kk.oo.yyyy]» ko'rinishida saqlanadi; muddati o'tgani = shu sana bugundan oldin va qarz bor.
- Qarz to'lovi payments ga yoziladi va sales.paid oshadi (services/sales.py add_payment).
- Namuna AI orqali mijoz qarzi to'lansa, eng eski chekdan boshlab taqsimlanadi (faqat tasdiq bilan).
- Ta'minotchiga qarzimiz alohida: xarid summasi − purchase_payments.

Ma'lumot: sales.total, sales.paid, sales.note, payments, purchase_payments. Manba: `backend/app/services/sales.py, backend/app/routers/sales.py`.

#### To'lovlar

- To'lov usullari: naqd, karta, bank (eski yozuvlarda cash, card).
- Savdodagi birinchi to'lov chek sanasi bilan yoziladi; keyingi qarz to'lovlari o'z sanasi bilan.
- Tushum (kassaga kelgan pul) = davrdagi to'lovlar − mijozga qaytarilgan pul. Tushum foyda emas.
- Dollarda to'lov paid_usd va currency_rate da alohida saqlanadi; hisob-kitob so'mda.

Ma'lumot: payments, sales.paid_uzs, sales.paid_usd, sales.currency_rate, expenses (refund). Manba: `backend/app/services/sales.py, backend/app/routers/finance.py`.

#### Ishlab chiqarish

- Topshiriq holatlari: open (ochiq) → pending_approval (ishchi natijani kiritdi) → done (tasdiqlandi) yoki rejected (qaytarildi).
- Tasdiqlanganda tayyor mahsulot omborga kiradi (production); mahsulotga xomashyo bog'langan bo'lsa xomashyo sarfi (raw_consumption) yoziladi.
- Chiqindi waste_qty da saqlanadi; ishbay haq uchun products.cutting_rate.

Ma'lumot: production_tasks, stock_movements (production, raw_consumption). Manba: `backend/app/routers/production.py`.

#### Moliya

- Savdo = bekor qilinmagan cheklar summasi (to'langan-to'lanmaganidan qat'i nazar).
- Yalpi foyda = savdo − sotuv paytidagi tannarx; sof foyda = yalpi foyda − xarajatlar.
- Tushum = to'lovlar − qaytarilgan pul; savdo, tushum va foyda uch xil tushuncha.
- Formulalar /finance/summary va Asosiy oyna bilan bir xil.

Ma'lumot: sales, payments, expenses. Manba: `backend/app/routers/finance.py`.

#### Xarajatlar

- expenses.type: expense (xarajat), income (boshqa kirim), refund (mijozga qaytarilgan pul).
- Xarajat turi (category): salary (oylik maosh), rent (ijara), utilities (kommunal), transport, tax (soliq), other (boshqa) yoki erkin nom; to'lov usuli bilan saqlanadi.
- Sof foydaga faqat type = expense kiradi; refund tushumdan ayiriladi.

Ma'lumot: expenses. Manba: `backend/app/routers/finance.py, backend/app/services/refunds.py`.

#### Analitika

- Asosiy oyna va Moliya bo'limidagi kartalar va grafiklar.
- Namuna AI tahlili (services/ai_insights.py): tugayotgan tovar, muddati o'tgan qarz, hisob xatolari, takroriy yozuvlar, savdo pasayishi, xarajat oshishi — daraja, dalil va tavsiya bilan.
- Prognozlar (necha kunga yetadi) oxirgi 30 kunlik sotuvdan va taxminiy.

Ma'lumot: sales, sale_items, payments, expenses, products. Manba: `backend/app/services/ai_insights.py`.

#### Xodimlar

- Rollar: master, admin, boshliq, kassir, ishchi, haydovchi, ish_boshqaruvchi, studio.
- Maosh: salary va salary_type (oylik, kunlik, soatlik, reys bo'yicha).
- Davomat attendance jadvalida (kelish, ketish, ishlangan soat).
- Xodim o'chirilmaydi, arxivlanadi (is_archived).
- Xodimlar ro'yxatini faqat rahbarlar to'liq ko'radi (routers/users.py ichida tekshiriladi).

Ma'lumot: users, attendance. Manba: `backend/app/routers/users.py, backend/app/routers/attendance.py`.

#### Sozlamalar

- Umumiy sozlamalar app_settings jadvalida (kalit → qiymat).
- Rollar menyusi ruxsatlari /settings/permissions orqali (ma'lum kamchilik: serverda rol tekshiruvi yo'q).
- Zaxira nusxa (backup) alohida router orqali.
- Namuna AI sozlamalari: javob shakli va ogohlantirishlar (ai_user_prefs, app_settings.ai_alerts).

Ma'lumot: app_settings, ai_user_prefs. Manba: `backend/app/routers/settings.py, backend/app/routers/backup.py`.


### Ko'rsatkichlar formulalari

- **Savdo (daromad):** Σ sales.total, status ≠ cancelled, created_at davr ichida
- **To'langan (shu davr cheklaridan):** Σ min(sales.paid, sales.total) — Asosiy oynadagi «Kassaga tushgan pul» bilan bir xil
- **Nasiyaga qolgan:** Σ (sales.total − sales.paid), paid < total, status ≠ cancelled
- **Kassaga jami tushgan (tushum):** Σ payments.amount (davrda) − Σ expenses.amount (type = refund) — Moliya bilan bir xil
- **Sof foyda:** savdo − Σ sales.total_cost − Σ expenses (type = expense)
- **Mahsulot bo'yicha foyda:** Σ sale_items.line_total − Σ quantity × unit_cost (sotuv paytidagi tannarx); xarajatlar ayirilmaydi
- **Ombordagi mahsulot qiymati:** Σ stock × cost_price (tannarxda) va Σ stock × price (sotuv narxida); xizmatlar va qoldig'i 0 dan kichiklar hisobga olinmaydi
- **Kam qolgan:** stock ≤ min_stock (min_stock yo'q bo'lsa 15)
- **Muddati o'tgan nasiya:** qarzi bor chek va izohidagi «Nasiya muddati» bugundan oldin
- **Uzoq sotilmagan:** omborda bor (stock > 0) mahsulotning oxirgi bekor qilinmagan sotuv sanasi; hech sotilmaganlar birinchi
- **Yalpi foyda:** savdo − Σ sales.total_cost (sotuv paytidagi tannarx); xarajatlar ayirilmaydi
- **Kunlik hisobot:** Savdo, tushum, yalpi va sof foyda — yuqoridagi formulalar bilan bitta kun uchun; yangi mijozlar = customers.created_at shu kuni; qarz, ombor — hisobot paytidagi holat; ishlab chiqarish = shu kuni tasdiqlangan (done) topshiriqlar. Tushum ≠ foyda: tushum kassaga kelgan pul, foyda savdodan tannarx va xarajat ayirilgani
- **Qoldiq necha kunga yetadi (taxminiy):** stock ÷ (oxirgi 30 kunda sotilgan miqdor ÷ 30); sotuv bo'lmasa prognoz qilinmaydi
- **Savdo pasayishi:** oxirgi 7 kun vs oldingi 7 kun (kamida 3 chek), shu oyning N kuni vs o'tgan oyning N kuni (kamida 5 chek); −20% ogohlantirish, −40% jiddiy
- **Xarajat keskin oshishi:** tur bo'yicha oxirgi 30 kun vs oldingi 30 kun: +50% va kamida 100 000 so'm — ogohlantirish, +100% — jiddiy
- **Haftalik:** «haftalik» = oxirgi 7 kun (Asosiy oyna kabi); «shu hafta» = dushanbadan bugungacha

### API yo'llari (175 ta)


**auth**

| Usul | Yo'l | Kim ishlata oladi | Izoh |
|---|---|---|---|
| POST | `/auth/login` | ochiq (loginsiz) |  |
| POST | `/auth/refresh` | ochiq (loginsiz) | Yaroqli refresh token orqali yangi access va refresh token berish. |
| POST | `/auth/logout` | har qanday kirgan xodim | Faqat shu qurilmadan chiqish: ilova o'z tokenlarini o'chiradi. |
| GET | `/auth/me` | har qanday kirgan xodim |  |

**users**

| Usul | Yo'l | Kim ishlata oladi | Izoh |
|---|---|---|---|
| GET | `/users` | har qanday kirgan xodim |  |
| GET | `/users/archived` | admin, master | Arxivlangan (o'chirilgan) xodimlar ro'yxati. |
| POST | `/users` | admin, master |  |
| PATCH | `/users/{user_id}` | admin, master |  |
| PATCH | `/users/{user_id}/shift` | har qanday kirgan xodim |  |
| DELETE | `/users/{user_id}` | admin, master | Xodimni arxivga o'tkazish (dasturga kirishi taqiqlanadi, kim va qachon o'chirgani saqlanadi). |
| POST | `/users/{user_id}/restore` | admin, master | Arxivlangan xodimni qayta tiklash. |
| DELETE | `/users/{user_id}/permanent` | admin, master | Foydalanuvchini bazadan butunlay o'chirish. |

**products**

| Usul | Yo'l | Kim ishlata oladi | Izoh |
|---|---|---|---|
| GET | `/products/price-history` | admin, master | Barcha mahsulotlar narxi o'zgarishlari (oxirgilari birinchi). |
| GET | `/products/{product_id}/price-history` | admin, master | Bitta mahsulot narxi va tannarxi o'zgarishlari tarixi. |
| GET | `/products/` | har qanday kirgan xodim |  |
| GET | `/products` | har qanday kirgan xodim |  |
| GET | `/products/by-code/{code}` | har qanday kirgan xodim |  |
| GET | `/products/{product_id}/check-price` | har qanday kirgan xodim | Tannarx raqamini ochmasdan sotish narxi tannarxdan past emasligini tekshiradi. |
| POST | `/products/upload-image` | admin, master |  |
| POST | `/products/{product_id}/image` | admin, master |  |
| POST | `/products` | admin, master |  |
| PATCH | `/products/{product_id}` | admin, master |  |
| GET | `/products/deleted` | admin, master | O'chirilgan (arxivlangan) mahsulotlar ro'yxati (tozalanganlar bundan mustasno). |
| POST | `/products/{product_id}/restore` | admin, master | O'chirilgan mahsulotni qayta tiklash. |
| DELETE | `/products/deleted/purge-all` | admin, master | O'chirilganlar ro'yxatini tozalash (bazadagi ma'lumot serverda saqlanib qoladi). |
| DELETE | `/products/{product_id}/purge` | admin, master | Bitta o'chirilgan mahsulotni ro'yxatdan tozalash (bazadagi ma'lumot serverda saqlanib qoladi). |
| DELETE | `/products/{product_id}` | admin, master | Mahsulotni savatga / arxivga o'tkazish (kim va qachon o'chirgani saqlanadi). |

**stock**

| Usul | Yo'l | Kim ishlata oladi | Izoh |
|---|---|---|---|
| GET | `/stock/audit` | admin, boshliq, ish_boshqaruvchi, master | Kirim-chiqim tekshiruvi (faqat o'qiydi): mahsulot qoldig'i harakatlarga, cheklar omborga mosmi, |
| GET | `/stock/movements` | har qanday kirgan xodim | Ombor harakatlari (eng yangisi birinchi). kind=purchase — faqat xaridlar: ular savdo harakatlari |
| POST | `/stock/purchase` | admin, ish_boshqaruvchi, master | Xarid kirimi. Tannarx — o'rtacha tortilgan (weighted average) usulida yangilanadi. |
| POST | `/stock/adjust` | admin, ish_boshqaruvchi, master |  |
| POST | `/stock/clean-purchases` | admin, ish_boshqaruvchi, master | Barcha xarid (purchase) yozuvlarini o'chirish; kirim qilingan miqdor qoldiqdan ayiriladi. |
| POST | `/stock/movements/{movement_id}/pay` | admin, ish_boshqaruvchi, master | Xarid qarzini to'lash (qisman ham). Summa berilmasa qolgan qarz to'liq to'lanadi. |
| PUT | `/stock/movements/{movement_id}` | admin, ish_boshqaruvchi, master | Xaridni tahrirlash. Miqdor/narx o'zgarsa qoldiq va o'rtacha tannarx qayta hisoblanadi. |
| DELETE | `/stock/movements/{movement_id}` | admin, ish_boshqaruvchi, master | Bitta ombor harakatini (masalan, noto'g'ri kiritilgan xaridni) o'chirish. |

**customers**

| Usul | Yo'l | Kim ishlata oladi | Izoh |
|---|---|---|---|
| GET | `/customers` | admin, boshliq, kassir, master |  |
| GET | `/customers/{id}` | admin, boshliq, kassir, master |  |
| POST | `/customers` | admin, boshliq, kassir, master |  |
| PUT | `/customers/{id}` | admin, boshliq, kassir, master |  |
| POST | `/customers/{id}/block` | admin, master | Mijozni bloklash: unga savdo va buyurtma qilib bo'lmaydi (faqat admin). |
| POST | `/customers/{id}/unblock` | admin, master | Mijozni blokdan chiqarish (faqat admin). |
| POST | `/customers/upload-image` | admin, boshliq, kassir, master |  |
| DELETE | `/customers/{id}` | admin, master |  |

**sales**

| Usul | Yo'l | Kim ishlata oladi | Izoh |
|---|---|---|---|
| POST | `/sales` | admin, boshliq, haydovchi, ish_boshqaruvchi, kassir, master |  |
| GET | `/sales` | admin, boshliq, haydovchi, ish_boshqaruvchi, kassir, master |  |
| GET | `/sales/debts` | admin, boshliq, haydovchi, ish_boshqaruvchi, kassir, master |  |
| POST | `/sales/reminders` | admin, boshliq, haydovchi, ish_boshqaruvchi, kassir, master | Qarz eslatmasi yuborildi (yoki ketmay qoldi). Mijozning bir nechta chekiga birdan yozish mumkin. |
| GET | `/sales/inspect-recent-sales` | admin, master | Oxirgi savdolarni, ularning mahsulotlarini va ombor harakatlarini ko'rish. |
| GET | `/sales/{sale_id}` | admin, boshliq, haydovchi, ish_boshqaruvchi, kassir, master |  |
| POST | `/sales/{sale_id}/payments` | admin, boshliq, haydovchi, ish_boshqaruvchi, kassir, master |  |
| POST | `/sales/{sale_id}/fulfill` | admin, boshliq, haydovchi, ish_boshqaruvchi, kassir, master |  |
| POST | `/sales/{sale_id}/cancel` | admin, kassir, master | Chek yoki buyurtmani bekor qilish. Sabab (izoh) majburiy. |
| POST | `/sales/{sale_id}/restore` | admin, master | Xato bekor qilingan chek yoki buyurtmani tiklash (faqat admin). |
| POST | `/sales/{sale_id}/return` | admin, kassir, master |  |

**production**

| Usul | Yo'l | Kim ishlata oladi | Izoh |
|---|---|---|---|
| GET | `/production` | admin, boshliq, ish_boshqaruvchi, ishchi, master |  |
| POST | `/production` | admin, ish_boshqaruvchi, master |  |
| POST | `/production/{task_id}/report` | admin, boshliq, ish_boshqaruvchi, ishchi, master | Bajarilgan ishni qayd etadi. |
| POST | `/production/{task_id}/approve` | admin, ish_boshqaruvchi, master | Ish boshqaruvchi / Admin sifat nazorati (OTK) dan o'tkazib topshiriqni tasdiqlaydi. |
| POST | `/production/{task_id}/reject` | admin, boshliq, ish_boshqaruvchi, ishchi, master | Ishchi topshiriqni qaytaradi (rad etadi). Topshiriq 'rejected' holatiga o'tadi. |

**finance**

| Usul | Yo'l | Kim ishlata oladi | Izoh |
|---|---|---|---|
| GET | `/finance/summary` | admin, boshliq, kassir, master |  |
| POST | `/expenses` | admin, boshliq, kassir, master |  |
| GET | `/expenses` | admin, boshliq, kassir, master |  |
| GET | `/finance/transactions` | admin, boshliq, kassir, master | Barcha kirim va chiqim operatsiyalari jurnali. |
| POST | `/finance/transactions` | admin, boshliq, kassir, master | Yangi kirim yoki chiqim yozuvini kiritish. |
| DELETE | `/finance/transactions/{expense_id}` | admin, master | Xato kiritilgan kirim/chiqimni o'chirish (faqat admin). Qaytarilgan pul va chek to'lovlari |
| GET | `/finance/monthly-comparison` | admin, boshliq, kassir, master | Davrlarni (oylik yoki ixtiyoriy tanlangan davr) o'rtasida solishtirish. |
| GET | `/finance/revenue-breakdown` | admin, boshliq, kassir, master | Nimadan ko'p pul tushdi (Kategoriyalar, mahsulotlar, xizmatlar va to'lov turlari bo'yicha). |
| GET | `/finance/export` | admin, boshliq, kassir, master | Excel formatidagi CSV hisobot fayli (UTF-8 BOM bilan). |
| GET | `/finance/currency-rate` | ochiq (loginsiz) | Markaziy bank (CBU) rasmiy AQSH dollari kursini olish (10 daqiqa keshlash bilan) |

**notifications**

| Usul | Yo'l | Kim ishlata oladi | Izoh |
|---|---|---|---|
| GET | `/notifications` | har qanday kirgan xodim |  |
| POST | `/notifications` | admin, master |  |
| PUT | `/notifications/{notif_id}/read` | har qanday kirgan xodim |  |
| PUT | `/notifications/read-all` | har qanday kirgan xodim |  |

**attendance**

| Usul | Yo'l | Kim ishlata oladi | Izoh |
|---|---|---|---|
| GET | `/attendance` | har qanday kirgan xodim |  |
| POST | `/attendance/check-in` | har qanday kirgan xodim |  |
| POST | `/attendance/check-out` | har qanday kirgan xodim |  |
| POST | `/attendance/bulk-check-in` | har qanday kirgan xodim |  |
| POST | `/attendance/record` | admin, master |  |
| POST | `/attendance/add-bonus` | admin, kassir, master | Xodimga mukofot (bonus / premiya) qo'shish. |
| GET | `/attendance/shift-config` | har qanday kirgan xodim | Ish vaqti va davomat qoidalarini olish. |
| POST | `/attendance/shift-config` | admin, master | Ish vaqti va davomat qoidalarini sozlash (faqat admin). |
| POST | `/attendance/pay-salary` | admin, kassir, master | Xodimga maosh to'langanini belgilash va chiqimga yozish. |
| GET | `/attendance/salary-report` | admin, boshliq, master |  |
| GET | `/attendance/my-salary` | har qanday kirgan xodim | Xodim kabineti: faqat O'ZINING shu oydagi davomati, ishlab topgani, ish orasida olgan pullari |
| GET | `/attendance/my-qr` | har qanday kirgan xodim | Xodim telefonidagi kirish QR kodi: 60 soniya yaroqli va bir martalik. |
| GET | `/attendance/my-qr-key` | har qanday kirgan xodim | Telefon internetsiz ham kirish kodini o'zi hosil qilishi uchun kalit (faqat o'ziga). |
| POST | `/attendance/scan` | admin, boshliq, ish_boshqaruvchi, kassir, master | Eshikdagi skaner: toq skan — kirdi, juft — chiqdi. 15 daqiqa ichidagi teskari skan |
| GET | `/attendance/scans` | admin, boshliq, ish_boshqaruvchi, kassir, master | Shu kungi skanlar (yangisi birinchi): kim, qachon, kirdi/chiqdi, bekor bo'lganmi, kutilyaptimi. |
| GET | `/attendance/badge/{user_id}` | admin, master |  |
| POST | `/attendance/badge/{user_id}/renew` | admin, master | Karta yo'qolsa: yangi kod beriladi, eski karta darhol ishlamay qoladi. |

**deliveries**

| Usul | Yo'l | Kim ishlata oladi | Izoh |
|---|---|---|---|
| GET | `/deliveries` | admin, boshliq, haydovchi, ish_boshqaruvchi, kassir, master |  |
| GET | `/deliveries/{delivery_id}` | admin, boshliq, haydovchi, ish_boshqaruvchi, kassir, master |  |
| POST | `/deliveries` | admin, boshliq, ish_boshqaruvchi, kassir, master |  |
| PUT | `/deliveries/{delivery_id}` | admin, boshliq, ish_boshqaruvchi, kassir, master |  |
| PATCH | `/deliveries/{delivery_id}/status` | admin, boshliq, haydovchi, ish_boshqaruvchi, kassir, master |  |
| DELETE | `/deliveries/{delivery_id}` | admin, master |  |
| POST | `/deliveries/{delivery_id}/accept` | haydovchi, master |  |
| POST | `/deliveries/{delivery_id}/reject` | har qanday kirgan xodim |  |

**settings**

| Usul | Yo'l | Kim ishlata oladi | Izoh |
|---|---|---|---|
| GET | `/settings/service-prices` | har qanday kirgan xodim | Kesish, faska, silliqlash va chizish narxlari (bo'sh bo'lsa ilova standart narxlarni ishlatadi). |
| POST | `/settings/service-prices` | admin, master | Xizmat narxlarini doimiy saqlash (faqat admin). |
| GET | `/settings/company` | ochiq (loginsiz) | Korxona nomi, manzili va aloqa telefonlarini olish. |
| POST | `/settings/company` | admin, master | Korxona rekvizitlari va telefon raqamlarini yangilash (faqat admin). |
| GET | `/settings/permissions` | har qanday kirgan xodim | Barcha rollar uchun ruxsatlar matritsasini olish. |
| POST | `/settings/permissions` | admin, master | Rollar ruxsatlarini yangilash (faqat Master va Admin). |

**backup**

| Usul | Yo'l | Kim ishlata oladi | Izoh |
|---|---|---|---|
| GET | `/backup/sql` | admin, master | Barcha jadvallar va ma'lumotlarni to'liq SQL dump fayl sifatida yuklab olish. |
| POST | `/backup/device-token` | admin, master | Shu kompyuterga faqat zaxira olish huquqini beradi. |
| GET | `/backup/auto` | ochiq (loginsiz) | Kunlik avtomatik zaxira (qurilma tokeni bilan). |
| GET | `/backup/excel` | admin, master | Barcha ma'lumotlarni qulay CSV/Excel arxivi sifatida yuklab olish. |
| POST | `/backup/restore` | admin, master | Yuklangan .sql fayl orqali butun bazani qayta tiklash (Disaster Recovery). |

**maintenance**

| Usul | Yo'l | Kim ishlata oladi | Izoh |
|---|---|---|---|
| POST | `/maintenance/recalc-return-costs` | admin, master | Qaytarilgan savdolarning tannarxini qolgan tovarlar bo'yicha qayta hisoblaydi. |
| POST | `/maintenance/reset-all-data` | admin, master | Cheklar, to'lovlar, nasiyalar, chiqimlar, xaridlar, mijozlar, davomat, bildirishnomalarni |

**studio**

| Usul | Yo'l | Kim ishlata oladi | Izoh |
|---|---|---|---|
| POST | `/studio/upload-image` | admin, boshliq, ish_boshqaruvchi, kassir, master, studio | Xona, mahsulot (front/back/side), tayyor mahsulot yoki reklama poster rasmini yuklash. |
| GET | `/studio/dashboard` | admin, boshliq, ish_boshqaruvchi, ishchi, kassir, master, studio |  |
| GET | `/studio/catalog` | admin, boshliq, ish_boshqaruvchi, ishchi, kassir, master, studio |  |
| PUT | `/studio/catalog/{product_id}` | admin, boshliq, ish_boshqaruvchi, master |  |
| GET | `/studio/finished` | admin, boshliq, ish_boshqaruvchi, ishchi, kassir, master, studio |  |
| POST | `/studio/finished` | admin, boshliq, ish_boshqaruvchi, master |  |
| PATCH | `/studio/finished/{item_id}` | admin, boshliq, ish_boshqaruvchi, master |  |
| DELETE | `/studio/finished/{item_id}` | admin, boshliq, ish_boshqaruvchi, master |  |
| GET | `/studio/designs` | admin, boshliq, ish_boshqaruvchi, ishchi, kassir, master, studio |  |
| POST | `/studio/designs/generate` | admin, boshliq, ish_boshqaruvchi, kassir, master, studio |  |
| POST | `/studio/designs/{design_id}/regenerate` | admin, boshliq, ish_boshqaruvchi, kassir, master, studio |  |
| PATCH | `/studio/designs/{design_id}` | admin, boshliq, ish_boshqaruvchi, kassir, master, studio |  |
| DELETE | `/studio/designs/{design_id}` | admin, boshliq, ish_boshqaruvchi, master |  |
| POST | `/studio/designs/{design_id}/create-sale` | admin, boshliq, kassir, master |  |
| GET | `/studio/settings` | admin, boshliq, ish_boshqaruvchi, ishchi, kassir, master, studio |  |
| PUT | `/studio/settings` | admin, boshliq, ish_boshqaruvchi, master |  |

**ai**

| Usul | Yo'l | Kim ishlata oladi | Izoh |
|---|---|---|---|
| POST | `/ai/ask` | admin — faqat admin (master ham emas) |  |
| POST | `/ai/context/reset` | admin — faqat admin (master ham emas) | Yangi suhbat: qisqa xotira (oldingi so'rov filtrlari) tozalanadi. Doimiy sozlamalar qoladi. |
| GET | `/ai/log` | admin — faqat admin (master ham emas) |  |
| POST | `/ai/log/{log_id}/feedback` | admin — faqat admin (master ham emas) |  |
| GET | `/ai/panel` | admin — faqat admin (master ham emas) | AI boshqaruv paneli: faoliyat, vositalar, amallar, xatolar, tezlik, baholar, bilimlar, o'rganish. |
| GET | `/ai/settings` | admin — faqat admin (master ham emas) |  |
| PUT | `/ai/settings` | admin — faqat admin (master ham emas) |  |
| GET | `/ai/learning` | admin — faqat admin (master ham emas) | O'rganish takliflari: «bu ibora = shu savol». pending — tasdiq kutmoqda. |
| POST | `/ai/learning` | admin — faqat admin (master ham emas) |  |
| POST | `/ai/learning/{phrase_id}/approve` | admin — faqat admin (master ham emas) | Tasdiqlash: ma'no AI uchun tushunarli va faqat o'qish/hisobot/oyna ochish bo'lsa. |
| POST | `/ai/learning/{phrase_id}/reject` | admin — faqat admin (master ham emas) |  |
| GET | `/ai/actions` | admin — faqat admin (master ham emas) | AI taklif qilgan va bajargan amallar jurnali (audit): kim, qachon, nima, natija yoki xato. |
| POST | `/ai/actions/{action_id}/confirm` | admin — faqat admin (master ham emas) | Foydalanuvchi tasdiqlagan rejani bajaradi (oddiy server funksiyalari va ularning tekshiruvlari bilan). |
| POST | `/ai/actions/{action_id}/cancel` | admin — faqat admin (master ham emas) |  |
| GET | `/ai/insights` | admin — faqat admin (master ham emas) | Biznes tahlili: topilgan muammolar (daraja, dalil, tavsiya). Faqat o'qiydi, hech narsa o'zgartirmaydi. |
| GET | `/ai/daily-report` | admin — faqat admin (master ham emas) | Kunlik hisobot: savdo, tushum, xarajat, foyda, yangi mijozlar, qarzlar, ombor, ishlab chiqarish + metodika. |
| GET | `/ai/memory` | admin — faqat admin (master ham emas) | Foydalanuvchining o'z xotirasi, 5 tur bo'yicha. Boshqa foydalanuvchining xotirasi ko'rinmaydi. |
| DELETE | `/ai/memory/{note_id}` | admin — faqat admin (master ham emas) |  |
| GET | `/ai/knowledge/status` | admin — faqat admin (master ham emas) | Bilimlar bazasi kod va bazaga mosmi: o'zgargan API/jadval/ustunlar, tavsifsiz yangi modullar, |
| GET | `/ai/knowledge` | admin — faqat admin (master ham emas) | AI bilimlar bazasi: modullar, rollar, ma'lum kamchiliklar va statistika (API/jadval ro'yxatisiz). |
| POST | `/ai/knowledge/refresh` | admin — faqat admin (master ham emas) | Bilimlar bazasini ishlab turgan koddan qayta quradi (bazadagi ma'lumotga tegmaydi). |
| GET | `/ai/log/export` | admin — faqat admin (master ham emas) |  |
| POST | `/ai/voice` | admin — faqat admin (master ham emas) | Ovozli buyruq (audio fayl yoki matn) -> STT -> NamunaAI -> o'zbekcha ovozli javob. |
| POST | `/ai/vision` | admin — faqat admin (master ham emas) | Visual AI & OCR: rasm/hujjat tahlili, mahsulotni tanish va multimodal savol-javob. |
| GET | `/ai/agent/autonomy` | admin — faqat admin (master ham emas) |  |
| PUT | `/ai/agent/autonomy` | admin — faqat admin (master ham emas) |  |
| POST | `/ai/agent/execute` | admin — faqat admin (master ham emas) |  |
| GET | `/ai/agent/advisor` | admin — faqat admin (master ham emas) |  |
| POST | `/ai/agent/proactive-scan` | admin — faqat admin (master ham emas) |  |
| GET | `/ai/agent/tasks` | admin — faqat admin (master ham emas) |  |
| POST | `/ai/agent/tasks` | admin — faqat admin (master ham emas) |  |
| POST | `/ai/agent/tasks/run-due` | admin — faqat admin (master ham emas) |  |
| POST | `/ai/agent/tasks/{task_id}/run` | admin — faqat admin (master ham emas) |  |
| PATCH | `/ai/agent/tasks/{task_id}/toggle` | admin — faqat admin (master ham emas) |  |
| DELETE | `/ai/agent/tasks/{task_id}` | admin — faqat admin (master ham emas) |  |
| GET | `/ai/agent/recovery` | admin — faqat admin (master ham emas) |  |
| POST | `/ai/agent/tasks/{task_id}/retry` | admin — faqat admin (master ham emas) |  |
| GET | `/ai/agent/audit` | admin — faqat admin (master ham emas) |  |
| GET | `/ai/control-center` | admin — faqat admin (master ham emas) | Phase 5: Yagona AI Boshqaruv Markazi (12 bo'lim). |
| GET | `/ai/memory/all` | admin — faqat admin (master ham emas) |  |
| DELETE | `/ai/memory/{mem_id}` | admin — faqat admin (master ham emas) |  |
| POST | `/ai/memory/business-rule` | admin — faqat admin (master ham emas) |  |
| PUT | `/ai/memory/fix` | admin — faqat admin (master ham emas) |  |
| GET | `/ai/models` | admin — faqat admin (master ham emas) |  |
| PUT | `/ai/models` | admin — faqat admin (master ham emas) |  |
| GET | `/ai/evaluation` | admin — faqat admin (master ham emas) |  |

**public**

| Usul | Yo'l | Kim ishlata oladi | Izoh |
|---|---|---|---|
| GET | `/public/catalog` | ochiq (loginsiz) |  |
| GET | `/public/catalog/{product_id}` | ochiq (loginsiz) |  |

### Ma'lumotlar bazasi jadvallari (37 ta)

- **users** (15 ustun): id, username, full_name, password_hash, role, salary, salary_type, is_active, can_login, is_on_shift, is_archived, archived_at, archived_by_name, token_version, created_at
- **attendance** (9 ustun): id, user_id →users.id, date, check_in, check_out, worked_hours, status, note, created_at
- **staff_badges** (3 ustun): user_id →users.id, code, created_at
- **attendance_scans** (8 ustun): id, user_id →users.id, scanned_at, kind, cancelled, device, created_by, token_sig
- **products** (31 ustun): id, name, category, sku, qr_code, unit, dona_m2, thickness, tile_length, tile_width, box_pieces, box_m2, min_stock, price, cost_price, sort, has_sorts, color, price_sort1, price_sort1_5, price_sort2, reserved_qty, raw_material_id →products.id, waste_ratio, cutting_rate, image_url, stock, is_active, deleted_at, deleted_by_name, created_at
- **stock_movements** (14 ustun): id, product_id →products.id, qty_delta, kind, ref_type, ref_id, note, created_by →users.id, created_at, unit_cost, supplier, payment_method, paid_amount, due_date
- **purchase_payments** (6 ustun): id, movement_id →stock_movements.id, amount, method, created_by →users.id, created_at
- **customers** (10 ustun): id, name, phone, passport, photo_url, created_at, is_blocked, blocked_reason, blocked_at, blocked_by_name
- **sales** (18 ustun): id, customer_id →customers.id, cashier_id →users.id, total, total_cost, paid, currency_rate, paid_uzs, paid_usd, status, note, received_by_name, received_by_phone, delivery_type, receiver_doc_or_car, fulfilled_by_name, fulfilled_at, created_at
- **sale_sync_keys** (2 ustun): offline_id, sale_id
- **sale_items** (8 ustun): id, sale_id →sales.id, product_id →products.id, product_name, quantity, unit_price, unit_cost, line_total
- **payments** (6 ustun): id, sale_id →sales.id, amount, method, received_by →users.id, created_at
- **expenses** (8 ustun): id, type, category, amount, payment_method, note, created_by →users.id, created_at
- **product_price_logs** (10 ustun): id, product_id →products.id, product_name, field, old_value, new_value, source, user_id →users.id, user_name, created_at
- **production_tasks** (16 ustun): id, product_id →products.id, assigned_to →users.id, planned_qty, produced_qty, waste_qty, status, approved_by →users.id, approved_at, note, order_id, cut_length, cut_width, cut_pieces, cut_spec, created_at
- **notifications** (6 ustun): id, title, message, kind, is_read, created_at
- **deliveries** (18 ustun): id, sale_id →sales.id, driver_id →users.id, vehicle_number, vehicle_model, driver_name, driver_phone, recipient_name, recipient_phone, destination_address, delivery_fee, fee_payer, status, dispatch_time, delivered_time, note, is_deleted, created_at
- **delivery_items** (6 ustun): id, delivery_id →deliveries.id, product_id →products.id, product_name, quantity, unit
- **app_settings** (3 ustun): key, value, updated_at
- **studio_product_meta** (8 ustun): product_id →products.id, material_type, short_description, front_image_url, back_image_url, side_image_url, extra_images_json, updated_at
- **studio_finished_products** (13 ustun): id, name, category, material_used, images_json, description, price, pricing_method, production_info, is_active, created_by →users.id, created_at, updated_at
- **studio_designs** (22 ustun): id, title, room_type, original_image_url, result_image_url, ad_poster_url, prompt_used, ai_provider, ai_status, ai_message, placements_json, estimated_total, customer_id →customers.id, customer_name, customer_phone, notes, order_status, sale_id →sales.id, created_by →users.id, created_by_name, created_at, updated_at
- **login_throttles** (5 ustun): rate_key, attempts, window_start, blocked_until, updated_at
- **audit_logs** (8 ustun): id, actor_id, actor_name, action, target, ip, details, created_at
- **debt_reminders** (6 ustun): id, sale_id →sales.id, channel, status, created_by →users.id, created_at
- **ai_question_logs** (17 ustun): id, user_id →users.id, user_name, question, previous, answer, rows_json, section, understood, marked_wrong, feedback, conversation_id, tool, duration_ms, rating, error, created_at
- **ai_contexts** (5 ustun): id, user_id →users.id, conversation_id, state_json, updated_at
- **ai_user_prefs** (4 ustun): user_id →users.id, answer_style, alerts_enabled, updated_at
- **ai_memories** (5 ustun): id, user_id →users.id, kind, text, created_at
- **ai_learned_phrases** (10 ustun): id, phrase, meaning, status, source, source_log_id, created_by_name, reviewed_by_name, created_at, reviewed_at
- **ai_actions** (13 ustun): id, user_id →users.id, user_name, tool, question, params_json, summary, status, result_json, error, created_at, expires_at, executed_at
- **ai_automation_tasks** (17 ustun): id, user_id →users.id, user_name, title, command, schedule_type, condition_json, autonomy_level, is_active, last_run_at, next_run_at, last_status, last_result, last_error, run_count, idempotency_key, created_at
- **ai_audit_logs** (15 ustun): id, user_id →users.id, user_name, command, function_name, autonomy_level, changed_data_json, status, result_summary, error, approved_by_id, approved_by_name, task_id, idempotency_key, created_at
- **ai_token_usage** (11 ustun): id, user_id →users.id, provider, model_name, endpoint, prompt_tokens, completion_tokens, total_tokens, estimated_cost_usd, latency_ms, created_at
- **ai_self_evaluations** (13 ustun): id, log_id, audit_id, command, function_name, understood_ok, correct_function, result_accurate, error_occurred, user_confirmed, score_pct, suggestion, created_at
- **ai_workflows** (12 ustun): id, user_id →users.id, name, trigger_type, condition_json, action_type, action_params_json, is_active, run_count, last_run_at, last_result, created_at
- **ai_message_drafts** (13 ustun): id, user_id →users.id, customer_id →customers.id, customer_name, channel, recipient, message_text, status, approved_by_id, approved_by_name, error, created_at, sent_at

<!-- AVTOMATIK QISM: OXIRI -->
