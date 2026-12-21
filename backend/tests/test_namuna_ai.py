"""Namuna AI: savollarni tushunishi, raqamlari Moliya bilan mosligi va faqat adminga ochiqligi."""
import os
import tempfile
import unittest
from datetime import date, datetime, timedelta

os.environ.setdefault("DATABASE_URL", "sqlite:///" + os.path.join(tempfile.mkdtemp(), "ai.db"))
os.environ.setdefault("ADMIN_PASSWORD", "admin-test-123")

from fastapi.testclient import TestClient  # noqa: E402

from app import models as m  # noqa: E402
from app.database import Base, SessionLocal, engine  # noqa: E402
from app.main import app  # noqa: E402
from app.security import hash_password  # noqa: E402
from app.services.namuna_ai import NamunaAI, normalize, parse_period, som  # noqa: E402


class PeriodTest(unittest.TestCase):
    def p(self, text):
        r = parse_period(normalize(text), date(2026, 12, 21))  # dushanba
        return r.start, r.end

    def test_periods(self):
        d = date
        cases = {
            "bugungi savdo": (d(2026, 12, 21), d(2026, 12, 21)),
            "kecha qancha sotdik": (d(2026, 12, 20), d(2026, 12, 20)),
            "o‘tgan hafta": (d(2026, 12, 14), d(2026, 12, 20)),
            "shu oydagi foyda": (d(2026, 12, 1), d(2026, 12, 21)),
            "O'tgan oychi?": (d(2026, 11, 1), d(2026, 11, 30)),
            "ўтган ой савдоси": (d(2026, 11, 1), d(2026, 11, 30)),
            "oxirgi 7 kun": (d(2026, 12, 15), d(2026, 12, 21)),
            "noyabrdagi savdo": (d(2026, 11, 1), d(2026, 11, 30)),
            "15-dekabr savdosi": (d(2026, 12, 15), d(2026, 12, 15)),
            "01.12.2026 dan 10.12.2026 gacha": (d(2026, 12, 1), d(2026, 12, 10)),
            "2025 yil": (d(2025, 1, 1), d(2025, 12, 31)),
            "jami savdo": (None, None),
            "necha marta sotildi": (None, None),
        }
        for text, want in cases.items():
            self.assertEqual(self.p(text), want, text)


