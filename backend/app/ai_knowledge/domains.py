"""ERP bo'limlarining ishlash mexanizmi (Namuna AI uchun, qo'lda yozilgan va koddan tekshirilgan).

Har bir bandda manba (source) ko'rsatilgan. Bu yerda faqat QOIDALAR yoziladi — sonlar (nechta mahsulot,
qanday turlar bor) eskirib qoladi, shuning uchun ular har safar bazadan jonli hisoblanadi
(NamunaAI.catalog_profile). Kod o'zgarsa builder.status() farqni ko'rsatadi.
"""
from __future__ import annotations

DOMAINS: list[dict] = [
    {
        "key": "stock", "title": "Ombor", "words": ["ombor", "sklad", "qoldiq", "kirim chiqim"],
        "modules": ["stock", "purchases", "products"],
        "mechanism": [
            "Qoldiq products.stock ustunida, mahsulotning asosiy birligida (m2, dona, kg) saqlanadi.",
            "Har o'zgarish stock_movements ga yoziladi va qoldiq shu zahoti o'zgaradi (services/stock.py add_movement).",
            "Harakat turlari: opening (boshlang'ich), purchase (xarid +), sale (sotuv −), production (tayyor mahsulot +), "
            "raw_consumption (xomashyo sarfi −), waste (chiqindi), return (qaytarish/bekor qilish +), adjustment "
            "(inventarizatsiya tuzatishi ±).",
            "Buyurtma (status=order) qoldiqni kamaytirmaydi, faqat reserved_qty ni band qiladi; topshirilganda sotuv "
            "harakati yoziladi.",
            "Kam qolgan: stock ≤ min_stock (min_stock bo'lmasa 15).",
            "Xaridni o'chirish qoldiq manfiy bo'lib qoladigan bo'lsa rad etiladi (routers/stock.py).",
        ],
        "data": ["products.stock", "products.min_stock", "products.reserved_qty", "stock_movements"],
        "questions": ["Omborda nima kam?", "60x60 qancha qoldi?", "Ombor qiymati qancha?"],
        "source": "backend/app/services/stock.py, backend/app/routers/stock.py",
    },
    {
        "key": "products", "title": "Mahsulotlar", "words": ["mahsulot", "tovar", "katalog"],
        "modules": ["products"],
        "mechanism": [
            "Mahsulot kartasi: nom, tur (category), birlik (unit), o'lcham bo'yi × eni sm da (tile_length × "
            "tile_width), pachkadagi dona (box_pieces), 1 pachka m2 (box_m2), 1 dona m2 (dona_m2), narx, tannarx, sort, rang.",
            "Narx va tannarx asosiy birlik uchun (masalan 1 m2 uchun).",
            "Narx yoki tannarx o'zgarsa product_price_logs ga yoziladi (narx tarixi).",
            "O'chirish — savatga (deleted_at), keyin tiklash mumkin.",
            "«Xizmat» turidagi mahsulotlar (razmer kesish, faska ...) ombor harakatisiz sotiladi.",
        ],
        "data": ["products", "product_price_logs"],
        "questions": ["Krea 044 narxi qancha?", "Qanday mahsulot turlari bor?"],
        "source": "backend/app/routers/products.py, backend/app/models.py (Product)",
    },
    {
        "key": "sales", "title": "Savdo", "words": ["savdo", "sotuv", "chek", "kassa", "pos"],
        "modules": ["pos", "sales", "orders"],
        "mechanism": [
            "Kassada miqdor m2, pachka yoki donada kiritiladi va asosiy birlikka aylantiriladi (services/sales.py "
            "to_base_qty).",
            "Chek summasi = Σ (miqdor × narx) + xizmat haqi; tannarx = Σ (miqdor × sotuv paytidagi tannarx).",
            "Internet orqali sotuvda narx tannarxdan past bo'lsa rad etiladi; oflayn savdo keyin yuborilsa qabul qilinadi.",
            "So'mda to'lov butun so'mga yaxlitlanadi; to'lov chek summasidan oshmaydi.",
            "Bekor qilishda tovar omborga qaytadi, to'langan pul «qaytarilgan» (expenses.type = refund) bo'lib "
            "yoziladi, chek summasi 0 bo'ladi.",
            "Qisman qaytarishda (vozvrat) qator miqdori, chek summasi, tannarx va to'langan qismi kamayadi.",
            "Oflayn savdolar offline_id bilan ikki marta yozilmaydi (sale_sync_keys).",
        ],
        "data": ["sales", "sale_items", "payments", "sale_sync_keys"],
        "questions": ["Bugungi savdo qancha?", "#12 chek", "Eng ko'p sotilgan mahsulotlar"],
        "source": "backend/app/services/sales.py",
    },
    {
        "key": "customers", "title": "Mijozlar", "words": ["mijoz", "klient", "xaridor"],
        "modules": ["customers"],
        "mechanism": [
            "Mijoz: ism, telefon, pasport, rasm. Kassada ism va telefon yozilsa mijoz yaratiladi.",
            "Mijozning cheklari va qarzi sales jadvalidan hisoblanadi (alohida qarz ustuni yo'q).",
            "Takroriy yozuvlar: telefonning oxirgi 9 raqami yoki ismi bir xil bo'lsa (Namuna AI tekshiradi).",
        ],
        "data": ["customers", "sales.customer_id"],
        "questions": ["Ali Testov", "Takroriy mijozlar bormi?", "Eng yaxshi mijozlar"],
        "source": "backend/app/routers/customers.py",
    },
    {
        "key": "debts", "title": "Qarzdorlik", "words": ["qarz", "nasiya", "qarzdor"],
        "modules": ["debts"],
        "mechanism": [
            "Chek qarzi = sales.total − sales.paid; bekor qilingan cheklar hisobga olinmaydi.",
            "To'lov muddati chek izohida «[Nasiya muddati: kk.oo.yyyy]» ko'rinishida saqlanadi; muddati o'tgani = "
            "shu sana bugundan oldin va qarz bor.",
            "Qarz to'lovi payments ga yoziladi va sales.paid oshadi (services/sales.py add_payment).",
            "Namuna AI orqali mijoz qarzi to'lansa, eng eski chekdan boshlab taqsimlanadi (faqat tasdiq bilan).",
            "Ta'minotchiga qarzimiz alohida: xarid summasi − purchase_payments.",
        ],
        "data": ["sales.total", "sales.paid", "sales.note", "payments", "purchase_payments"],
        "questions": ["Kim eng ko'p qarzdor?", "Muddati o'tgan qarzlar", "Ta'minotchiga qarzimiz"],
        "source": "backend/app/services/sales.py, backend/app/routers/sales.py",
    },
    {
        "key": "payments", "title": "To'lovlar", "words": ["tolov", "tushum", "naqd", "karta", "bank"],
        "modules": ["pos", "debts", "finance"],
        "mechanism": [
            "To'lov usullari: naqd, karta, bank (eski yozuvlarda cash, card).",
            "Savdodagi birinchi to'lov chek sanasi bilan yoziladi; keyingi qarz to'lovlari o'z sanasi bilan.",
            "Tushum (kassaga kelgan pul) = davrdagi to'lovlar − mijozga qaytarilgan pul. Tushum foyda emas.",
            "Dollarda to'lov paid_usd va currency_rate da alohida saqlanadi; hisob-kitob so'mda.",
        ],
        "data": ["payments", "sales.paid_uzs", "sales.paid_usd", "sales.currency_rate", "expenses (refund)"],
        "questions": ["Bugungi tushum", "Naqd va karta to'lovlar", "To'lov tarixi"],
        "source": "backend/app/services/sales.py, backend/app/routers/finance.py",
    },
    {
        "key": "production", "title": "Ishlab chiqarish", "words": ["ishlab chiqarish", "sex", "topshiriq"],
        "modules": ["production"],
        "mechanism": [
            "Topshiriq holatlari: open (ochiq) → pending_approval (ishchi natijani kiritdi) → done (tasdiqlandi) "
            "yoki rejected (qaytarildi).",
            "Tasdiqlanganda tayyor mahsulot omborga kiradi (production); mahsulotga xomashyo bog'langan bo'lsa "
            "xomashyo sarfi (raw_consumption) yoziladi.",
            "Chiqindi waste_qty da saqlanadi; ishbay haq uchun products.cutting_rate.",
        ],
        "data": ["production_tasks", "stock_movements (production, raw_consumption)"],
        "questions": ["Ishlab chiqarish holati", "Tasdiq kutayotgan topshiriqlar"],
        "source": "backend/app/routers/production.py",
    },
    {
        "key": "finance", "title": "Moliya", "words": ["moliya", "foyda", "daromad"],
        "modules": ["finance", "dashboard"],
        "mechanism": [
            "Savdo = bekor qilinmagan cheklar summasi (to'langan-to'lanmaganidan qat'i nazar).",
            "Yalpi foyda = savdo − sotuv paytidagi tannarx; sof foyda = yalpi foyda − xarajatlar.",
            "Tushum = to'lovlar − qaytarilgan pul; savdo, tushum va foyda uch xil tushuncha.",
            "Formulalar /finance/summary va Asosiy oyna bilan bir xil.",
        ],
        "data": ["sales", "payments", "expenses"],
        "questions": ["Shu oydagi foyda", "Umumiy hisobot", "Kunlik hisobot"],
        "source": "backend/app/routers/finance.py",
    },
    {
        "key": "expenses", "title": "Xarajatlar", "words": ["xarajat", "chiqim", "rasxod"],
        "modules": ["finance"],
        "mechanism": [
            "expenses.type: expense (xarajat), income (boshqa kirim), refund (mijozga qaytarilgan pul).",
            "Xarajat turi (category): salary (oylik maosh), rent (ijara), utilities (kommunal), transport, tax "
            "(soliq), other (boshqa) yoki erkin nom; to'lov usuli bilan saqlanadi.",
            "Sof foydaga faqat type = expense kiradi; refund tushumdan ayiriladi.",
        ],
        "data": ["expenses"],
        "questions": ["Xarajatlar", "Shu oyda nimaga ko'p xarajat qildik?"],
        "source": "backend/app/routers/finance.py, backend/app/services/refunds.py",
    },
    {
        "key": "analytics", "title": "Analitika", "words": ["analitika", "tahlil", "statistika"],
        "modules": ["analytics", "dashboard", "ai"],
        "mechanism": [
            "Asosiy oyna va Moliya bo'limidagi kartalar va grafiklar.",
            "Namuna AI tahlili (services/ai_insights.py): tugayotgan tovar, muddati o'tgan qarz, hisob xatolari, "
            "takroriy yozuvlar, savdo pasayishi, xarajat oshishi — daraja, dalil va tavsiya bilan.",
            "Prognozlar (necha kunga yetadi) oxirgi 30 kunlik sotuvdan va taxminiy.",
        ],
        "data": ["sales", "sale_items", "payments", "expenses", "products"],
        "questions": ["Muammolar bormi?", "Nega savdo kamaydi?", "Qaysi mahsulotlar foydaliroq?"],
        "source": "backend/app/services/ai_insights.py",
    },
    {
        "key": "users", "title": "Xodimlar", "words": ["xodim", "ishchi", "maosh", "davomat"],
        "modules": ["users"],
        "mechanism": [
            "Rollar: master, admin, boshliq, kassir, ishchi, haydovchi, ish_boshqaruvchi, studio.",
            "Maosh: salary va salary_type (oylik, kunlik, soatlik, reys bo'yicha).",
            "Davomat attendance jadvalida (kelish, ketish, ishlangan soat).",
            "Xodim o'chirilmaydi, arxivlanadi (is_archived).",
            "Xodimlar ro'yxatini faqat rahbarlar to'liq ko'radi (routers/users.py ichida tekshiriladi).",
        ],
        "data": ["users", "attendance"],
        "questions": ["Xodimlar", "Bugun kim kelmadi?"],
        "source": "backend/app/routers/users.py, backend/app/routers/attendance.py",
    },
    {
        "key": "settings", "title": "Sozlamalar", "words": ["sozlama", "ruxsat", "zaxira nusxa", "backup"],
        "modules": ["settings"],
        "mechanism": [
            "Umumiy sozlamalar app_settings jadvalida (kalit → qiymat).",
            "Rollar menyusi ruxsatlari /settings/permissions orqali (ma'lum kamchilik: serverda rol tekshiruvi yo'q).",
            "Zaxira nusxa (backup) alohida router orqali.",
            "Namuna AI sozlamalari: javob shakli va ogohlantirishlar (ai_user_prefs, app_settings.ai_alerts).",
        ],
        "data": ["app_settings", "ai_user_prefs"],
        "questions": ["Kassir nimalar qila oladi?", "AI sozlamalari"],
        "source": "backend/app/routers/settings.py, backend/app/routers/backup.py",
    },
]

