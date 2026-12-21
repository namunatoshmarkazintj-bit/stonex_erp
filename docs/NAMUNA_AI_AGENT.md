# Namuna AI — Namuna Tosh Jilo ERP agenti (yakuniy hujjat)

Holat: 2026-12-21, 1–5-bosqichlar. Kod shu kompyuterda, serverga hali chiqarilmagan.

## 1. Arxitektura

Namuna AI tashqi til modelidan (ChatGPT kabi) **foydalanmaydi**. Savol server ichida tushuniladi va
javob ERP bazasidan hisoblanadi. Ma'lumot tashqariga chiqmaydi, token sarfi yo'q.

```
Ilova (namuna_ai_screen.dart, namuna_ai_panel.dart)
   │  POST /ai/ask {question, previous, conversation_id}
   ▼
routers/ai.py ── faqat admin ── vaqt o'lchash, jurnal (ai_question_logs), xato ushlash
   ▼
NamunaAI.ask()  (services/namuna_ai.py) — yagona kirish nuqtasi
   1. Tayyorlash: kirill → lotin, qisqartmalar va imlo xatolari, admin tasdiqlagan iboralar
   2. Amal rejasi (ai_planner.py): savdo, to'lov, mijozni tahrirlash, chekni bekor qilish → faqat reja
   3. Suhbat konteksti (ai_contexts): «endi faqat 1-sortlarini» → oldingi so'rov yangi filtr bilan
   4. Bir nechta topshiriq: «savdoni ko'rsatib, qarzdorlarni ham chiqar» → qismlarga bo'linadi
   5. Bitta savol: yo'naltirish → vosita (ai_tools.TOOLS) → javob
   6. Ruxsat tekshiruvi: vosita foydalanuvchi roliga ochiqmi
   7. Kontekstni saqlash, javob shakli (qisqa / oddiy / batafsil)
```

