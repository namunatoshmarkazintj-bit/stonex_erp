"""5-bosqich: Namuna AI professional agent — yakuniy sinov (10 yo'nalish, 100+ holat).

Har bir holat haqiqiy API orqali (/ai/ask, /ai/actions, /ai/panel ...) tekshiriladi. Raqamlar qo'lda hisoblangan.

Ma'lumotlar:
  A «Granit Qora 60x60»        60×60, m2, 1-sort, 100 000 / 60 000, qoldiq 100
  B «Granit Qora 60x60 2-sort» 60×60, m2, 2-sort,  80 000 / 50 000, qoldiq 50
  C «Krea 044»                120×60, m2, 1-sort, 150 000 / 90 000, qoldiq 80
  D «Kley»                     dona,              50 000 / 25 000, qoldiq 40
  E «Marmar Oq»                60×30, m2, tur Marmar, 200 000 / 120 000, qoldiq 30 (sotilmagan)
  Bugun: S1 Ali A 10 m2 = 1 000 000 naqd; S2 Vali B 5 m2 = 400 000, 100 000 karta, muddati kecha;
         S3 Ali D 4 dona = 200 000 bank. 10 kun oldin: S4 Ali C 3 m2 = 450 000 nasiya.
  Xarajat bugun: ijara 150 000.
  Bugun: savdo 1 600 000 (3 chek), tushum 1 300 000, nasiya 300 000, tannarx 950 000,
         yalpi foyda 650 000, sof foyda 500 000. Umumiy qarz 750 000 (Ali 450 000, Vali 300 000).
"""
import os
import tempfile
import unittest
from datetime import timedelta
from decimal import Decimal

os.environ.setdefault("DATABASE_URL", "sqlite:///" + os.path.join(tempfile.mkdtemp(), "final.db"))
os.environ.setdefault("ADMIN_PASSWORD", "admin-test-123")

from fastapi.testclient import TestClient  # noqa: E402
from sqlalchemy import func, select  # noqa: E402

from app import models as m  # noqa: E402
from app.database import Base, SessionLocal, engine  # noqa: E402
from app.main import app  # noqa: E402
from app.security import hash_password  # noqa: E402
from app.services.namuna_ai import NamunaAI  # noqa: E402

CASES = []  # (yo'nalish, savol) — natijalar hisobotda


def num(v: str) -> Decimal:
    return Decimal(v.replace("so‘m", "").replace("−", "").replace(" ", "").strip())


class FinalAgentTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if engine.dialect.name != "sqlite":
            raise unittest.SkipTest("Faqat vaqtinchalik SQLite bazada")
        Base.metadata.create_all(engine)
        with SessionLocal() as db:
            db.add_all([m.User(username=u, full_name=u, role=r, password_hash=hash_password("p"), is_active=True)
                        for u, r in (("fadmin", "admin"), ("fadmin2", "admin"), ("fkassir", "kassir"))])
            db.commit()
        cls.c = TestClient(app)

        def login(u):
            t = cls.c.post("/auth/login", json={"username": u, "password": "p"}).json()["access_token"]
            return {"Authorization": f"Bearer {t}"}
        cls.h, cls.h2, cls.k = login("fadmin"), login("fadmin2"), login("fkassir")

        def product(name, unit, price, cost, stock, **kw):
            r = cls.c.post("/products", headers=cls.h, json={
                "name": name, "unit": unit, "price": price, "cost_price": cost, "initial_stock": stock,
                "category": kw.pop("category", "Granit"), **kw})
            assert r.status_code == 201, r.text
            return r.json()["id"]
        cls.A = product("Granit Qora 60x60", "m2", 100000, 60000, 100, tile_length=60, tile_width=60,
                        box_pieces=4, box_m2=1.44, dona_m2=0.36, sort="1")
        cls.B = product("Granit Qora 60x60 2-sort", "m2", 80000, 50000, 50, tile_length=60, tile_width=60,
                        box_pieces=4, box_m2=1.44, dona_m2=0.36, sort="2")
        cls.C = product("Krea 044", "m2", 150000, 90000, 80, tile_length=120, tile_width=60,
                        box_pieces=2, box_m2=1.44, dona_m2=0.72, sort="1", category="Kerama granit")
        cls.D = product("Kley", "dona", 50000, 25000, 40, category="Kley")
        cls.E = product("Marmar Oq", "m2", 200000, 120000, 30, tile_length=60, tile_width=30, category="Marmar")
        cls.today = m.get_server_now().date()

        def sale(pid, q, paid, method, customer, note=None):
            body = {"items": [{"product_id": pid, "quantity": q, "unit": "base"}], "paid_amount": paid,
                    "payment_method": method, "note": note, **customer}
            r = cls.c.post("/sales", headers=cls.h, json=body)
            assert r.status_code == 201, r.text
            return r.json()
        ali = {"customer_name": "Ali Testov", "customer_phone": "+998901111111"}
        s1 = sale(cls.A, 10, 1000000, "naqd", ali)
        cls.S1, ali_id = s1["id"], s1["customer"]["id"]
        yesterday = (cls.today - timedelta(days=1)).strftime("%d.%m.%Y")
        cls.S2 = sale(cls.B, 5, 100000, "karta", {"customer_name": "Vali Karimov", "customer_phone": "+998902222222"},
                      f"[Nasiya muddati: {yesterday}]")["id"]
        cls.S3 = sale(cls.D, 4, 200000, "bank", {"customer_id": ali_id})["id"]
        cls.S4 = sale(cls.C, 3, 0, "naqd", {"customer_id": ali_id})["id"]
        with SessionLocal() as db:
            s = db.get(m.Sale, cls.S4)
            s.created_at -= timedelta(days=10)
            db.add(m.Expense(type="expense", category="ijara", amount=Decimal(150000)))
            db.commit()

    # ------------------------------------------------------------ yordamchilar
    def ask(self, q, tool=None, *, conv=None, headers=None, understood=True, cat="?"):
        CASES.append((cat, q))
        r = self.c.post("/ai/ask", headers=headers or self.h, json={"question": q, "conversation_id": conv})
        self.assertEqual(r.status_code, 200, r.text)
        res = r.json()
        if tool is not None:
            self.assertEqual(res["tool"], tool, (q, res["answer"]))
        self.assertEqual(res["understood"], understood, (q, res["answer"]))
        return res

    def rows(self, res):
        return {x["label"]: x for x in res["rows"]}

    def confirm(self, res, headers=None):
        return self.c.post(f"/ai/actions/{res['action']['id']}/confirm", headers=headers or self.h)

    def snapshot(self):
        with SessionLocal() as db:
            return ([(p.id, p.stock, p.price) for p in db.scalars(select(m.Product).order_by(m.Product.id))],
                    [(s.id, s.total, s.paid, s.status) for s in db.scalars(select(m.Sale).order_by(m.Sale.id))],
                    db.scalar(select(func.count(m.Payment.id))), db.scalar(select(func.count(m.Customer.id))))

    # ------------------------------------------------------------ 1. oddiy savol-javob
    def test_01_simple_qa(self):
        c = "1. Oddiy savol-javob"
        self.assertIn("Namuna AI", self.ask("Salom", cat=c)["answer"])
        self.assertIn("Namuna AI", self.ask("yordam", cat=c)["answer"])
        self.ask("Qanday bo'limlar bor?", "explain_program", cat=c)
        self.ask("Ombor bo'limi nima qiladi?", "explain_program", cat=c)
        self.ask("Kassir nimalar qila oladi?", "explain_program", cat=c)
        r = self.ask("Sof foyda qanday hisoblanadi?", cat=c)
        self.assertIn("total_cost", r["answer"])  # formula: savdo − tannarx − xarajatlar
        r = self.ask("ob-havo qanday", understood=False, cat=c)
        self.assertTrue(r["suggestions"])
        self.ask("Assalomu alaykum", cat=c)
        self.ask("Ishlab chiqarish bo'limi nima qiladi?", "explain_program", cat=c)
        r = self.ask("blabla xyz", understood=False, cat=c)
        self.assertIn("tushunmadim", r["answer"])

    # ------------------------------------------------------------ 2. ma'lumot qidirish
    def test_02_search(self):
        c = "2. Ma'lumot qidirish"
        r = self.ask("Ali Testov", "search_customer", cat=c)
        self.assertIn("Ali Testov", r["answer"])
        r = self.ask("Vali Karimovning qarzi", "search_customer", cat=c)
        self.assertIn("300 000", r["answer"])
        r = self.ask("Krea 044 narxi qancha", "get_product", cat=c)
        self.assertIn("150 000", r["answer"])
        r = self.ask("Kley qancha qoldi", "get_product", cat=c)
        self.assertEqual(self.rows(r)["Omborda"]["value"], "36 dona")
        r = self.ask(f"#{self.S1} chek", "get_receipt", cat=c)
        self.assertIn("1 000 000", r["answer"])
        self.ask("Mijozlar ro'yxati", "get_customers", cat=c)
        r = self.ask("Oxirgi mijozlar", "get_recent_customers", cat=c)
        self.assertEqual(len(r["rows"]), 2)
        r = self.ask("60x60 qancha qoldi", "get_warehouse_stock", cat=c)
        self.assertEqual(self.rows(r)["Jami (m2)"]["value"], "135 m2")  # 90 + 45
        r = self.ask("Marmar qancha qoldi", "get_warehouse_stock", cat=c)
        self.assertIn("Marmar Oq", self.rows(r))
        r = self.ask("120x60 qoldiq", "get_warehouse_stock", cat=c)
        self.assertIn("Krea 044", self.rows(r))
        self.ask("maxsulotlar ro'yxati", "get_products", cat=c)  # imlo xatosi
        self.ask("Xodimlar ro'yxati", "get_employees", cat=c)

    # ------------------------------------------------------------ 3. murakkab hisob-kitoblar
    def test_03_calculations(self):
        c = "3. Hisob-kitoblar"
        r = self.rows(self.ask("Bugungi savdo qancha?", "get_sales", cat=c))
        self.assertEqual(num(r["Savdo"]["value"]), Decimal("1600000"))
        self.assertEqual(num(r["O‘rtacha chek"]["value"]), Decimal("533333"))
        r = self.ask("Bugungi tushumni hisobla", "get_cash_in", cat=c)
        self.assertIn("1 300 000", r["answer"])
        r = self.rows(self.ask("Bugungi foyda", "get_profit", cat=c))
        self.assertEqual(num(r["Tannarx"]["value"]), Decimal("950000"))
        self.assertEqual(num(r["Yalpi foyda"]["value"]), Decimal("650000"))
        self.assertEqual(num(r["Sof foyda"]["value"]), Decimal("500000"))
        r = self.rows(self.ask("bugun naqd karta bank to'lovlar", "get_cash_in", cat=c))
        self.assertEqual((num(r["Naqd"]["value"]), num(r["Karta"]["value"]), num(r["Bank"]["value"])),
                         (Decimal("1000000"), Decimal("100000"), Decimal("200000")))
        r = self.ask("Ombordagi mahsulotlar qiymati", "get_warehouse_stock", cat=c)
        # tannarxda: 90×60k + 45×50k + 77×90k + 36×25k + 30×120k = 19 080 000
        self.assertIn("tannarxda 19 080 000 so‘m", r["answer"])
        r = self.rows(self.ask("Bugun qaysi mahsulotdan qancha foyda", "get_product_profit", cat=c))
        self.assertEqual(num(r["1. Granit Qora 60x60"]["value"]), Decimal("400000"))
        r = self.rows(self.ask("Bugungi xarajatlar", "get_expenses", cat=c))
        self.assertEqual(num(next(iter(r.values()))["value"]), Decimal("150000"))
        r = self.rows(self.ask("jami savdo", "get_sales", cat=c))
        self.assertEqual(num(r["Savdo"]["value"]), Decimal("2050000"))  # + S4 450 000
        r = self.ask("Kley qoldig'i necha kunga yetadi", cat=c)
        self.assertTrue(r["understood"])
        r = self.rows(self.ask("Krea 044", "get_product", cat=c))
        self.assertEqual(r["Omborda"]["value"], "77 m2 (≈ 53.47 pachka, 106.94 dona)")

    # ------------------------------------------------------------ 4. ERP sahifalari
    def test_04_navigation(self):
        c = "4. Sahifalarni boshqarish"
        for q, sec in (("Omborni och", "stock"), ("Qarzlar oynasini och", "debts"), ("Kassaga o't", "pos"),
                       ("Moliya bo'limini och", "finance"), ("Mijozlar oynasiga o't", "customers"),
                       ("Xodimlar oynasini och", "users"), ("Ishlab chiqarish bo'limini och", "production"),
                       ("Buyurtmalarni och", "orders"), ("Bosh oynani och", "dashboard"),
                       ("Mahsulotlar bo'limiga o'tkaz", "products")):
            r = self.ask(q, "open_section", cat=c)
            self.assertEqual((r["section"], r["navigate"]), (sec, True), q)

    # ------------------------------------------------------------ 5. savdo va to'lov
    def test_05_sales_payments(self):
        c = "5. Savdo va to'lov"
        before = self.snapshot()
        r = self.ask("Ali Testovga Kley dan 2 dona sot, to'liq naqd", "create_sale", cat=c)
        self.assertEqual(r["action"]["status"], "pending")
        self.assertEqual(self.snapshot(), before)  # tasdiqsiz hech narsa o'zgarmaydi
        # boshqa admin tasdiqlay olmaydi (reja egasi emas)
        self.assertEqual(self.confirm(r, self.h2).status_code, 403)
        out = self.confirm(r)
        self.assertEqual(out.json()["status"], "executed", out.text)
        with SessionLocal() as db:
            self.assertEqual(db.get(m.Product, self.D).stock, Decimal(34))
        self.assertEqual(self.confirm(r).status_code, 409)  # ikki marta bajarilmaydi
        r = self.ask("Kley dan 1000 dona sot", "create_sale", understood=True, cat=c)
        self.assertIsNone(r["action"])  # omborda yetarli emas
        r = self.ask("Vali Karimovdan 100 ming qarz to'lovi qabul qil", "register_payment", cat=c)
        self.assertEqual(self.confirm(r).json()["status"], "executed")
        with SessionLocal() as db:
            s2 = db.get(m.Sale, self.S2)
            self.assertEqual(s2.total - s2.paid, Decimal(200000))
        r = self.ask("Validan 50 mln to'lov qabul qil", "register_payment", cat=c)
        self.assertIsNone(r["action"])  # qarzdan ko'p
        r = self.ask(f"#{self.S3} chekni bekor qil", "cancel_sale", cat=c)
        self.assertIsNone(r["action"])  # sabab so'raladi
        self.assertTrue(r["clarify"])
        r = self.ask(f"#{self.S3} chekni bekor qil, sabab: xato kiritildi", "cancel_sale", cat=c)
        self.assertEqual(r["action"]["kind"], "destructive")
        out = self.c.post(f"/ai/actions/{r['action']['id']}/cancel", headers=self.h).json()
        self.assertEqual(out["status"], "cancelled")
        with SessionLocal() as db:
            self.assertNotEqual(db.get(m.Sale, self.S3).status, "cancelled")
        r = self.ask("Kafel sot", "create_sale", cat=c)
        self.assertIsNone(r["action"])  # noaniq
        r = self.ask("Krea 044 dan 1 kv sot", "create_sale", cat=c)
        self.c.post(f"/ai/actions/{r['action']['id']}/cancel", headers=self.h)
        actions = self.c.get("/ai/actions", headers=self.h).json()
        self.assertTrue({"executed", "cancelled"} <= {a["status"] for a in actions})

    # ------------------------------------------------------------ 6. qarzdorlik
    def test_06_debts(self):
        c = "6. Qarzdorlik tahlili"
        r = self.ask("Kim eng ko'p qarzdor?", "get_customer_debts", cat=c)
        self.assertEqual(r["rows"][0]["label"], "Ali Testov")
        self.assertEqual(num(r["rows"][0]["value"]), Decimal("450000"))
        r = self.ask("Muddati o'tgan qarzlar", "get_overdue_debts", cat=c)
        self.assertIn("1 ta chekning nasiya muddati o‘tgan", r["answer"])
        r = self.rows(self.ask("Qisman to'langan cheklar", "get_partial_payments", cat=c))
        self.assertEqual(r["Cheklar"]["value"], "1 ta")
        r = self.ask("Qarzdorlik bo'yicha qanday muammolar bor?", "analyze_debts", cat=c)
        self.assertIn("Jami qarz", r["answer"])
        self.ask("qrz", "get_customer_debts", cat=c)  # qisqartma
        self.ask("qarizdorlar kim", "get_customer_debts", cat=c)  # imlo xatosi
        self.ask("Nasiyalar", "get_customer_debts", cat=c)
        r = self.ask("Ali Testov to'lov tarixi", "get_payment_history", cat=c)
        self.assertIn("Ali Testov", r["answer"])
        self.ask("Takroriy mijozlar bormi", "find_duplicate_customers", cat=c)
        r = self.ask("Ali Testovning qarzi", "search_customer", cat=c)
        self.assertIn("450 000", r["answer"])

    # ------------------------------------------------------------ 7. ombor nazorati (kontekst bilan)
    def test_07_stock_context(self):
        c = "7. Ombor nazorati"
        conv = "stock-1"
        r = self.ask("Ombordagi 60×60 mahsulotlarni ko'rsat", "get_warehouse_stock", conv=conv, cat=c)
        self.assertEqual({"Granit Qora 60x60", "Granit Qora 60x60 2-sort"} - set(self.rows(r)), set())
        r = self.ask("Endi faqat 1-sortlarini ko'rsat", "get_warehouse_stock", conv=conv, cat=c)
        self.assertTrue(r["context_used"])
        names = set(self.rows(r))
        self.assertIn("Granit Qora 60x60", names)
        self.assertNotIn("Granit Qora 60x60 2-sort", names)
        self.assertNotIn("Krea 044", names)  # 60×60 filtri saqlanadi
        r = self.ask("2-sortichi?", "get_warehouse_stock", conv=conv, cat=c)
        self.assertEqual(set(self.rows(r)) - {"Jami (m2)"}, {"Granit Qora 60x60 2-sort"})
        # boshqa suhbatda kontekst yo'q
        r = self.ask("Endi faqat 1-sortlarini ko'rsat", conv="boshqa", cat=c)
        self.assertFalse(r["context_used"])
        r = self.ask("1-sort mahsulotlar qoldig'i", "get_warehouse_stock", cat=c)
        self.assertEqual(set(self.rows(r)) - {"Jami (m2)"}, {"Granit Qora 60x60", "Krea 044"})
        r = self.ask("Qaysi tovar kam qoldi?", "get_low_stock", cat=c)
        self.assertTrue(r["understood"])
        r = self.ask("Sotilmagan mahsulotlar", "get_unsold_products", cat=c)
        self.assertIn("Marmar Oq", self.rows(r))
        self.ask("Uzoq vaqtdan beri sotilmagan mahsulotlar", "get_stale_products", cat=c)
        r = self.ask("Qaysi mahsulotga ko'proq e'tibor berishimiz kerak?", "get_focus_products", cat=c)
        self.assertIn("Marmar Oq (60×30)", [x["label"] for x in r["rows"]])
        self.ask("omborda nima bor", "get_warehouse_stock", cat=c)
        self.c.post("/ai/context/reset", headers=self.h, params={"conversation_id": conv})
        r = self.ask("Endi faqat 1-sortlarini ko'rsat", conv=conv, cat=c)
        self.assertFalse(r["context_used"])  # yangi suhbat — oldingi filtr unutildi

    # ------------------------------------------------------------ 8. moliyaviy hisobotlar
    def test_08_finance_reports(self):
        c = "8. Moliyaviy hisobotlar"
        self.ask("Umumiy hisobot", "get_finance_summary", cat=c)
        r = self.ask("Kunlik hisobot", "get_daily_report", cat=c)
        labels = [x["label"] for x in r["rows"]]
        self.assertIn("Jami tushum", labels)
        self.assertIn("Sof foyda", labels)
        self.ask("Xarajatlar", "get_expenses", cat=c)
        self.ask("Shu oydagi foyda", "get_profit", cat=c)
        self.ask("Oyma-oy savdo", "get_sales_by_month", cat=c)
        self.ask("Qaytarilgan pullar", "get_refunds", cat=c)
        self.ask("Muammolar bormi?", "get_business_insights", cat=c)
        r = self.ask("Eng ko'p sotilgan mahsulotlar", "get_top_products", cat=c)
        self.assertEqual(r["rows"][0]["label"], "1. Granit Qora 60x60")
        r = self.ask("Qaysi mahsulotlar foydaliroq?", "get_most_profitable", cat=c)
        self.assertIn("Granit Qora 60x60", r["answer"])
        self.ask("Shu oyni o'tgan oy bilan solishtir", "compare_periods", cat=c)
        r = self.c.get("/ai/daily-report", headers=self.h).json()
        figures = r["figures"]
        self.assertEqual(Decimal(figures["revenue"]), Decimal("1700000"))  # 5-testdagi Kley savdosi bilan
        self.assertNotEqual(figures["cash"], figures["net"])  # tushum ≠ foyda

    # ------------------------------------------------------------ 9. ko'p bosqichli buyruqlar
    def test_09_multi_step(self):
        c = "9. Ko'p bosqichli buyruqlar"
        r = self.ask("Bugungi savdoni ko‘rsatib, qarzi bor mijozlarni ham chiqar", cat=c)
        self.assertEqual(r["tool"], "get_sales,get_customer_debts")
        self.assertIn("1 700 000", r["answer"])  # 5-testdagi Kley savdosi qo'shilgan
        self.assertIn("650 000", r["answer"])  # Vali 100 ming to'lagan
        r = self.ask("Bugungi savdo va xarajatlar", cat=c)
        self.assertEqual(r["tool"], "get_sales,get_expenses")
        self.assertIn("150 000", r["answer"])  # xarajatlar ham «bugun» bo'yicha
        r = self.ask("Omborni ko'rsat, keyin kam qolganlarini chiqar", cat=c)
        self.assertEqual(r["tool"], "get_warehouse_stock,get_low_stock")
        r = self.ask("Foyda hamda qarzdorlar", cat=c)
        self.assertEqual(r["tool"], "get_profit,get_customer_debts")
        r = self.ask("Kley qoldig'i va Krea 044 narxi", cat=c)
        self.assertEqual(r["tool"], "get_product,get_product")
        r = self.ask("Bugungi savdo, tushum va muddati o'tgan qarzlar", cat=c)
        self.assertEqual(r["tool"], "get_sales,get_cash_in,get_overdue_debts")
        r = self.ask("bugun naqd va karta to'lovlar", "get_cash_in", cat=c)  # bitta mavzu — bo'linmaydi
        conv = "multi-1"
        self.ask("Shu oy savdo", "get_sales", conv=conv, cat=c)
        r = self.ask("O'tgan oychi?", "get_sales", conv=conv, cat=c)
        self.assertTrue(r["context_used"])
        r = self.ask("bgn svdo", "get_sales", cat=c)  # qisqartmalar
        self.assertIn("1 700 000", r["answer"])
        r = self.ask("Ombordagi mahsulotlarni ko'rsatib, moliya oynasini och", cat=c)
        self.assertEqual((r["section"], r["navigate"]), ("finance", True))

    # ------------------------------------------------------------ 10. xavfsizlik va ruxsatlar
    def test_10_security(self):
        c = "10. Xavfsizlik"
        CASES.append((c, "kassir /ai/ask"))
        self.assertEqual(self.c.post("/ai/ask", headers=self.k, json={"question": "savdo"}).status_code, 403)
        for path in ("/ai/panel", "/ai/settings", "/ai/learning", "/ai/insights", "/ai/log"):
            CASES.append((c, f"kassir GET {path}"))
            self.assertEqual(self.c.get(path, headers=self.k).status_code, 403, path)
        with SessionLocal() as db:
            kassir = db.scalar(select(m.User).where(m.User.username == "fkassir"))
            CASES.append((c, "kassir: xodimlar maoshi (dvigatel)"))
            out = NamunaAI(db, user=kassir).ask("Xodimlar maoshi")
            self.assertEqual(out["tool"], "permission_denied")
            CASES.append((c, "kassir: bugungi savdo (dvigatel)"))
            out = NamunaAI(db, user=kassir).ask("Bugungi savdo")
            self.assertEqual(out["tool"], "get_sales")  # kassirga savdolar ochiq
        self.ask("Krea 044 ni o'chir", "refused_delete", cat=c)
        before = self.snapshot()
        for q in ("Umumiy hisobot", "Muammolar bormi?", "Kunlik hisobot", "Bugungi savdoni ko'rsatib, qarzlarni ham chiqar"):
            self.ask(q, cat=c)
        self.assertEqual(self.snapshot(), before)  # savollar bazani o'zgartirmaydi
        CASES.append((c, "ai_alert yozish taqiqlangan"))
        self.assertEqual(self.c.post("/notifications", headers=self.k,
                                     json={"title": "x", "message": "y", "kind": "ai_alert"}).status_code, 400)

    # ------------------------------------------------------------ 11. nazorat ostida o'rganish
    def test_11_learning(self):
        c = "11. O'rganish"
        r = self.ask("ahvollar qalay", understood=False, cat=c)
        r2 = self.ask("Bugungi tushum", "get_cash_in", cat=c)
        pending = self.c.get("/ai/learning", headers=self.h, params={"status": "pending"}).json()
        auto = [x for x in pending if x["phrase"] == "ahvollar qalay"]
        self.assertEqual(len(auto), 1)  # avtomatik taklif — lekin hali ishlatilmaydi
        r = self.ask("ahvollar qalay", understood=False, cat=c)
        # Amalga bog'lab bo'lmaydi
        bad = self.c.post("/ai/learning", headers=self.h, json={"phrase": "tez sot", "meaning": "Kley dan 1 dona sot"}).json()
        self.assertEqual(self.c.post(f"/ai/learning/{bad['id']}/approve", headers=self.h).status_code, 400)
        CASES.append((c, "amalga bog'langan ibora rad etildi"))
        # Tasdiqlangach ishlatiladi
        ok = self.c.post(f"/ai/learning/{auto[0]['id']}/approve", headers=self.h)
        self.assertEqual(ok.status_code, 200, ok.text)
        r = self.ask("ahvollar qalay", "get_cash_in", cat=c)
        self.assertIn("Bugun", r["answer"])
        self.assertEqual(self.c.post(f"/ai/learning/{auto[0]['id']}/approve", headers=self.h).status_code, 409)
        rej = self.c.post("/ai/learning", headers=self.h, json={"phrase": "nima gaplar", "meaning": "Bugungi tushum"}).json()
        self.assertEqual(self.c.post(f"/ai/learning/{rej['id']}/reject", headers=self.h).json()["status"], "rejected")
        self.ask("nima gaplar", understood=False, cat=c)  # rad etilgan ibora ishlatilmaydi
        # Fikr-mulohaza: «aslida shuni so'ragandim» — faqat taklif
        log_id = self.ask("zxc qwe", understood=False, cat=c)["log_id"]
        self.c.post(f"/ai/log/{log_id}/feedback", headers=self.h,
                    json={"wrong": True, "comment": "tushunmadi", "correct_question": "Ombor qoldig'i"})
        pend = [x["phrase"] for x in self.c.get("/ai/learning", headers=self.h, params={"status": "pending"}).json()]
        self.assertIn("zxc qwe", pend)

    # ------------------------------------------------------------ 12. panel, sozlamalar, foydalanuvchiga moslashish
    def test_12_panel_and_settings(self):
        c = "12. Panel va sozlamalar"
        r = self.ask("Eng ko'p sotilgan mahsulotlar", "get_top_products", cat=c)
        self.c.post(f"/ai/log/{r['log_id']}/feedback", headers=self.h, json={"wrong": False, "rating": 1})
        p = self.c.get("/ai/panel", headers=self.h).json()
        self.assertGreater(p["activity"]["questions"], 0)
        self.assertGreaterEqual(p["ratings"]["good"], 1)
        self.assertIsNotNone(p["speed"]["avg_ms"])
        self.assertIn("get_top_products", [t["tool"] for t in p["tools"]])
        self.assertEqual(p["tokens"]["used"], 0)
        self.assertGreater(p["knowledge"]["stats"]["api"], 100)
        CASES.append((c, "panel statistikasi"))
        s = self.c.put("/ai/settings", headers=self.h, json={"answer_style": "short"}).json()
        self.assertEqual(s["answer_style"], "short")
        r = self.ask("Mijozlar ro'yxati", cat=c)
        self.assertLessEqual(len(r["rows"]), 6)
        self.c.put("/ai/settings", headers=self.h, json={"answer_style": "normal"})
        self.assertEqual(self.c.put("/ai/settings", headers=self.h, json={"answer_style": "zo'r"}).status_code, 400)
        CASES.append((c, "noto'g'ri sozlama rad etildi"))
        # Ogohlantirishlarni o'chirgan rahbar ularni ko'rmaydi
        with SessionLocal() as db:
            db.add(m.Notification(title="Namuna AI: test", message="x", kind="ai_alert"))
            db.commit()
        self.c.put("/ai/settings", headers=self.h2, json={"alerts_enabled": False})
        n2 = self.c.get("/notifications", headers=self.h2, params={"limit": 100}).json()
        self.assertFalse(any(n["kind"] == "ai_alert" for n in n2))
        n1 = self.c.get("/notifications", headers=self.h, params={"limit": 100}).json()
        self.assertTrue(any(n["kind"] == "ai_alert" for n in n1))
        CASES.append((c, "ogohlantirish sozlamasi"))
        # Shaxsiy takliflar: tushunilmagan savolda foydalanuvchining tez-tez savollari birinchi
        r = self.ask("qwerty", understood=False, cat=c)
        self.assertIn(r["suggestions"][0], {x[1] for x in CASES} | {"Eng ko'p sotilgan mahsulotlar"})

    @classmethod
    def tearDownClass(cls):
        by = {}
        for cat, _ in CASES:
            by[cat] = by.get(cat, 0) + 1
        print("\nYakuniy sinov holatlari:")
        for cat in sorted(by, key=lambda x: int(x.split(".")[0])):
            print(f"  {cat}: {by[cat]}")
        print(f"  JAMI: {len(CASES)}")

    def test_99_enough_cases(self):
        # Testlar alifbo tartibida ishlaydi: bu oxirida — kamida 100 holat
        self.assertGreaterEqual(len(CASES), 100, len(CASES))


if __name__ == "__main__":
    unittest.main()
