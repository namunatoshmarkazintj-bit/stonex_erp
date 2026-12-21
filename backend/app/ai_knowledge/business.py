"""Biznes bilimlari: tushunchalar → haqiqiy jadval/ustunlar, birlik qoidalari va ko'rsatkich formulalari.

Hammasi koddan tekshirilgan (manba ko'rsatilgan). Namuna AI hisob-kitoblari shu formulalarga
mos (backend/app/services/namuna_ai.py) va tests/test_ai_business.py bilan tekshiriladi.
"""

# So'ralgan tushuncha → bazadagi haqiqiy joyi. «Jadval yo'q» bo'lsa — qanday hisoblanadi.
DATA_DICTIONARY: list[dict] = [
    {"concept": "Products (mahsulotlar)", "real": "products",
     "detail": "name, category, sku/qr_code, unit (asosiy birlik: m2, dona, kg, metr, m), tile_length × tile_width "
               "(sm), thickness, box_pieces (pachkadagi dona), box_m2 (pachka m2), dona_m2 (1 dona m2), price "
               "(asosiy birlik narxi), cost_price (o'rtacha tannarx), sort, has_sorts, price_sort1/1_5/2, stock, "
               "min_stock, is_active, deleted_at", "source": "backend/app/models.py (Product)"},
    {"concept": "Warehouse (ombor)", "real": "alohida jadval YO'Q: products.stock + stock_movements",
     "detail": "Qoldiq products.stock da; har o'zgarish stock_movements: kind = opening, purchase, sale, production, "
               "raw_consumption, return, adjustment; qty_delta asosiy birlikda (+kirim/−chiqim)",
     "source": "backend/app/models.py (StockMovement, MV_*), backend/app/services/stock.py"},
    {"concept": "Sales (savdo)", "real": "sales + sale_items",
     "detail": "sales: total, total_cost, paid, status (completed | order | cancelled | partially_returned | "
               "returned), note, created_at, customer_id, cashier_id, currency_rate, paid_uzs, paid_usd. "
               "sale_items: product_id, product_name, quantity (asosiy birlikda), unit_price, unit_cost "
               "(sotuv paytidagi tannarx), line_total", "source": "backend/app/models.py (Sale, SaleItem)"},
    {"concept": "Customers (mijozlar)", "real": "customers",
     "detail": "name, phone, passport, photo_url, created_at. Ism va telefon noyob emas — takroriy yozuvlar "
               "bo'lishi mumkin", "source": "backend/app/models.py (Customer)"},
    {"concept": "Payments (to'lovlar)", "real": "payments (mijozdan) + purchase_payments (ta'minotchiga)",
     "detail": "payments: sale_id, amount, method (naqd | karta | bank; eski yozuvlarda cash/card), created_at "
               "(dastlabki to'lov chek sanasida). purchase_payments: movement_id, amount, method",
     "source": "backend/app/models.py (Payment, PurchasePayment)"},
    {"concept": "Debts (qarzlar)", "real": "alohida jadval YO'Q: sales dan hisoblanadi",
     "detail": "Mijoz qarzi = sales.total − sales.paid (paid < total, status ≠ cancelled). Nasiya muddati chek "
               "izohida «[Nasiya muddati: dd.mm.yyyy]». Ta'minotchiga qarz = xarid summasi − to'langani",
     "source": "backend/app/routers/sales.py (/sales/debts), app/lib/ui/pos_screen.dart, routers/stock.py"},
    {"concept": "Production (ishlab chiqarish)", "real": "production_tasks",
     "detail": "product_id, assigned_to, planned_qty, produced_qty, waste_qty, status (open | pending_approval | "
               "done | rejected), cut_length/cut_width/cut_pieces, order_id", "source": "backend/app/models.py"},
    {"concept": "Expenses (xarajatlar)", "real": "expenses",
     "detail": "type: expense (xarajat) | income (qo'shimcha kirim) | refund (mijozga qaytarilgan pul); category, "
               "amount, payment_method, created_at", "source": "backend/app/models.py (Expense)"},
    {"concept": "Employees (xodimlar)", "real": "users + attendance",
     "detail": "users: full_name, role, salary, salary_type (monthly | daily | hourly | trip), is_active, "
               "is_archived. attendance: date, check_in, check_out, worked_hours, status",
     "source": "backend/app/models.py (User, Attendance)"},
    {"concept": "Finance (moliya)", "real": "alohida jadval YO'Q: sales, payments, expenses dan hisoblanadi",
     "detail": "Formulalar pastdagi «Ko'rsatkichlar» ro'yxatida", "source": "backend/app/routers/finance.py"},
]