class NamunaAITest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if engine.dialect.name != "sqlite":
            raise unittest.SkipTest("Faqat vaqtinchalik SQLite bazada ishga tushiriladi")
        Base.metadata.create_all(engine)
        with SessionLocal() as db:
            for name, role in (("aiadmin", "admin"), ("aikassir", "kassir"), ("aiboshliq", "boshliq"),
                               ("aimaster", "master")):
                db.add(m.User(username=name, full_name=name, role=role, password_hash=hash_password("p"),
                              is_active=True))
            db.commit()
        cls.c = TestClient(app)
        cls.h = cls.login("aiadmin")

        def make(name, stock, price, cost, category):
            r = cls.c.post("/products", headers=cls.h, json={
                "name": name, "unit": "m2", "price": price, "cost_price": cost, "initial_stock": stock,
                "category": category})
            assert r.status_code == 201, r.text
            return r.json()["id"]

        def sell(pid, q, paid, who, phone):
            r = cls.c.post("/sales", headers=cls.h, json={
                "items": [{"product_id": pid, "quantity": q, "unit": "base"}], "paid_amount": paid,
                "customer_name": who, "customer_phone": phone})
            assert r.status_code == 201, r.text
            return r.json()["id"]
        a = make("Zumrad Kristal", 100, 1000, 600, "Granit")
        b = make("Oltinrang Plita", 4, 500, 300, "Kafel")
        cls.s1 = sell(a, 10, 4000, "Vali Testov", "+998901112233")  # qarz 6000
        cls.s2 = sell(b, 2, 1000, "Gulnora Sinova", "+998904445566")
        with SessionLocal() as db:
            db.add(m.Expense(type="expense", category="rent", amount=700))
            s = db.get(m.Sale, cls.s2)
            s.created_at = datetime.combine(m.get_server_now().date() - timedelta(days=1), datetime.min.time())
            for pay in s.payments:  # haqiqatdagidek: to'lov chek bilan bir kunda
                pay.created_at = s.created_at
            db.commit()

    @classmethod
    def login(cls, name):
        r = cls.c.post("/auth/login", json={"username": name, "password": "p"})
        return {"Authorization": f"Bearer {r.json()['access_token']}"}

    def ask(self, q, previous=None):
        r = self.c.post("/ai/ask", headers=self.h, json={"question": q, "previous": previous})
        self.assertEqual(r.status_code, 200, r.text)
        return r.json()

    def val(self, res, label):
        return next(x["value"] for x in res["rows"] if x["label"].startswith(label))

    def test_only_admin(self):
        self.assertEqual(self.c.post("/ai/ask", json={"question": "savdo"}).status_code, 401)
        for name in ("aikassir", "aiboshliq", "aimaster"):
            r = self.c.post("/ai/ask", headers=self.login(name), json={"question": "savdo"})
            self.assertEqual(r.status_code, 403, name)

    def test_totals_match_finance(self):
        f = self.c.get("/finance/summary", headers=self.h).json()
        res = self.ask("umumiy hisobot")
        for label, key in (("Savdo", "revenue"), ("Kassaga", "cash_collected"), ("Tannarx", "cogs"),
                           ("Xarajatlar", "expenses"), ("Sof foyda", "net_profit"),
                           ("Umumiy qarzdorlik", "receivables")):
            self.assertEqual(self.val(res, label), som(f[key]), label)
        today = m.get_server_now().date().isoformat()
        f = self.c.get("/finance/summary", headers=self.h, params={"date_from": today, "date_to": today}).json()
        self.assertEqual(self.val(self.ask("bugungi savdo qancha"), "Savdo"), som(f["revenue"]))

    def test_paid_debt_and_old_collections_like_dashboard(self):
        """Bugungi chek qisman nasiyada, eski chek qarzi bugun to'langan: Asosiy oyna kabi ajratiladi."""
        pid = self.c.post("/products", headers=self.h, json={
            "name": "Hisob tovari", "unit": "m2", "price": 1000, "cost_price": 500, "initial_stock": 50}).json()["id"]

        def sell(qty, paid):
            r = self.c.post("/sales", headers=self.h, json={
                "items": [{"product_id": pid, "quantity": qty, "unit": "base"}], "paid_amount": paid,
                "customer_name": "Hisob Mijozi", "customer_phone": "+998907778899"})
            self.assertEqual(r.status_code, 201, r.text)
            return r.json()["id"]
        old = sell(3, 0)  # 3000 nasiya
        with SessionLocal() as db:
            db.get(m.Sale, old).created_at = m.get_server_now() - timedelta(days=3)
            db.commit()
        today = m.get_server_now().date().isoformat()
        before = self.c.get("/finance/summary", headers=self.h, params={"date_from": today, "date_to": today}).json()
        before_rows = {x["label"]: x["value"] for x in self.ask("bugungi hisobot")["rows"]}
        sell(5, 2000)  # bugun: 5000, shundan 2000 to'landi, 3000 nasiya
        self.assertEqual(self.c.post(f"/sales/{old}/payments", headers=self.h,
                                     json={"amount": 3000, "method": "cash"}).status_code, 200)

        res = self.ask("bugungi hisobot")
        rows = {x["label"]: x["value"] for x in res["rows"]}
        num = lambda v: int(v.replace("so‘m", "").replace("−", "").replace(" ", ""))  # noqa: E731
        self.assertEqual(num(rows["Savdo"]) - num(before_rows["Savdo"]), 5000)
        self.assertEqual(num(rows["To‘langan (shu cheklardan)"]) - num(before_rows["To‘langan (shu cheklardan)"]), 2000)
        self.assertEqual(num(rows["Nasiyaga qolgan"]) - num(before_rows["Nasiyaga qolgan"]), 3000)
        self.assertEqual(num(rows["Eski qarzlardan undirildi"]), 3000)
        # Kassaga jami = to'langan + eski qarzlardan − qaytarilgan; Moliya bilan bir xil
        after = self.c.get("/finance/summary", headers=self.h, params={"date_from": today, "date_to": today}).json()
        self.assertEqual(rows["Kassaga jami tushgan"], som(after["cash_collected"]))
        self.assertEqual(num(rows["Kassaga jami tushgan"]) - num(som(before["cash_collected"])), 5000)
        self.assertIn("nasiyaga", res["answer"])
        # Savdo javobi ham nasiyani ko'rsatadi
        self.assertIn("Nasiyaga qolgan", [x["label"] for x in self.ask("bugungi savdo")["rows"]])
        self.assertIn("Nasiyaga qolgan (shu davr cheklari)", [x["label"] for x in self.ask("bugun kassaga qancha tushdi")["rows"]])

    def test_names(self):
        res = self.ask("Valining qarzi qancha?")
        self.assertIn("Vali Testov", res["answer"])
        self.assertIn("6 000", res["answer"])
        self.assertEqual(res["section"], "debts")
        self.assertIn("Vali Testov", self.ask("Валининг қарзи")["answer"])
        res = self.ask("zumrad kristaldan qancha qoldi")
        self.assertIn("90 m2", res["answer"])
        self.assertIn("Gulnora", self.ask(f"{self.s2}-chek")["answer"])
        self.assertIn("topilmadi", self.ask("chek 999999")["answer"])

    def test_topics(self):
        cases = {
            "kim qarzdor": "debts", "shu oydagi foyda": "finance", "forda qancha": "finance",
            "xarajatlar": "finance", "kassaga qancha tushdi": "finance", "eng ko‘p sotilgan mahsulot": "products",
            "qaysi tovar kam qoldi": "stock", "ombordagi tovar qiymati": "stock", "eng yaxshi mijozlar": "customers",
            "kassirlar savdosi": "users", "nechta xodim bor": "users", "bugun kim kelgan davomat": "users",
            "bekor qilingan cheklar": "sales", "oyma-oy savdo": "finance", "solishtir": "finance",
            "xaridlar": "purchases", "taminotchilarga qarzimiz": "purchases", "yetkazib berish": "deliveries",
            "ishlab chiqarish": "production", "buyurtmalar": "orders", "qaytarilgan pullar": "finance",
            "sotilmagan mahsulotlar": "stock", "nechta mijoz bor": "customers", "xizmatlar": "finance",
        }
        for q, section in cases.items():
            res = self.ask(q)
            self.assertEqual((res["section"], res["understood"], res["navigate"]), (section, True, False), (q, res))

    def test_category_and_receipts(self):
        res = self.ask("granit qancha qoldi")
        self.assertEqual([x["label"] for x in res["rows"] if not x["label"].startswith("Jami")], ["Zumrad Kristal"])
        self.assertEqual([x["label"] for x in self.ask("eng ko‘p sotilgan kafel")["rows"]], ["1. Oltinrang Plita"])
        res = self.ask("kecha kim nima oldi")
        self.assertIn("Gulnora Sinova", res["rows"][0]["label"])
        self.assertIn("Oltinrang Plita", res["rows"][0]["note"])
        self.assertEqual(self.ask("bu hafta necha pul tushdi")["section"], "finance")

    def test_navigation(self):
        for q, section in {"omborni och": "stock", "moliyaga o‘t": "finance", "qarzlar oynasiga olib o‘t": "debts",
                           "кассани оч": "pos", "xodimlarni ochib ber": "users",
                           "yetkazib berishni och": "deliveries"}.items():
            res = self.ask(q)
            self.assertEqual((res["section"], res["navigate"]), (section, True), q)

    def test_follow_up_and_unknown(self):
        res = self.ask("kechachi?", previous="savdo qancha")
        self.assertIn("Kecha", res["answer"])
        self.assertIn("1 000", res["answer"])
        res = self.ask("ob-havo qanaqa")
        self.assertFalse(res["understood"])
        self.assertEqual(res["rows"], [])

    def test_production_log_fixes(self):
        # 1. Aniq chek raqami bo'yicha qidiruv
        r_chek = self.ask("menga 1 chi chekni chiqarib ber")
        self.assertTrue(r_chek["understood"])
        self.assertEqual(r_chek["tool"], "get_sale_by_id")
        self.assertIn("#1", r_chek["answer"])

        # 2. Xodimlar oylik hisob-kitobi va "bularning oyliklarichi"
        r_sal1 = self.ask("men ishchilarimga oylik bermoqchiman umumiy hisob kitoblari bilan chiqarib ber")
        self.assertTrue(r_sal1["understood"])
        self.assertEqual(r_sal1["tool"], "get_employees")
        self.assertIn("oylik", r_sal1["answer"].lower())

        r_sal2 = self.ask("bularning oyliklarichi")
        self.assertTrue(r_sal2["understood"])
        self.assertEqual(r_sal2["tool"], "get_employees")

        # 3. "menga bu savolim uchun ovozli javob ber" savdo emas, ovozli yordamchi javobi
        r_voice = self.ask("menga bu savolim uchun ovozli javob ber")
        self.assertTrue(r_voice["understood"])
        self.assertEqual(r_voice["tool"], "voice_help")

    def test_questions_are_logged_marked_and_exported(self):
        res = self.ask("bugungi savdo qancha")
        self.assertTrue(res["log_id"])
        bad = self.ask("ob-havo qanaqa")
        r = self.c.post(f"/ai/log/{res['log_id']}/feedback", headers=self.h,
                        json={"wrong": True, "comment": "Nasiya ko'rinmadi"})
        self.assertEqual(r.status_code, 200, r.text)
        wrong = self.c.get("/ai/log", headers=self.h, params={"only": "wrong"}).json()
        self.assertEqual([x["id"] for x in wrong], [res["log_id"]])
        self.assertEqual(wrong[0]["feedback"], "Nasiya ko'rinmadi")
        self.assertEqual(wrong[0]["rows"], res["rows"])
        not_und = [x["id"] for x in self.c.get("/ai/log", headers=self.h, params={"only": "not_understood"}).json()]
        self.assertIn(bad["log_id"], not_und)
        self.assertNotIn(res["log_id"], not_und)
        csv_text = self.c.get("/ai/log/export", headers=self.h).text
        self.assertIn("bugungi savdo qancha", csv_text)
        self.assertIn("Nasiya ko'rinmadi", csv_text)
        for path in ("/ai/log", "/ai/log/export"):
            self.assertEqual(self.c.get(path, headers=self.login("aikassir")).status_code, 403)

    def test_read_only(self):
        with SessionLocal() as db:
            NamunaAI(db).ask("umumiy hisobot")
            NamunaAI(db).ask("hamma savdolarni o‘chir")
            self.assertFalse(db.new or db.dirty or db.deleted)


if __name__ == "__main__":
    unittest.main()
