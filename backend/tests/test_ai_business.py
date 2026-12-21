"""2-bosqich: Namuna AI biznes hisob-kitoblari — qo'lda hisoblangan aniq raqamlar bilan tekshiriladi.

Ma'lumotlar haqiqiy API orqali kiritiladi (savdo, to'lov, bekor qilish), shuning uchun hisob dastur
qanday yozsa, aynan shunday tekshiriladi.

Mahsulotlar (narx / tannarx so'm, asosiy birlik bo'yicha):
  A «Krea 044»      120×60, m2, pachka 1.44 m2, dona 0.72 m2, 100 000 / 70 000, qoldiq 100
  B «Kafel 6060»    60×60,  m2, pachka 1.44 m2, dona 0.36 m2,  80 000 / 50 000, qoldiq 14.4 (kam)
  C «Bordyur 3060»  60×30 deb yozilgan, m2, pachka 1.08, dona 0.18, 60 000 / 40 000, qoldiq 50
  D «Kley»          dona,                                     50 000 / 30 000, qoldiq 40
  E «Eski plita»    60×60, m2, 80 000 / 50 000, qoldiq 20 (hech sotilmagan)
Bugungi savdolar:
  S1 Ali: A 10 m2 = 1 000 000, naqd to'liq
  S2 Vali: A 5 m2 + D 2 dona = 600 000, karta 200 000, nasiya muddati KECHA (muddati o'tgan 400 000)
  S3 vali (o'sha telefon, takroriy yozuv): C 6 m2 = 360 000, to'lanmagan, muddati 3 kundan keyin
  S4 Ali: B 2 pachka = 2.88 m2 = 230 400, bank to'liq
  S5 Ali: A 3 m2 = 300 000 nasiya → BEKOR qilingan
10 kun oldin: S6 Ali: A 2 m2 = 200 000 nasiya, bugun 200 000 naqd to'landi
"""
import os
import tempfile
import unittest
from datetime import timedelta
from decimal import Decimal

os.environ.setdefault("DATABASE_URL", "sqlite:///" + os.path.join(tempfile.mkdtemp(), "business.db"))
os.environ.setdefault("ADMIN_PASSWORD", "admin-test-123")

from fastapi.testclient import TestClient  # noqa: E402

from app import models as m  # noqa: E402
from app.database import Base, SessionLocal, engine  # noqa: E402
from app.main import app  # noqa: E402
from app.security import hash_password  # noqa: E402
from app.services.namuna_ai import NamunaAI, som  # noqa: E402


def num(v: str) -> Decimal:
    return Decimal(v.replace("so‘m", "").replace("−", "").replace(" ", "").strip())


class BusinessIntelligenceTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if engine.dialect.name != "sqlite":
            raise unittest.SkipTest("Faqat vaqtinchalik SQLite bazada")
        Base.metadata.create_all(engine)
        with SessionLocal() as db:
            db.add(m.User(username="biadmin", full_name="biadmin", role="admin",
                          password_hash=hash_password("p"), is_active=True))
            db.commit()
        cls.c = TestClient(app)
        t = cls.c.post("/auth/login", json={"username": "biadmin", "password": "p"}).json()["access_token"]
        cls.h = {"Authorization": f"Bearer {t}"}

        def product(name, unit, price, cost, stock, **kw):
            r = cls.c.post("/products", headers=cls.h, json={
                "name": name, "unit": unit, "price": price, "cost_price": cost, "initial_stock": stock,
                "category": "Kafel", **kw})
            assert r.status_code == 201, r.text
            return r.json()["id"]
        cls.A = product("Krea 044", "m2", 100000, 70000, 100, tile_length=120, tile_width=60,
                        box_pieces=2, box_m2=1.44, dona_m2=0.72)
        cls.B = product("Kafel 6060", "m2", 80000, 50000, 14.4, tile_length=60, tile_width=60,
                        box_pieces=4, box_m2=1.44, dona_m2=0.36)
        cls.C = product("Bordyur 3060", "m2", 60000, 40000, 50, tile_length=60, tile_width=30,
                        box_pieces=6, box_m2=1.08, dona_m2=0.18)
        cls.D = product("Kley", "dona", 50000, 30000, 40)
        cls.E = product("Eski plita", "m2", 80000, 50000, 20, tile_length=60, tile_width=60)
        product("Razmer kesish", "m2", 10000, 0, 0)

        today = m.get_server_now().date()
        cls.today = today

        def sale(items, paid, method="naqd", customer=None, note=None):
            body = {"items": [{"product_id": p, "quantity": q, "unit": u} for p, q, u in items],
                    "paid_amount": paid, "payment_method": method, "note": note}
            body.update(customer)
            r = cls.c.post("/sales", headers=cls.h, json=body)
            assert r.status_code == 201, r.text
            return r.json()["id"]
        ali = {"customer_name": "Ali Testov", "customer_phone": "+998901111111"}
        vali = {"customer_name": "Vali Karimov", "customer_phone": "+998902222222"}
        due = lambda d: f"[Nasiya muddati: {d.strftime('%d.%m.%Y')}]"  # noqa: E731
        cls.S1 = sale([(cls.A, 10, "base")], 1000000, "naqd", ali)
        cls.S2 = sale([(cls.A, 5, "base"), (cls.D, 2, "base")], 200000, "karta", vali,
                      due(today - timedelta(days=1)))
        with SessionLocal() as db:  # bir mijozning takroriy yozuvi (telefon boshqacha yozilgan)
            dup = m.Customer(name="vali", phone="+998 90 222 22 22")
            db.add(dup)
            db.commit()
            cls.dup_id = dup.id
        cls.S3 = sale([(cls.C, 6, "base")], 0, "naqd", {"customer_id": cls.dup_id},
                      due(today + timedelta(days=3)))
        cls.S4 = sale([(cls.B, 2, "pachka")], 230400, "bank", ali)
        cls.S5 = sale([(cls.A, 3, "base")], 0, "naqd", ali)
        assert cls.c.post(f"/sales/{cls.S5}/cancel", headers=cls.h, json={"reason": "xato"}).status_code == 200
        cls.S6 = sale([(cls.A, 2, "base")], 0, "naqd", ali)
        with SessionLocal() as db:
            db.get(m.Sale, cls.S6).created_at = m.get_server_now() - timedelta(days=10)
            db.commit()
        assert cls.c.post(f"/sales/{cls.S6}/payments", headers=cls.h,
                          json={"amount": 200000, "method": "naqd"}).status_code == 200

    def ask(self, q):
        with SessionLocal() as db:
            return NamunaAI(db).ask(q)

    def rows(self, q):
        return {r["label"]: r for r in self.ask(q)["rows"]}

    # 3. Savdo va qarzdorlik
    def test_today_sales_paid_debt_old_collections(self):
        r = self.rows("bugungi hisobot")
        self.assertEqual(num(r["Savdo"]["value"]), Decimal("2190400"))
        self.assertEqual(r["Savdo"]["note"], "4 ta chek")  # bekor qilingan S5 kirmaydi
        self.assertEqual(num(r["To‘langan (shu cheklardan)"]["value"]), Decimal("1430400"))
        self.assertEqual(num(r["Nasiyaga qolgan"]["value"]), Decimal("760000"))
        self.assertEqual(num(r["Eski qarzlardan undirildi"]["value"]), Decimal("200000"))
        self.assertEqual(num(r["Kassaga jami tushgan"]["value"]), Decimal("1630400"))
        f = self.c.get("/finance/summary", headers=self.h,
                       params={"date_from": self.today.isoformat(), "date_to": self.today.isoformat()}).json()
        self.assertEqual(r["Kassaga jami tushgan"]["value"], som(f["cash_collected"]))

    def test_weekly_monthly(self):
        r = self.rows("haftalik savdo")  # oxirgi 7 kun: 10 kun oldingi S6 kirmaydi
        self.assertEqual(num(r["Savdo"]["value"]), Decimal("2190400"))
        self.assertEqual(self.ask("haftalik savdo")["answer"][:11], "Oxirgi 7 ku")
        r = self.rows("jami savdo")
        self.assertEqual(num(r["Savdo"]["value"]), Decimal("2390400"))

    def test_cash_card_bank(self):
        r = self.rows("bugun naqd va karta to'lovlar")
        self.assertEqual(num(r["Naqd"]["value"]), Decimal("1200000"))
        self.assertEqual(num(r["Karta"]["value"]), Decimal("200000"))
        self.assertEqual(num(r["Bank"]["value"]), Decimal("230400"))
        self.assertIn("1 630 400", self.ask("bugungi umumiy tushum qancha")["answer"])

    def test_partial_overdue_history(self):
        res = self.ask("qisman to'langan cheklar")
        r = {x["label"]: x for x in res["rows"]}
        self.assertEqual(r["Cheklar"]["value"], "1 ta")
        self.assertEqual(num(r["To‘langan qismi"]["value"]), Decimal("200000"))
        self.assertEqual(num(r["Qolgan qarz"]["value"]), Decimal("400000"))

        res = self.ask("muddati o'tgan qarzlar")
        self.assertIn("1 ta chekning nasiya muddati o‘tgan, jami 400 000 so‘m", res["answer"])
        r = {x["label"]: x for x in res["rows"]}
        self.assertEqual(r["Muddati 7 kun ichida"]["value"], "1 ta chek")
        self.assertEqual(r["Muddati belgilanmagan nasiyalar"]["value"], "0 ta chek")
        self.assertIn("1 kun o‘tdi", res["rows"][0]["note"])

        res = self.ask("bugungi to'lovlar tarixi")
        self.assertIn("4 ta to‘lov, jami 1 630 400 so‘m", res["answer"])
        res = self.ask("Ali Testov to'lov tarixi")
        self.assertIn("Ali Testov", res["answer"])
        self.assertIn("3 ta to‘lov, jami 1 430 400 so‘m", res["answer"])

    def test_debts_and_duplicates(self):
        res = self.ask("kimning qarzi eng katta")
        self.assertEqual(res["rows"][0]["label"], "Vali Karimov")
        self.assertEqual(num(res["rows"][0]["value"]), Decimal("400000"))
        self.assertIn("760 000", res["answer"])
        self.assertIn("Diqqat", [x["label"] for x in res["rows"]])
        res = self.ask("takroriy mijozlar")
        self.assertIn("1 ta guruhda", res["answer"])
        self.assertIn("jami qarz 760 000 so‘m", res["rows"][0]["note"])

    # 2. Mahsulotlar, o'lchamlar va birliklar
    def test_sizes_and_units(self):
        res = self.ask("120x60 qancha qoldi")
        r = {x["label"]: x for x in res["rows"]}
        self.assertEqual(r["Jami (m2)"]["value"], "83 m2")
        self.assertEqual(r["Krea 044"]["value"], "83 m2 (≈ 57.64 pachka, 115.28 dona)")
        self.assertNotIn("Kafel 6060", r)
        res = self.ask("30×60 qancha qoldi")  # bazada 60×30 deb yozilgan
        self.assertEqual({x["label"] for x in res["rows"]}, {"Jami (m2)", "Bordyur 3060"})
        r = self.rows("60 ga 60 qancha qoldi")
        self.assertEqual(r["Jami (m2)"]["value"], "31.52 m2")
        self.assertEqual(r["Kafel 6060"]["value"], "11.52 m2 (≈ 8 pachka, 32 dona)")
        r = self.rows("Kley qancha qoldi")
        self.assertEqual(r["Omborda"]["value"], "38 dona")  # dona mahsulot m2 ga aylantirilmaydi

    def test_stock_low_value_stale(self):
        res = self.ask("ombordagi mahsulotlar qiymati")
        self.assertIn("tannarxda 10 286 000 so‘m, sotuv narxida 15 361 600 so‘m", res["answer"])
        names = [x["label"] for x in self.ask("qaysi tovar kam qoldi")["rows"]]
        self.assertIn("Kafel 6060", names)
        self.assertNotIn("Krea 044", names)
        res = self.ask("qaysi mahsulot uzoq vaqtdan beri sotilmagan")
        self.assertIn("1 tasi hech sotilmagan", res["answer"])
        self.assertEqual(res["rows"][0]["label"], "Eski plita")
        self.assertEqual(res["rows"][0]["note"], "hech sotilmagan")

    # 4. Biznes tahlil
    def test_top_and_profit_by_product(self):
        res = self.ask("bugun eng ko'p sotilgan mahsulot")
        self.assertIn("Krea 044, 1 500 000 so‘m", res["answer"])
        self.assertEqual(res["rows"][0]["note"], "15 m2 (≈ 10.42 pachka, 20.83 dona)")
        res = self.ask("bugun qaysi mahsulotdan qancha foyda")
        got = [(x["label"], num(x["value"])) for x in res["rows"]]
        self.assertEqual(got, [("1. Krea 044", Decimal("450000")), ("2. Bordyur 3060", Decimal("120000")),
                               ("3. Kafel 6060", Decimal("86400")), ("4. Kley", Decimal("40000"))])
        self.assertIn("jami foyda 696 400 so‘m", res["answer"])
        # Butun davr: 10 kun oldingi S6 (2 m2 × 30 000) qo'shiladi
        r = self.rows("Krea 044 foydasi")
        self.assertEqual(num(r["Foyda (dastur ishga tushganidan beri)"]["value"]), Decimal("510000"))

    def test_not_found_is_said(self):
        self.assertIn("qolmagan", self.ask("90x90 qancha qoldi")["answer"])
        self.assertIn("topilmadi", self.ask("chek 999999")["answer"])
        self.assertFalse(self.ask("ob-havo qanday")["understood"])

    def test_formulas_are_explained(self):
        self.assertIn("min(sales.paid", self.ask("to'langan qanday hisoblanadi")["answer"])
        self.assertIn("unit_cost", self.ask("mahsulot foydasi qanday hisoblanadi")["answer"])


if __name__ == "__main__":
    unittest.main()
