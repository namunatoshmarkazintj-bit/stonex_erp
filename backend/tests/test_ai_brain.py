"""PHASE 1 — Advanced ERP knowledge & AI brain: bilimlar, biznes qoidalari, xotira, ma'no bo'yicha qidiruv,
bilimlarni yangilash. Har bir test alohida holatni tekshiradi; raqamlar qo'lda hisoblangan.

Mahsulotlar:
  K1 «Krea 044»        Kerama granit, m2, 120×60, pachka 1.44 m2, dona 0.72 m2, sort «1»,     qoldiq 100 → 90
  K2 «Kafel Oq 60x60»  Kafel, m2, 60×60, pachka 1.44 m2 (4 dona), dona 0.36, sort «2», min 60, qoldiq 50 → 47.12
  K3 «Kafel Kul 60x60» Kafel, m2, 60×60, pachka 1.08 m2 (3 dona), dona 0.36, sort «sort 1», qoldiq 40
  K4 «Bordyur 30x60»   Kafel, m2, 60×30, pachka 1.08 m2, dona 0.18, sort «125» (kod, sort emas), qoldiq 30
  K5 «Kley»            Qo'shimcha, dona, min 10, qoldiq 5
  K6 «Marmar Oq»       Marmar, m2, o'lcham va pachka yo'q, qoldiq 20
Savdolar (bugun): Ali K1 10 m2 = 1 500 000 naqd; Vali K2 2 pachka = 2.88 m2 × 80 000 = 230 400 nasiya.
"""
import os
import tempfile
import unittest
from decimal import Decimal

os.environ.setdefault("DATABASE_URL", "sqlite:///" + os.path.join(tempfile.mkdtemp(), "brain.db"))
os.environ.setdefault("ADMIN_PASSWORD", "admin-test-123")

from fastapi.testclient import TestClient  # noqa: E402
from sqlalchemy import select  # noqa: E402

from app import models as m  # noqa: E402
from app.ai_knowledge import builder  # noqa: E402
from app.ai_knowledge.domains import DOMAINS  # noqa: E402
from app.database import Base, SessionLocal, engine  # noqa: E402
from app.main import app  # noqa: E402
from app.security import hash_password  # noqa: E402
from app.services import ai_memory, ai_semantic  # noqa: E402
from app.services.namuna_ai import NamunaAI, sort_key  # noqa: E402

REQUIRED = {"stock", "products", "sales", "customers", "debts", "payments", "production", "finance",
            "expenses", "analytics", "users", "settings"}


class BrainTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if engine.dialect.name != "sqlite":
            raise unittest.SkipTest("Faqat vaqtinchalik SQLite bazada")
        Base.metadata.create_all(engine)
        with SessionLocal() as db:
            db.add_all([m.User(username=u, full_name=u, role=r, password_hash=hash_password("p"), is_active=True)
                        for u, r in (("badmin", "admin"), ("badmin2", "admin"), ("bkassir", "kassir"))])
            db.commit()
        cls.c = TestClient(app)

        def login(u):
            t = cls.c.post("/auth/login", json={"username": u, "password": "p"}).json()["access_token"]
            return {"Authorization": f"Bearer {t}"}
        cls.h, cls.h2, cls.k = login("badmin"), login("badmin2"), login("bkassir")

        def product(name, unit, price, cost, stock, category, **kw):
            r = cls.c.post("/products", headers=cls.h, json={
                "name": name, "unit": unit, "price": price, "cost_price": cost, "initial_stock": stock,
                "category": category, **kw})
            assert r.status_code == 201, r.text
            return r.json()["id"]
        cls.K1 = product("Krea 044", "m2", 150000, 90000, 100, "Kerama granit", tile_length=120, tile_width=60,
                         box_pieces=2, box_m2=1.44, dona_m2=0.72, sort="1")
        cls.K2 = product("Kafel Oq 60x60", "m2", 80000, 50000, 50, "Kafel", tile_length=60, tile_width=60,
                         box_pieces=4, box_m2=1.44, dona_m2=0.36, sort="2", min_stock=60)
        cls.K3 = product("Kafel Kul 60x60", "m2", 70000, 45000, 40, "Kafel", tile_length=60, tile_width=60,
                         box_pieces=3, box_m2=1.08, dona_m2=0.36, sort="sort 1")
        cls.K4 = product("Bordyur 30x60", "m2", 60000, 40000, 30, "Kafel", tile_length=60, tile_width=30,
                         box_pieces=6, box_m2=1.08, dona_m2=0.18, sort="125")
        cls.K5 = product("Kley", "dona", 50000, 25000, 5, "Qo‘shimcha", min_stock=10)
        cls.K6 = product("Marmar Oq", "m2", 300000, 200000, 20, "Marmar")

        def sale(pid, q, unit, paid, customer):
            r = cls.c.post("/sales", headers=cls.h, json={
                "items": [{"product_id": pid, "quantity": q, "unit": unit}], "paid_amount": paid,
                "payment_method": "naqd", **customer})
            assert r.status_code == 201, r.text
        sale(cls.K1, 10, "base", 1500000, {"customer_name": "Ali Brain", "customer_phone": "+998901234567"})
        sale(cls.K2, 2, "pachka", 0, {"customer_name": "Vali Brain", "customer_phone": "+998907654321"})
        with SessionLocal() as db:
            cls.admin = db.scalar(select(m.User).where(m.User.username == "badmin"))
            cls.admin2 = db.scalar(select(m.User).where(m.User.username == "badmin2"))

    def ask(self, q, conv=None, headers=None):
        r = self.c.post("/ai/ask", headers=headers or self.h, json={"question": q, "conversation_id": conv})
        self.assertEqual(r.status_code, 200, r.text)
        return r.json()

    def labels(self, res):
        return [x["label"] for x in res["rows"]]

    # ============ 1. Bilimlar bazasi: modullar va bo'limlar
    def test_01_domains_cover_required_sections(self):
        self.assertEqual({d["key"] for d in DOMAINS}, REQUIRED)
        for d in DOMAINS:
            self.assertTrue(d["mechanism"] and d["data"] and d["source"], d["key"])

    def test_02_knowledge_verified_against_code(self):
        k = builder.build()
        self.assertEqual(builder.verify(k), [])
        self.assertEqual(k["stats"]["domains"], 12)
        self.assertTrue(k["fingerprint"])

    def test_03_new_module_is_not_assumed(self):
        live = builder.build()
        live["api"] = live["api"] + [{"method": "GET", "path": "/loyalty", "module": "loyalty",
                                      "access": {"level": "login", "roles": []}}]
        problems = builder.verify(live)
        self.assertTrue(any("loyalty" in p and "tavsifi yo'q" in p for p in problems))

    def test_04_code_change_makes_knowledge_stale(self):
        saved = builder.load()
        fake = dict(saved)
        fake["api"] = [a for a in saved["api"] if a["path"] != "/ai/memory"]
        fake["tables"] = [dict(t, columns=t["columns"][:-1]) if t["name"] == "products" else t for t in saved["tables"]]
        fake["fingerprint"] = "eski"
        old_cache = builder._cache
        try:
            builder._cache, builder._status_cache = fake, None
            st = builder.status(max_age=0)
            self.assertEqual(st["status"], "stale")
            self.assertIn("GET /ai/memory", st["diff"]["api_added"])
            self.assertTrue(any(x.startswith("products") for x in st["diff"]["columns_changed"]))
            # Eskirgan bilim bilan javob — «Diqqat» ogohlantirishi
            res = self.ask("Ombor qanday ishlaydi?")
            self.assertEqual(res["rows"][0]["label"], "Diqqat")
        finally:
            builder._cache, builder._status_cache = old_cache, None

    def test_05_knowledge_status_endpoint(self):
        r = self.c.get("/ai/knowledge/status", headers=self.h)
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.json()["status"], "current")
        self.assertEqual(r.json()["db_drift"], [])  # model va baza mos
        self.assertEqual(self.c.get("/ai/knowledge/status", headers=self.k).status_code, 403)

    def test_06_domain_debts(self):
        res = self.ask("Qarzdorlik qanday ishlaydi?")
        self.assertEqual(res["tool"], "explain_program")
        self.assertIn("Nasiya muddati", " ".join(x["note"] or "" for x in res["rows"]))

    def test_07_domain_payments(self):
        res = self.ask("To'lovlar qanday ishlaydi?")
        self.assertIn("To'lovlar bo‘limi", res["answer"])
        self.assertIn("Tushum foyda emas", " ".join(x["note"] or "" for x in res["rows"]))

    def test_08_domain_expenses_and_production(self):
        res = self.ask("Xarajatlar qanday ishlaydi?")
        self.assertIn("refund", " ".join(x["note"] or "" for x in res["rows"]))
        res = self.ask("Ishlab chiqarish qanday ishlaydi?")
        self.assertIn("pending_approval", " ".join(x["note"] or "" for x in res["rows"]))

    # ============ 2. Biznes: mahsulot turlari, o'lchamlar, sortlar (bazadan jonli)
    def test_09_catalog_categories_units_sizes(self):
        res = self.ask("Qanday mahsulot turlari bor?")
        self.assertEqual(res["tool"], "get_catalog_profile")
        r = {x["label"]: x["value"] for x in res["rows"]}
        self.assertEqual((r["Kafel"], r["Kerama granit"], r["Marmar"]), ("3 ta", "1 ta", "1 ta"))
        self.assertEqual((r["m2"], r["dona"]), ("5 ta", "1 ta"))
        self.assertEqual((r["60×60"], r["120×60"], r["60×30"]), ("2 ta", "1 ta", "1 ta"))

    def test_10_catalog_sorts_ignore_codes(self):
        r = {x["label"]: x for x in self.ask("Qanday sortlar bor?")["rows"]}
        self.assertEqual((r["1-sort"]["value"], r["2-sort"]["value"]), ("2 ta", "1 ta"))
        self.assertEqual(r["Sort maydonida boshqa qiymat"]["value"], "1 ta")  # «125» — kod

    def test_11_sort_key_strict(self):
        cases = {"1": "1", "sort 1": "1", "1-sort": "1", "1.5": "1.5", "sort 1.5": "1.5", "2": "2", "oliy": "oliy",
                 "125": None, "#500": None, "qora": None, "1 kg": None, "500": None, None: None}
        for v, want in cases.items():
            self.assertEqual(sort_key(v), want, v)

    def test_12_sort_filter_uses_real_sorts(self):
        res = self.ask("1-sort mahsulotlar qoldig'i")
        names = set(self.labels(res)) - {"Jami (m2)"}
        self.assertEqual(names, {"Krea 044", "Kafel Kul 60x60"})  # «125» li Bordyur kirmaydi

    def test_13_packaging_from_catalog(self):
        r = {x["label"]: x["value"] for x in self.ask("Qanday pachka o'lchamlari bor?")["rows"]}
        self.assertEqual((r["1.44 m2"], r["1.08 m2"]), ("2 ta", "2 ta"))
        self.assertEqual(r["Pachka o‘lchami yo‘q"], "1 ta")  # Marmar Oq

    # ============ 3. O'lchov birliklari: aralashtirmaslik
    def test_14_pachka_to_m2(self):
        res = self.ask("5 pachka Krea 044 necha m2?")
        self.assertEqual(res["tool"], "convert_units")
        self.assertIn("5 pachka = 7.2 m2", res["answer"])
        self.assertIn("≈ 10 dona", res["answer"])

    def test_15_m2_to_pachka_rounds_up_honestly(self):
        res = self.ask("10 kv Krea 044 necha pachka?")
        self.assertIn("6.94 pachka", res["answer"])
        self.assertIn("butun pachka bilan: 7 pachka = 10.08 m2", res["answer"])

    def test_16_size_with_different_boxes(self):
        res = self.ask("60x60 1 pachkada nechta dona?")
        r = {x["label"]: x["value"] for x in res["rows"]}
        self.assertEqual(r, {"Kafel Kul 60x60": "3 dona", "Kafel Oq 60x60": "4 dona"})
        self.assertIn("har xil", res["answer"])

    def test_17_dona_product_not_converted(self):
        res = self.ask("Kley 3 dona necha m2?")
        self.assertIn("aylantirilmaydi", res["answer"] + str(res["rows"]))

    def test_18_missing_box_data_not_guessed(self):
        res = self.ask("Marmar Oq 2 pachka necha m2?")
        self.assertEqual(res["rows"][0]["value"], "ma’lumot yo‘q")  # 1.44 deb taxmin qilinmaydi

    def test_19_units_never_mixed_in_totals(self):
        res = self.ask("Omborda qancha tovar qoldi?")
        self.assertNotIn("Jami (m2)", self.labels(res))  # turli birliklar bir summaga qo'shilmaydi
        res = self.ask("Kafel qancha qoldi")
        r = {x["label"]: x["value"] for x in res["rows"]}
        self.assertEqual(r["Jami (m2)"], "117.12 m2")  # 47.12 + 40 + 30 — faqat m2

    # ============ 4. Mijozlar, savdo, moliya
    def test_20_customer_lookup(self):
        res = self.ask("Vali Brain qarzi")
        self.assertEqual(res["tool"], "search_customer")
        self.assertIn("230 400", res["answer"])

    def test_21_sales_figures(self):
        res = self.ask("Bugungi savdo")
        self.assertIn("1 730 400", res["answer"])  # 1 500 000 + 230 400

    def test_22_cash_is_not_profit(self):
        cash = self.ask("Bugungi tushum")["answer"]
        profit = {x["label"]: x["value"] for x in self.ask("Bugungi foyda")["rows"]}
        self.assertIn("1 500 000", cash)
        # yalpi foyda: (150 000 − 90 000) × 10 + (80 000 − 50 000) × 2.88 = 686 400
        self.assertEqual(profit["Yalpi foyda"], "686 400 so‘m")

    def test_23_domain_sales_mechanism(self):
        res = self.ask("Savdo qanday ishlaydi?")
        notes = " ".join(x["note"] or "" for x in res["rows"])
        self.assertIn("to_base_qty", notes)
        self.assertIn("tannarxdan past", notes)

    # ============ 5. Ma'no bo'yicha qidiruv
    def test_24_semantic_low_stock_three_ways(self):
        for q in ("Omborda nima kam?", "Qaysi mahsulot tugayapti?",
                  "Qayta olib kelish kerak bo‘lgan mahsulotlar qaysilar?"):
            res = self.ask(q)
            self.assertEqual(res["tool"], "get_low_stock", (q, res["answer"]))
            self.assertIn("Kley", self.labels(res))

    def test_25_semantic_interpretation_is_shown(self):
        res = self.ask("Qayta olib kelish kerak bo‘lgan mahsulotlar qaysilar?")
        self.assertEqual(res["interpreted_as"], "Qaysi tovar kam qoldi?")
        self.assertIn("ma’nosida tushundim", res["answer"])

    def test_26_similarity_scores(self):
        a = ai_semantic.similar("Omborda nima kam?", "Qaysi mahsulot tugayapti?")
        b = ai_semantic.similar("Omborda nima kam?", "Xodimlar ro'yxati")
        self.assertGreater(a, b)
        m1 = ai_semantic.index().match("Qayta olib kelish kerak bo'lgan mahsulotlar qaysilar")
        self.assertEqual(m1.tool, "get_low_stock")

    def test_27_semantic_other_intents(self):
        self.assertEqual(self.ask("kimlar pul berishi kerak")["tool"], "get_customer_debts")
        self.assertEqual(self.ask("kassaga qancha pul tushdi")["tool"], "get_cash_in")
        self.assertEqual(self.ask("turib qolgan tovarlar")["tool"], "get_stale_products")

    def test_28_no_false_semantic_match(self):
        for q in ("ob-havo qanday", "futbol natijasi", "qwerty"):
            self.assertFalse(self.ask(q)["understood"], q)

    def test_29_approved_phrase_joins_semantic_index(self):
        with SessionLocal() as db:
            db.add(m.AiLearnedPhrase(phrase="pul aylanishi", meaning="Bugungi tushum", status="approved"))
            db.add(m.AiLearnedPhrase(phrase="moliyaviy ahvol", meaning="Shu oydagi foyda", status="pending"))
            db.commit()
            idx = ai_semantic.index(db)
        self.assertEqual(idx.match("pul aylanishi qanaqa").canonical, "Bugungi tushum")
        self.assertNotEqual(idx.match("moliyaviy ahvol").canonical, "Shu oydagi foyda")  # tasdiqlanmagan

    # ============ 6. Xotira: 5 tur, foydalanuvchilar alohida, maxfiylik
    def test_30_remember_and_show_only_own(self):
        r = self.ask("Eslab qol: asosiy ta'minotchimiz Toshkent Kafel")
        self.assertEqual(r["tool"], "memory_save")
        mine = self.ask("Nimani eslab qolding?")
        self.assertIn("asosiy ta'minotchimiz Toshkent Kafel", self.labels(mine))
        other = self.ask("Nimani eslab qolding?", headers=self.h2)
        self.assertNotIn("asosiy ta'minotchimiz Toshkent Kafel", self.labels(other))

    def test_31_preference_changes_answer_style(self):
        self.ask("Eslab qol: menga qisqa javob ber", headers=self.h2)
        with SessionLocal() as db:
            self.assertEqual(db.get(m.AiUserPref, self.admin2.id).answer_style, "short")
        res = self.ask("Mijozlar ro'yxati", headers=self.h2)
        self.assertLessEqual(len(res["rows"]), 6)

    def test_32_secret_is_never_stored(self):
        r = self.ask("Eslab qol: parolim Qwerty12345")
        self.assertIn("yozmayman", r["answer"])
        with SessionLocal() as db:
            texts = [x.text for x in db.scalars(select(m.AiMemory))]
            logs = [x.question for x in db.scalars(select(m.AiQuestionLog))]
        self.assertFalse(any("Qwerty12345" in t for t in texts + logs))
        self.assertTrue(any("parolim [maxfiy]" in t for t in logs))

    def test_33_redact_rules(self):
        self.assertEqual(ai_memory.redact("karta 8600 1234 5678 9012"), "karta [karta raqami]")
        self.assertEqual(ai_memory.redact("pasport AB1234567"), "pasport [pasport]")
        self.assertEqual(ai_memory.redact("Ali +998901234567 Krea 044"), "Ali +998901234567 Krea 044")

    def test_34_forget(self):
        self.ask("Eslab qol: har dushanba ombor sanog'i")
        r = self.ask("Ombor sanog'i haqidagini unut")
        self.assertEqual(r["tool"], "memory_forget")
        self.assertIn("1 ta", r["answer"])

    def test_35_memory_api_five_types_and_isolation(self):
        snap = self.c.get("/ai/memory", headers=self.h).json()
        self.assertEqual(set(snap), {"short_term", "long_term", "business_knowledge", "user_context", "action_history"})
        self.assertEqual(snap["user_context"]["role"], "admin")
        note_id = snap["long_term"]["notes"][0]["id"]
        self.assertEqual(self.c.delete(f"/ai/memory/{note_id}", headers=self.h2).status_code, 404)  # boshqaniki
        self.assertEqual(self.c.get("/ai/memory", headers=self.k).status_code, 403)

    def test_36_short_term_context_is_per_user(self):
        self.ask("Kafel qancha qoldi", conv="umumiy")
        mine = self.ask("Endi faqat 2-sortlarini ko'rsat", conv="umumiy")
        self.assertTrue(mine["context_used"])
        self.assertEqual(set(self.labels(mine)) - {"Jami (m2)"}, {"Kafel Oq 60x60"})
        other = self.ask("Endi faqat 2-sortlarini ko'rsat", conv="umumiy", headers=self.h2)
        self.assertFalse(other["context_used"])  # boshqa foydalanuvchi — boshqa xotira

    def test_37_action_history_memory(self):
        r = self.ask("Krea 044 dan 1 kv sot")
        self.assertEqual(r["tool"], "create_sale")
        snap = self.c.get("/ai/memory", headers=self.h).json()
        self.assertIn(r["action"]["id"], [a["id"] for a in snap["action_history"]])
        self.c.post(f"/ai/actions/{r['action']['id']}/cancel", headers=self.h)

    def test_38_recent_and_frequent_tasks(self):
        for _ in range(2):
            self.ask("Bugungi savdo")
        snap = self.c.get("/ai/memory", headers=self.h).json()
        self.assertIn("Bugungi savdo", [x["question"] for x in snap["long_term"]["frequent"]])
        self.assertTrue(snap["long_term"]["recent_tasks"])

    # ============ 7. Navigatsiya tuzatishi
    def test_39_olib_is_not_navigation(self):
        res = self.ask("Omborga olib bor")
        self.assertEqual((res["section"], res["navigate"]), ("stock", True))
        res = self.ask("Qayta olib kelish kerak bo‘lgan mahsulotlar qaysilar?")
        self.assertNotEqual(res["answer"], "Qaysi oynani ochay?")


if __name__ == "__main__":
    unittest.main()