# Mahsulot bilan bog'liq biznes qoidalari (sonlar emas — sonlar bazadan jonli olinadi)
PRODUCT_RULES: list[str] = [
    "O'lcham bo'yi × eni sm da: 120×60, 60×60, 60×30 (30×60 va 60×30 bir xil o'lcham).",
    "1 dona m2 = bo'yi × eni / 10 000 (masalan 120×60 = 0.72 m2, 60×60 = 0.36 m2).",
    "1 pachka m2 = box_m2 (bo'lmasa pachkadagi dona × 1 dona m2). Masalan 2 ta 120×60 = 1.44 m2.",
    "Dona bilan o'lchanadigan mahsulot (kley, bordyur va h.k.) m2 yoki pachkaga aylantirilmaydi.",
    "Turli birlikdagi miqdorlar (m2, dona, kg) hech qachon qo'shilmaydi.",
    "Sort: products.sort (1, 1.5, 2 ...). Ba'zi yozuvlarda bu maydonda kod yoki rang turadi — u sort hisoblanmaydi.",
    "Tannarx xaridda o'rtacha usulda yangilanadi: (eski qoldiq × eski tannarx + yangi miqdor × xarid narxi) ÷ "
    "yangi qoldiq (routers/stock.py).",
    "Sotuv narxi asosiy birlik uchun; sotuvda narx o'zgartirilsa (oshirilsa) rahbarga xabar boradi.",
]

# Mahsulotsiz yoki domensiz bo'lishi mumkin bo'lgan routerlar (infratuzilma)
INFRA_ROUTERS = ("auth", "maintenance", "public", "notifications")