| Modul | Fayl | Vazifasi |
|---|---|---|
| ERP Knowledge Base | `ai_knowledge/` (`erp_knowledge.json`, `ERP_AI_KNOWLEDGE.md`) | 17 modul, 131 API, 25 jadval, rollar, formulalar |
| Database Intelligence | `services/namuna_ai.py` | savdo, tushum, qarz, ombor, mijoz, xodim … (bazani faqat o'qiydi) |
| Function Calling | `services/ai_tools.py` | 51 vosita: o'qish, hisobot, oyna ochish, amallar |
| ERP Navigation | `namuna_ai.py` (`SECTIONS`) | «Omborni och» → ilova oynani ochadi |
| Business Analytics | `services/ai_insights.py` | kunlik hisobot, «nega savdo kamaydi», foydali mahsulotlar |
| Decision Support | `ai_insights.py` | har muammoga daraja, dalil, tavsiya |
| Error Detection | `ai_insights.py`, `ai_events.py` | hisob xatolari, takroriy yozuvlar, qoldiq farqi; ogohlantirishlar |
| User Context | `ai_user_prefs`, ruxsat tekshiruvi | rol, javob shakli, ogohlantirish sozlamasi, shaxsiy takliflar |
| Conversation Memory | `ai_contexts` (qisqa), `ai_question_logs` (tarix) | 30 daqiqalik suhbat konteksti; doimiy tarix |
| Boshqaruv paneli | `services/ai_panel.py`, `namuna_ai_panel.dart` | statistika, sozlamalar, o'rganish |

## 2. Imkoniyatlar

**Savollar (bazani faqat o'qiydi):** savdo, tushum (naqd, karta, bank), foyda (yalpi va sof), xarajat,
qarzdorlar, muddati o'tgan va qisman to'langan nasiyalar, to'lov tarixi, ta'minotchi qarzi, xaridlar,
ombor (o'lcham, tur va sort bo'yicha; m2 pachka va donaga aylantiriladi), kam qolgan, sotilmagan va uzoq
sotilmagan tovarlar, eng ko'p sotilganlar, mijozlar, xodimlar, davomat, buyurtmalar, yetkazish, ishlab
chiqarish, dollar kursi. Davrlar: bugun, kecha, hafta, oy, yil, sana, oy nomi.

**Tahlil va tavsiya:** «Muammolar bormi?», «Kunlik hisobot», «Nega savdo kamaydi?», «Qaysi mahsulotga
e'tibor kerak?», «Qarzdorlik bo'yicha qanday muammolar bor?», «Qaysi mahsulotlar foydaliroq?».
Kunlik hisobotda savdo, tushum va foyda alohida, formulasi bilan ko'rsatiladi.

**Suhbat:**
- «Ombordagi 60×60 mahsulotlarni ko'rsat» → «Endi faqat 1-sortlarini ko'rsat» → «2-sortichi?»
- «Shu oy savdo» → «O'tgan oychi?»
- Qisqartma va imlo xatolari: «bgn svdo», «qrz», «maxsulotlar», «qarizdorlar».
- Bir nechta topshiriq (4 tagacha): «Bugungi savdo, tushum va muddati o'tgan qarzlar».

**Amallar (faqat tasdiq bilan):** savdo yaratish, qarz to'lovini kiritish, mijoz telefoni yoki ismini
o'zgartirish, chekni sabab bilan bekor qilish. AI reja tuzadi. Amal foydalanuvchi «Tasdiqlash»ni
bosgandagina ilovaning o'z server funksiyalari bilan bajariladi. Reja 15 daqiqada eskiradi va ikki marta
bajarilmaydi. Har bir qadam `ai_actions` jurnaliga yoziladi.

**Ogohlantirishlar:** yangi nasiya; tovar eng kam miqdordan pastga tushishi yoki tugashi; kuniga bir
marta jiddiy muammolar. Faqat bildirishnoma, faqat rahbariyatga ko'rinadi. Panelda o'chirish mumkin.

**Boshqaruv paneli** (chat pastidagi «AI boshqaruv paneli» tugmasi):
- **Umumiy:** savollar soni va tushunilgan ulush, javob tezligi (o'rtacha va 95%), baholar, token
  sarfi, ko'p ishlatilgan vositalar, bilimlar bazasi holati.
- **Amallar:** tasdiqlangan, bekor qilingan va bajarilmagan amallar jurnali.
- **Xatolar:** ichki xatolar va bajarilmagan amallar.
- **O'rganish:** tasdiq kutayotgan iboralar.
- **Sozlamalar:** javob shakli va ogohlantirishlar.

**Nazorat ostida o'rganish:**
- Taklif ikki yo'l bilan yaratiladi:
  - «Javob noto'g'ri» oynasida «Aslida nimani so'ragandingiz?» maydoni to'ldirilsa;
  - tushunilmagan savoldan keyin 3 daqiqa ichida tushunilgan savol berilsa.
- Taklif admin tasdiqlamaguncha ishlatilmaydi.
- Tasdiqlashdan oldin server tekshiradi: ma'no tushunarli bo'lishi va faqat ma'lumot ko'rish, hisobot
  yoki oyna ochishga olib borishi kerak. Savdo, to'lov yoki yopiq ma'lumotga bog'lab bo'lmaydi.

## 3. Cheklovlar

- **Faqat admin ishlatadi.** Bu egasining qarori. Dvigatel rollarni tekshirishga tayyor: kassirga
  ochilsa, kassir faqat o'z rolida ochiq ma'lumotni ko'radi.
- **Til modeli yo'q:** savollar kalit so'zlar, nomlar va qoidalar bo'yicha tushuniladi. Juda erkin
  yoki ko'p shartli gaplar («Valining o'tgan oydagi karta bilan to'lagan nasiyasi») to'liq ajratilmaydi.
  Tushunilmasa, AI buni ochiq aytadi va misollar beradi.
- **Prognozlar taxminiy:** masalan qoldiq necha kunga yetishi oxirgi 30 kunlik sotuvdan hisoblanadi.
  Mavsum va buyurtma rejasi hisobga olinmaydi.
- **«Nega» savollari:** AI raqamlardagi farqni ko'rsatadi, tashqi sabablarni (mavsum, raqobat) bilmaydi.
- **AI orqali qilinmaydi:** o'chirish, narx o'zgartirish, xarid kiritish.
- **Sort filtri** `products.sort` ustuniga bog'liq: sorti yozilmagan mahsulot sort bo'yicha topilmaydi.
- **Ma'lum kamchiliklar:** server kodidagi 5 ta kamchilik `ERP_AI_KNOWLEDGE.md` ning «Kod tahlilida
  topilgan kamchiliklar» bo'limida. Ular bu ishda tuzatilmagan, chunki egasi bunga ruxsat bermagan.

## 4. Test natijalari

Har bir test fayli alohida jarayonda ishga tushirildi.

| Test | Natija |
|---|---|
| `tests/test_ai_final.py` — yakuniy sinov, **119 holat**, 12 yo'nalish | 13/13 o'tdi |
| `tests/test_ai_insights.py` — tahlil, kunlik hisobot, ogohlantirishlar | 14/14 |
| `tests/test_ai_agent.py` — amallar va tasdiq (3-bosqich) | 10/10 |
| `tests/test_ai_business.py` — biznes hisoblari (2-bosqich) | 10/10 |
| `tests/test_ai_knowledge.py` — bilimlar bazasi (1-bosqich) | 6/6 |
| `tests/test_namuna_ai.py` | 11/11 |
| Qolgan server testlari (14 fayl + studio) | hammasi o'tdi |
| Ilova testlari (Flutter), shu jumladan AI paneli | 98/98 |

Yakuniy sinovdagi 119 holat yo'nalishlar bo'yicha:

| Yo'nalish | Holatlar |
|---|---|
| Oddiy savol-javob | 10 |
| Ma'lumot qidirish | 12 |
| Hisob-kitoblar | 10 |
| Sahifalarni boshqarish | 10 |
| Savdo va to'lov | 8 |
| Qarzdorlik | 10 |
| Ombor va suhbat konteksti | 11 |
| Moliyaviy hisobotlar | 10 |
| Ko'p bosqichli buyruqlar | 11 |
| Xavfsizlik | 14 |
| O'rganish | 6 |
| Panel va sozlamalar | 6 |
| **Jami** | **119** |

Raqamlar test ichida qo'lda hisoblab tekshiriladi.

Qo'shimcha tekshiruvlar:
- 5000 chekli sun'iy bazada to'liq muammo tekshiruvi 1,2 soniya davom etdi.
- Eski bazada migratsiya ishladi: yangi ustunlar va jadvallar qo'shildi, eski yozuvlar saqlandi.

**Sinab ko'rilmagan:** haqiqiy server bazasi (kompyuterdagi baza bo'sh) va telefonda ishlashi (ilova
qayta yig'ilmagan).

Sinov paytida topilib tuzatilgan xatolar:
1. «60x60 qancha qoldi» savoliga o'lcham bo'yicha emas, nomida «60x60» bor mahsulot bo'yicha javob
   chiqardi. Endi nomdagi o'lcham nom so'zi hisoblanmaydi.
2. `GET /users` rolni funksiya ichida tekshiradi, shuning uchun AI uni «hammaga ochiq» deb hisoblagan.
   Endi xodim, maosh va davomat vositalarida aniq rollar bor. Natijada kassirga maosh ochilmaydi.

## 5. Xavfsizlik holati

- **Kirish:** `/ai/*` yo'llari faqat admin uchun. Kassir va boshqa rollar 403 oladi (testda tekshirilgan).
- **Ruxsat:** AI foydalanuvchi roliga yopiq vositani ishlatmaydi. Vosita ruxsati tegishli API yo'lidan
  olinadi; API ruxsatni funksiya ichida tekshirsa, vositaga aniq rollar yoziladi.
- **Amallar:** faqat tasdiq bilan bajariladi.
  - Rejani boshqa foydalanuvchi, hatto boshqa admin ham, tasdiqlay olmaydi (403).
  - Bajarilgan reja qayta bajarilmaydi (409); eskirgan reja bajarilmaydi (410).
  - Bajarilmagan amal «bajarildi» deb ko'rsatilmaydi.
- **Bazani o'zgartirish:** savollar, tahlil va hisobotlar bazani o'zgartirmaydi (testda «oldin–keyin»
  bilan tekshirilgan). AI faqat o'z jurnallarini, suhbat kontekstini va sozlamalarini yozadi.
- **O'zini takomillashtirish:** kod, baza tuzilmasi va xavfsizlik qoidalari o'zgarmaydi. Iboralar faqat
  admin tasdig'i bilan va faqat xavfsiz ma'noga qo'shiladi.
- **Ogohlantirishlar:** `ai_alert` xabarini faqat AI yozadi; boshqa foydalanuvchi yozolmaydi (400).
  Bu xabarlar faqat rahbariyatga ko'rinadi.
- **Maxfiylik:** ma'lumot tashqi xizmatga yuborilmaydi.

## 6. Kelajakda rivojlantirish

1. **Til modeli (ixtiyoriy):** murakkab gaplarni tushunish uchun til modeli faqat savolni vositaga
   aylantirishi mumkin. Hisob va ruxsatlar hozirgidek serverda qoladi. Bu ma'lumotni tashqariga
   yuboradi, shuning uchun alohida qaror kerak.
2. **Boshqa rollar uchun AI:** kassir, boshliq va ish boshqaruvchiga o'z ruxsati doirasida ochish
   (dvigatel tayyor).
3. **Namuna Kafel:** 1–5-bosqichlarni Kafel dasturiga ko'chirish.
4. **Ovozli savol** (telefon mikrofoni orqali).
5. **Rejali hisobotlar:** kunlik hisobotni belgilangan vaqtda Telegram'ga yuborish (egasi ruxsati bilan).
6. **Prognozni aniqlashtirish:** mavsum, buyurtmalar va ishlab chiqarish rejasini hisobga olish.
7. **Ma'lum kamchiliklarni tuzatish** (`ERP_AI_KNOWLEDGE.md`, «Kod tahlilida topilgan kamchiliklar»).

## 7. PHASE 1 — ilg'or bilim va xotira (qo'shimcha)

| Qism | Fayl | Nima qiladi |
|---|---|---|
| Bo'limlar mexanizmi | `backend/app/ai_knowledge/domains.py` | 12 bo'lim (ombor, mahsulotlar, savdo, mijozlar, qarzdorlik, to'lovlar, ishlab chiqarish, moliya, xarajatlar, analitika, xodimlar, sozlamalar) qanday ishlashi, manbasi bilan |
| Mahsulot qoidalari | `domains.py` (`PRODUCT_RULES`) | o'lcham, dona/pachka m2, birliklarni aralashtirmaslik, sort, tannarx (o'rtacha usul) |
| Katalog tarkibi | `NamunaAI.catalog_profile` | turlar, birliklar, o'lchamlar, sortlar, pachkalar — har safar bazadan (eskirmaydi) |
| Birlik hisoblari | `convert_qty`, `_units_route` | «5 pachka Krea 044 necha m2?» — faqat mahsulotning o'z ma'lumoti bilan; ma'lumot yo'q bo'lsa taxmin qilinmaydi |
| Xotira (5 tur) | `backend/app/services/ai_memory.py`, `GET /ai/memory` | qisqa, uzoq, biznes bilimlari, foydalanuvchi konteksti, amallar tarixi |
| Ma'no bo'yicha qidiruv | `backend/app/services/ai_semantic.py` | 20 niyat, 99 parafraza (+ asosiy savollar); tashqi xizmatsiz |
| Bilimlarni yangilash | `builder.status()`, `verify()`, `GET /ai/knowledge/status` | kod/baza o'zgarsa «eskirgan»; tavsifsiz yangi modul haqida taxmin qilinmaydi |

**Xotira qoidalari.**
- «Eslab qol: …» faqat o'sha foydalanuvchining xotirasiga yoziladi. «qisqa / batafsil javob» desa, javob
  shakli ham o'zgaradi.
- «Nimani eslab qolding?» xotirani ko'rsatadi, «… ni unut» eslatmani o'chiradi.
- Parol, karta raqami, pasport va kalitlar xotiraga yozilmaydi, jurnalda esa `[maxfiy]` qilib yashiriladi.
- Bir foydalanuvchi boshqasining xotirasini va suhbat kontekstini ko'rmaydi.

**Ma'no bo'yicha qidiruv qoidalari.**
- Qoidalar javob topmasa ishlatiladi. Qoida faqat umumiy so'z («pul», «mahsulot») bo'yicha topgan bo'lsa ham
  ishlatiladi.
- Nom, chek raqami yoki amal bilan topilgan javob hech qachon almashtirilmaydi.
- Javobda «… ma'nosida tushundim» deb ochiq aytiladi. Mazmunli so'z mos kelmasa, AI «tushunmadim» deydi
  («ob-havo», «futbol» ga noto'g'ri javob bermaydi).

**Testlar:** `backend/tests/test_ai_brain.py` — 39 ta, hammasi o'tdi.

**Aniqlangan muammolar:**
1. `products.sort` maydoniga ba'zi mahsulotlarda kod yoki rang yozilgan. 5-bosqichdagi sort filtri «125» ni
   1-sort deb o'qirdi — tuzatildi.
2. Kassada (`to_base_qty`) pachka o'lchami yo'q mahsulot pachkada sotilsa, 1 pachka 1.44 deb olinadi. Bu
   kassa kodi, unga tegilmagan.
3. «Qayta olib kelish …» gapi «olib» so'zi sabab oyna ochish buyrug'i deb tushunilardi — tuzatildi.
4. Serverdan olingan nusxada (2026-11-21) «Marmar» turi yo'q. Joriy holatni AI har safar bazadan oladi.
