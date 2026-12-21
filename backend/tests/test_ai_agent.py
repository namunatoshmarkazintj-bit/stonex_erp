"""3-bosqich: Namuna AI agent — buyruqlar → vositalar (function calling) → tasdiq → bajarish.

Har bir buyruq uchun: AI nimani tushundi (tool), natija, amal bajarildimi — va bajarilgan amallar
bazaning o'zidan tekshiriladi. AI_AGENT_REPORT muhit o'zgaruvchisi berilsa, natijalar jadvali
o'sha faylga yoziladi.
"""
import json
import os
import tempfile
import unittest
from datetime import timedelta
from decimal import Decimal

os.environ.setdefault("DATABASE_URL", "sqlite:///" + os.path.join(tempfile.mkdtemp(), "agent.db"))
os.environ.setdefault("ADMIN_PASSWORD", "admin-test-123")

from fastapi.testclient import TestClient  # noqa: E402

from app import models as m  # noqa: E402
from app.database import Base, SessionLocal, engine  # noqa: E402
from app.main import app  # noqa: E402
from app.security import hash_password  # noqa: E402
from app.services import ai_tools  # noqa: E402

REPORT: list[dict] = []


class AgentTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if engine.dialect.name != "sqlite":
            raise unittest.SkipTest("Faqat vaqtinchalik SQLite bazada")
        Base.metadata.create_all(engine)
        with SessionLocal() as db:
            for name, role in (("agadmin", "admin"), ("agkassir", "kassir"), ("agishchi", "ishchi")):
                db.add(m.User(username=name, full_name=name, role=role, password_hash=hash_password("p"),
                              is_active=True))
            db.commit()
        cls.c = TestClient(app)
        cls.h = cls.login("agadmin")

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
        cls.D = product("Kley Akfix", "dona", 50000, 30000, 40)

        def sale(items, paid, cust, method="naqd", note=None):
            r = cls.c.post("/sales", headers=cls.h, json={
                "items": [{"product_id": p, "quantity": q, "unit": "base"} for p, q in items],
                "paid_amount": paid, "payment_method": method, "note": note, **cust})
            assert r.status_code == 201, r.text
            return r.json()["id"]
        ali = {"customer_name": "Ali G‘aniyev", "customer_phone": "+998901111111"}
        vali = {"customer_name": "Vali Karimov", "customer_phone": "+998902222222"}
        cls.S1 = sale([(cls.A, 10)], 1000000, ali)
        yesterday = (m.get_server_now() - timedelta(days=1)).strftime("%d.%m.%Y")
        cls.S2 = sale([(cls.A, 5), (cls.D, 2)], 200000, vali, "karta", f"[Nasiya muddati: {yesterday}]")
        cls.S3 = sale([(cls.D, 2)], 0, vali)  # yana 100 000 qarz
        with SessionLocal() as db:
            s2 = db.get(m.Sale, cls.S2)
            s2.created_at = m.get_server_now() - timedelta(days=3)
            for pay in s2.payments:  # haqiqatdagidek: dastlabki to'lov chek bilan bir kunda
                pay.created_at = s2.created_at
            db.commit()

    @classmethod
    def tearDownClass(cls):
        path = os.environ.get("AI_AGENT_REPORT")
        if path:
            with open(path, "w", encoding="utf-8") as f:
                json.dump(REPORT, f, ensure_ascii=False, indent=1, default=str)

    @classmethod
    def login(cls, name):
        t = cls.c.post("/auth/login", json={"username": name, "password": "p"}).json()["access_token"]
        return {"Authorization": f"Bearer {t}"}

    def ask(self, q, expect_tool, *, ok=True, note=""):
        r = self.c.post("/ai/ask", headers=self.h, json={"question": q})
        self.assertEqual(r.status_code, 200, r.text)
        res = r.json()
        self.assertEqual(res["tool"], expect_tool, (q, res["answer"]))
        REPORT.append({"buyruq": q, "tool": res["tool"], "javob": res["answer"],
                       "turi": "aniqlashtirish" if res["clarify"] else ("reja" if res["action"] else "javob"),
                       "natija": "ok" if ok else "kutilganidek rad", "izoh": note})
        return res

    def confirm(self, res, expect="executed"):
        aid = res["action"]["id"]
        r = self.c.post(f"/ai/actions/{aid}/confirm", headers=self.h)
        self.assertEqual(r.status_code, 200, r.text)
        out = r.json()
        self.assertEqual(out["status"], expect, out)
        REPORT.append({"buyruq": f"  ↳ Tasdiqlash (amal #{aid})", "tool": out["tool"], "javob": out["message"],
                       "turi": "bajarish", "natija": out["status"], "izoh": ""})
        return out

    def db(self):
        return SessionLocal()

    # ------------------------------------------------------------------ o'qish (1-23)
    def test_01_read_commands(self):
        r = self.ask("Omborda qancha 60x60 kafel qoldi?", "get_warehouse_stock")
        self.assertIn("(60×60)", r["answer"])
        self.assertEqual(r["rows"][0]["value"], "14.4 m2")
        r = self.ask("Bugungi savdolarni ko'rsat.", "get_sales")
        self.assertIn("1 100 000", r["answer"])  # S1 1 000 000 + S3 100 000 (S2 3 kun oldin)
        r = self.ask("Ali G‘aniyevning qarzini tekshir.", "search_customer")
        self.assertIn("Ali G‘aniyev: qarzi yo‘q", r["answer"])
        r = self.ask("Vali Karimovning qarzini tekshir", "search_customer")
        self.assertIn("500 000", r["answer"])
        r = self.ask("Oxirgi 10 ta mijozni ko'rsat.", "get_recent_customers")
        self.assertEqual(len(r["rows"]), 2)
        r = self.ask("Eng ko'p sotilgan mahsulotlarni chiqar.", "get_top_products")
        self.assertEqual(r["rows"][0]["label"], "1. Krea 044")
        r = self.ask("Bugungi tushumni hisobla.", "get_cash_in")
        self.assertIn("1 000 000", r["answer"])
        self.ask("Qaysi tovar kam qoldi?", "get_low_stock")
        self.ask("Kim eng ko'p qarzdor?", "get_customer_debts")
        r = self.ask("Muddati o'tgan qarzlar", "get_overdue_debts")
        self.assertIn("400 000", r["answer"])
        self.ask("Qisman to'langan cheklar", "get_partial_payments")
        self.ask("Bugungi to'lovlar tarixi", "get_payment_history")
        self.ask("Shu oydagi foyda", "get_profit")
        self.ask("Qaysi mahsulotdan qancha foyda", "get_product_profit")
        self.ask("Ombordagi mahsulotlar qiymati", "get_warehouse_stock")
        self.ask("Uzoq vaqtdan beri sotilmagan mahsulotlar", "get_stale_products")
        self.ask("Takroriy mijozlar bormi", "find_duplicate_customers")
        self.ask("Umumiy hisobot", "get_finance_summary")
        self.ask("Ishlab chiqarish holati", "get_production_status")
        r = self.ask("Krea 044 narxi qancha", "get_product")
        self.assertIn("100 000", r["answer"])
        r = self.ask(f"#{self.S1} chek", "get_receipt")
        self.assertIn(f"Chek #{self.S1}", r["answer"])
        self.ask("Ombor bo'limi nima qiladi?", "explain_program")
        r = self.ask("ob-havo qanday", None, ok=False, note="tushunmadi deb aytdi")
        self.assertFalse(r["understood"])

    def test_02_navigation(self):
        r = self.ask("Mahsulotlar bo'limini och.", "open_section")
        self.assertEqual((r["section"], r["navigate"]), ("products", True))
        r = self.ask("Bugungi savdolar sahifasiga o't.", "open_section")
        self.assertEqual((r["section"], r["navigate"]), ("sales", True))
        r = self.ask("Moliyaga o'tkaz", "open_section")
        self.assertEqual(r["section"], "finance")

    # ------------------------------------------------------------------ amallar
    def test_03_sale_full_flow(self):
        with self.db() as db:
            stock0 = db.get(m.Product, self.A).stock
            n0 = db.query(m.Sale).count()
        r = self.ask("Ali G‘aniyevga Krea 044 dan 2 kv sot, to'liq naqd", "create_sale")
        self.assertIsNotNone(r["action"])
        self.assertEqual(r["action"]["status"], "pending")
        with self.db() as db:  # tasdiqsiz hech narsa o'zgarmagan
            self.assertEqual(db.query(m.Sale).count(), n0)
        out = self.confirm(r)
        with self.db() as db:
            s = db.get(m.Sale, out["result"]["sale_id"])
            self.assertEqual((s.total, s.paid, s.customer.name), (Decimal("200000"), Decimal("200000"), "Ali G‘aniyev"))
            self.assertEqual(db.get(m.Product, self.A).stock, stock0 - 2)
            self.assertEqual(db.query(m.Payment).filter_by(sale_id=s.id).one().method, "naqd")

    def test_04_sale_in_packs_retail(self):
        r = self.ask("Krea 044 dan 3 pachka sot", "create_sale")
        rows = {x["label"]: x for x in r["rows"]}
        self.assertEqual(rows["Miqdor"]["note"], "= 4.32 m2 (≈ 3 pachka, 6 dona)")
        self.assertEqual(rows["Chek summasi"]["value"], "432 000 so‘m")
        self.assertEqual(rows["Mijoz"]["value"], "Chakana (mijozsiz)")
        out = self.confirm(r)
        with self.db() as db:
            item = db.query(m.SaleItem).filter_by(sale_id=out["result"]["sale_id"]).one()
            self.assertEqual(item.quantity, Decimal("4.32"))

    def test_05_sale_debt_card_due(self):
        r = self.ask("Vali Karimovga Kafel 6060 dan 2 pachka sot, 100 ming karta, qolgani nasiya, muddat 30.12.2026",
                     "create_sale")
        out = self.confirm(r)
        with self.db() as db:
            s = db.get(m.Sale, out["result"]["sale_id"])
            self.assertEqual((s.total, s.paid), (Decimal("230400"), Decimal("100000")))
            self.assertIn("[Nasiya muddati: 30.12.2026]", s.note)
            self.assertEqual(db.query(m.Payment).filter_by(sale_id=s.id).one().method, "karta")

    def test_06_sale_clarifications(self):
        r = self.ask("Kafel sot", "create_sale", ok=False, note="mahsulot noaniq")
        self.assertTrue(r["clarify"])
        self.assertIsNone(r["action"])
        r = self.ask("Krea 044 sot", "create_sale", ok=False, note="miqdor yo'q")
        self.assertIn("qancha", r["answer"])
        r = self.ask("Krea 044 dan 1000 kv sot", "create_sale", ok=False, note="omborda yetarli emas")
        self.assertIn("yetarli emas", r["answer"])
        r = self.ask("Krea 044 dan 5 kv nasiyaga sot", "create_sale", ok=False, note="nasiya uchun mijoz kerak")
        self.assertIn("mijoz kerak", r["answer"])
        r = self.ask("Kley Akfix dan 2 kv sot", "create_sale", ok=False, note="dona mahsulot m2 da so'raldi")
        self.assertIn("dona", r["answer"])

    def test_07_payment_oldest_first(self):
        with self.db() as db:
            debt0 = sum((s.total - s.paid for s in db.query(m.Sale).filter(
                m.Sale.customer.has(name="Vali Karimov"), m.Sale.status != "cancelled")), Decimal(0))
        r = self.ask("Vali Karimovdan 450 ming qarz to'lovi qabul qil", "register_payment")
        parts = r["action"]["params"]["parts"]
        self.assertEqual(parts[0], {"sale_id": self.S2, "amount": "400000"})  # eng eski chek birinchi
        self.assertEqual(parts[1]["amount"], "50000")
        self.confirm(r)
        with self.db() as db:
            debt1 = sum((s.total - s.paid for s in db.query(m.Sale).filter(
                m.Sale.customer.has(name="Vali Karimov"), m.Sale.status != "cancelled")), Decimal(0))
            self.assertEqual(debt0 - debt1, Decimal("450000"))
        r = self.ask("Validan 50 mln to'lov qabul qil", "register_payment", ok=False, note="qarzdan ko'p")
        self.assertIn("Ortiqcha", r["answer"])
        r = self.ask(f"#{self.S1} chekka 10 ming to'lov kirit", "register_payment", ok=False, note="qarzi yo'q chek")
        self.assertIn("qarzi yo‘q", r["answer"])

    def test_08_update_customer(self):
        r = self.ask("Ali G‘aniyevning telefonini +998 90 777 88 99 ga o'zgartir", "update_customer")
        self.confirm(r)
        with self.db() as db:
            self.assertEqual(db.query(m.Customer).filter_by(name="Ali G‘aniyev").one().phone, "+998907778899")
        r = self.ask("Ali G‘aniyevning ma'lumotini yangila telefon", "update_customer", ok=False, note="yangi qiymat yo'q")
        self.assertTrue(r["clarify"])

    def test_09_cancel_needs_reason_and_can_be_declined(self):
        r = self.ask(f"#{self.S3} chekni bekor qil", "cancel_sale", ok=False, note="sabab yo'q")
        self.assertIn("sababini", r["answer"])
        r = self.ask(f"#{self.S3} chekni bekor qil, sabab: mijoz voz kechdi", "cancel_sale")
        out = self.c.post(f"/ai/actions/{r['action']['id']}/cancel", headers=self.h).json()
        self.assertEqual(out["status"], "cancelled")
        REPORT.append({"buyruq": "  ↳ Bekor qilish (rejani rad etish)", "tool": "cancel_sale", "javob": out["message"],
                       "turi": "bajarish", "natija": "cancelled", "izoh": "hech narsa o'zgarmadi"})
        with self.db() as db:
            self.assertNotEqual(db.get(m.Sale, self.S3).status, "cancelled")
        r = self.ask(f"#{self.S3} chekni bekor qil, sabab: mijoz voz kechdi", "cancel_sale")
        self.confirm(r)
        with self.db() as db:
            self.assertEqual(db.get(m.Sale, self.S3).status, "cancelled")

    def test_10_safety(self):
        r = self.ask("Krea 044 ni o'chir", "refused_delete", ok=False, note="o'chirish rad etildi")
        self.assertIsNone(r["action"])
        # ikki marta tasdiqlab bo'lmaydi
        r = self.ask("Krea 044 dan 1 kv sot", "create_sale")
        self.confirm(r)
        again = self.c.post(f"/ai/actions/{r['action']['id']}/confirm", headers=self.h)
        self.assertEqual(again.status_code, 409)
        # muddati o'tgan reja bajarilmaydi
        r = self.ask("Krea 044 dan 1 kv sot", "create_sale")
        with self.db() as db:
            db.get(m.AiAction, r["action"]["id"]).expires_at = m.get_server_now() - timedelta(minutes=1)
            db.commit()
        self.assertEqual(self.c.post(f"/ai/actions/{r['action']['id']}/confirm", headers=self.h).status_code, 410)
        # bajarilmasa — «bajarildi» deyilmaydi, xato yashirilmaydi
        r = self.ask("Kley Akfix dan 3 dona sot", "create_sale")
        with self.db() as db:
            db.get(m.Product, self.D).stock = Decimal(1)
            db.commit()
        out = self.confirm(r, expect="failed")
        self.assertTrue(out["message"].startswith("Bajarilmadi"))
        with self.db() as db:
            self.assertEqual(db.get(m.Product, self.D).stock, Decimal(1))
        # boshqa rollar: AI faqat admin; vositalar API ruxsatiga bog'langan
        k = self.login("agkassir")
        self.assertEqual(self.c.post("/ai/ask", headers=k, json={"question": "savdo"}).status_code, 403)
        self.assertEqual(self.c.post(f"/ai/actions/{r['action']['id']}/confirm", headers=k).status_code, 403)
        with self.db() as db:
            ishchi = db.query(m.User).filter_by(username="agishchi").one()
            kassir = db.query(m.User).filter_by(username="agkassir").one()
            self.assertFalse(ai_tools.user_can(ishchi, ai_tools.TOOLS["create_sale"]))
            self.assertTrue(ai_tools.user_can(kassir, ai_tools.TOOLS["update_customer"]))
            self.assertFalse(ai_tools.user_can(ishchi, ai_tools.TOOLS["cancel_sale"]))
        # audit jurnali
        log = self.c.get("/ai/actions", headers=self.h).json()
        statuses = {a["status"] for a in log}
        self.assertTrue({"executed", "failed", "cancelled", "expired"} <= statuses)
        self.assertTrue(all(a["user_name"] == "agadmin" for a in log))


if __name__ == "__main__":
    unittest.main()