UNIT_RULES: list[str] = [
    "Har mahsulotning bitta ASOSIY birligi bor (products.unit). Narx, tannarx, qoldiq, sale_items.quantity va "
    "stock_movements.qty_delta — hammasi shu birlikda.",
    "Pachka faqat sotishda m2 ga aylantiriladi: m2 = pachka × box_m2 (box_m2 bo'lmasa box_pieces × bo'yi × eni; "
    "u ham bo'lmasa 1.44). Dona: m2 = dona × dona_m2 (backend/app/services/sales.py to_base_qty, units.py).",
    "Javobda m2 qoldiq pachka va donaga AYLANTIRIB ko'rsatiladi, lekin turli birlikdagi (m2, dona, kg) miqdorlar "
    "hech qachon bir-biriga qo'shilmaydi.",
    "O'lcham bo'yi × eni sm da (tile_length × tile_width); 30×60 va 60×30 bir xil o'lcham deb olinadi.",
    "Pul hamma joyda so'mda (sales.total); dollar to'lovlar paid_usd va currency_rate da alohida saqlanadi.",
]

METRICS: list[dict] = [
    {"key": "revenue", "title": "Savdo (daromad)", "words": ["savdo", "daromad"],
     "formula": "Σ sales.total, status ≠ cancelled, created_at davr ichida"},
    {"key": "paid_part", "title": "To'langan (shu davr cheklaridan)", "words": ["tolangan"],
     "formula": "Σ min(sales.paid, sales.total) — Asosiy oynadagi «Kassaga tushgan pul» bilan bir xil"},
    {"key": "debt_part", "title": "Nasiyaga qolgan", "words": ["nasiya", "qarz"],
     "formula": "Σ (sales.total − sales.paid), paid < total, status ≠ cancelled"},
    {"key": "cash_in", "title": "Kassaga jami tushgan (tushum)", "words": ["tushum", "kassa"],
     "formula": "Σ payments.amount (davrda) − Σ expenses.amount (type = refund) — Moliya bilan bir xil"},
    {"key": "net_profit", "title": "Sof foyda", "words": ["sof foyda", "foyda"],
     "formula": "savdo − Σ sales.total_cost − Σ expenses (type = expense)"},
    {"key": "product_profit", "title": "Mahsulot bo'yicha foyda", "words": ["mahsulot foydasi"],
     "formula": "Σ sale_items.line_total − Σ quantity × unit_cost (sotuv paytidagi tannarx); xarajatlar ayirilmaydi"},
    {"key": "stock_value", "title": "Ombordagi mahsulot qiymati", "words": ["ombor qiymati"],
     "formula": "Σ stock × cost_price (tannarxda) va Σ stock × price (sotuv narxida); xizmatlar va qoldig'i "
                "0 dan kichiklar hisobga olinmaydi"},
    {"key": "low_stock", "title": "Kam qolgan", "words": ["kam qolgan"],
     "formula": "stock ≤ min_stock (min_stock yo'q bo'lsa 15)"},
    {"key": "overdue", "title": "Muddati o'tgan nasiya", "words": ["muddati otgan"],
     "formula": "qarzi bor chek va izohidagi «Nasiya muddati» bugundan oldin"},
    {"key": "stale", "title": "Uzoq sotilmagan", "words": ["uzoq sotilmagan"],
     "formula": "omborda bor (stock > 0) mahsulotning oxirgi bekor qilinmagan sotuv sanasi; hech sotilmaganlar birinchi"},
    {"key": "gross_profit", "title": "Yalpi foyda", "words": ["yalpi foyda"],
     "formula": "savdo − Σ sales.total_cost (sotuv paytidagi tannarx); xarajatlar ayirilmaydi"},
    {"key": "daily_report", "title": "Kunlik hisobot", "words": ["kunlik hisobot", "kundalik hisobot"],
     "formula": "Savdo, tushum, yalpi va sof foyda — yuqoridagi formulalar bilan bitta kun uchun; yangi mijozlar = "
                "customers.created_at shu kuni; qarz, ombor — hisobot paytidagi holat; ishlab chiqarish = shu kuni "
                "tasdiqlangan (done) topshiriqlar. Tushum ≠ foyda: tushum kassaga kelgan pul, foyda savdodan tannarx "
                "va xarajat ayirilgani"},
    {"key": "days_left", "title": "Qoldiq necha kunga yetadi (taxminiy)", "words": ["necha kunga yetadi"],
     "formula": "stock ÷ (oxirgi 30 kunda sotilgan miqdor ÷ 30); sotuv bo'lmasa prognoz qilinmaydi"},
    {"key": "sales_drop", "title": "Savdo pasayishi", "words": ["savdo kamaydi"],
     "formula": "oxirgi 7 kun vs oldingi 7 kun (kamida 3 chek), shu oyning N kuni vs o'tgan oyning N kuni "
                "(kamida 5 chek); −20% ogohlantirish, −40% jiddiy"},
    {"key": "expense_spike", "title": "Xarajat keskin oshishi", "words": ["xarajat oshdi"],
     "formula": "tur bo'yicha oxirgi 30 kun vs oldingi 30 kun: +50% va kamida 100 000 so'm — ogohlantirish, +100% — jiddiy"},
    {"key": "week", "title": "Haftalik", "words": ["haftalik"],
     "formula": "«haftalik» = oxirgi 7 kun (Asosiy oyna kabi); «shu hafta» = dushanbadan bugungacha"},
]
