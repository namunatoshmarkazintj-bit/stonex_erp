"""4-bosqich: Namuna AI avtonom biznes tahlili — muammolar, kunlik hisobot, chuqur javoblar, ogohlantirishlar.

Ma'lumotlar haqiqiy API orqali kiritiladi; xatoli holatlar (hisob xatosi, qoldiq farqi) bazaga to'g'ridan-to'g'ri
yoziladi. Hamma raqamlar qo'lda hisoblangan.

Mahsulotlar (narx / tannarx, boshlang'ich qoldiq, eng kam miqdor):
  P1 «Granit 60x60» m2 100 000 / 60 000, 100, min 20 — ishlab chiqariladi (topshiriq tarixi bor)
  P2 «Kley»        dona 50 000 / 25 000, 10
  P3 «Plita 3060»   m2  80 000 / 50 000, 30
  P4 «Bordyur»      m2  50 000 / 0 (tannarx kiritilmagan), 50
  P5 «Mozaika»    dona  20 000 / 10 000, 30 → bazada 28 qilib qo'yiladi (harakatlarsiz)
  P6 «Plintus»    dona  10 000 / 5 000, 0 → bazada −2
  P7 «Marmar»       m2 1 000 000 / 600 000, 100, min 5
Savdolar:
  S1 5 kun oldin, Ali: P1 90 m2 = 9 000 000, to'langan 4 000 000, muddati 35 kun oldin
  S2 bugun, Vali: P2 10 dona = 500 000, to'langan 300 000 + 50 000 + 50 000 (2 daqiqa ichida ikki marta), muddati 3 kun oldin
  S3 70 kun oldin, Sami (telefonsiz): P3 2 m2 = 160 000, to'lanmagan, muddatsiz
  S4 bugun, Ali: P4 1 m2 = 50 000 to'liq
  S5, S6 bugun, Vali: P3 1 m2 = 80 000 to'liq (takroriy)
  S7a-c 10 kun oldin, Bek: P7 10, 11, 12 m2 = 33 000 000 to'liq
  S8 20 kun oldin, Sami: P3 1 m2 = 80 000 to'liq → chek summasi bazada 70 000 qilib buziladi
  S9 20 kun oldin (oflayn), Bek: P3 1 m2 tannarxdan arzon — 40 000
Xarajatlar: «ijara» 5 kun oldin 3 000 000, 40 kun oldin 1 000 000 (+200%)
Ishlab chiqarish: P1 bo'yicha 40 kun oldin tayyor topshiriq; 3 kundan beri tasdiq kutayotgan topshiriq.
"""
import os
import tempfile
import unittest
from datetime import timedelta
from decimal import Decimal

os.environ.setdefault("DATABASE_URL", "sqlite:///" + os.path.join(tempfile.mkdtemp(), "insights.db"))
os.environ.setdefault("ADMIN_PASSWORD", "admin-test-123")

from fastapi.testclient import TestClient  # noqa: E402
from sqlalchemy import func, select  # noqa: E402

from app import models as m  # noqa: E402
from app.database import Base, SessionLocal, engine  # noqa: E402
from app.main import app  # noqa: E402
from app.security import hash_password  # noqa: E402
from app.services.ai_events import daily_scan  # noqa: E402
from app.services.ai_insights import Insights  # noqa: E402
from app.services.namuna_ai import NamunaAI  # noqa: E402


def num(v: str) -> Decimal:
    return Decimal(v.replace("so‘m", "").replace("−", "").replace(" ", "").strip())


class InsightsTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if engine.dialect.name != "sqlite":
            raise unittest.SkipTest("Faqat vaqtinchalik SQLite bazada")
        Base.metadata.create_all(engine)
        with SessionLocal() as db:
            admin = m.User(username="inadmin", full_name="inadmin", role="admin",
                           password_hash=hash_password("p"), is_active=True)
            db.add(admin)
            db.add(m.User(username="inkassir", full_name="inkassir", role="kassir",
                          password_hash=hash_password("p"), is_active=True))
            db.commit()
            cls.admin_id = admin.id
        cls.c = TestClient(app)

        def login(u):
            t = cls.c.post("/auth/login", json={"username": u, "password": "p"}).json()["access_token"]
            return {"Authorization": f"Bearer {t}"}
        cls.h, cls.kassir = login("inadmin"), login("inkassir")

        def product(name, unit, price, cost, stock, **kw):
            r = cls.c.post("/products", headers=cls.h, json={
                "name": name, "unit": unit, "price": price, "cost_price": cost, "initial_stock": stock,
                "category": "Tosh", **kw})
            assert r.status_code == 201, r.text
            return r.json()["id"]
        cls.P1 = product("Granit 60x60", "m2", 100000, 60000, 100, min_stock=20, tile_length=60, tile_width=60,
                         box_pieces=4, box_m2=1.44, dona_m2=0.36)
        cls.P2 = product("Kley", "dona", 50000, 25000, 10)
        cls.P3 = product("Plita 3060", "m2", 80000, 50000, 30)
        cls.P4 = product("Bordyur", "m2", 50000, 0, 50)
        cls.P5 = product("Mozaika", "dona", 20000, 10000, 30)
        cls.P6 = product("Plintus", "dona", 10000, 5000, 0)
        cls.P7 = product("Marmar", "m2", 1000000, 600000, 100, min_stock=5)
        now = m.get_server_now()
        cls.today = now.date()
        due = lambda d: f"[Nasiya muddati: {d.strftime('%d.%m.%Y')}]"  # noqa: E731

        def sale(items, paid, customer, note=None, **extra):
            body = {"items": [{"product_id": p, "quantity": q, "unit": "base", **({"price": pr} if pr else {})}
                              for p, q, pr in items], "paid_amount": paid, "payment_method": "naqd", "note": note}
            body.update(customer)
            body.update(extra)
            r = cls.c.post("/sales", headers=cls.h, json=body)
            assert r.status_code == 201, r.text
            return r.json()

        def shift(sale_id, days):
            with SessionLocal() as db:
                s = db.get(m.Sale, sale_id)
                s.created_at = s.created_at - timedelta(days=days)
                for p in s.payments:
                    p.created_at = p.created_at - timedelta(days=days)
                db.commit()

        ali = {"customer_name": "Ali Aliyev", "customer_phone": "+998901110000"}
        s1 = sale([(cls.P1, 90, None)], 4000000, ali, due(cls.today - timedelta(days=35)))
        cls.S1 = s1["id"]
        shift(cls.S1, 5)
        s2 = sale([(cls.P2, 10, None)], 300000, {"customer_name": "Vali Valiyev", "customer_phone": "+998902220000"},
                  due(cls.today - timedelta(days=3)))
        cls.S2, vali = s2["id"], {"customer_id": s2["customer"]["id"]}
        for _ in range(2):
            assert cls.c.post(f"/sales/{cls.S2}/payments", headers=cls.h,
                              json={"amount": 50000, "method": "naqd"}).status_code == 200
        s3 = sale([(cls.P3, 2, None)], 0, {"customer_name": "Sami Telefonsiz"})
        cls.S3, sami = s3["id"], {"customer_id": s3["customer"]["id"]}
        shift(cls.S3, 70)
        cls.S4 = sale([(cls.P4, 1, None)], 50000, {"customer_id": s1["customer"]["id"]})["id"]
        cls.S5 = sale([(cls.P3, 1, None)], 80000, vali)["id"]
        cls.S6 = sale([(cls.P3, 1, None)], 80000, vali)["id"]
        bek = sale([(cls.P7, 10, None)], 10000000, {"customer_name": "Bek Bekov", "customer_phone": "+998903330000"})
        bek_c = {"customer_id": bek["customer"]["id"]}
        week_ago = [bek["id"], sale([(cls.P7, 11, None)], 11000000, bek_c)["id"],
                    sale([(cls.P7, 12, None)], 12000000, bek_c)["id"]]
        for sid in week_ago:
            shift(sid, 10)
        cls.S8 = sale([(cls.P3, 1, None)], 80000, sami)["id"]
        shift(cls.S8, 20)
        cls.S9 = sale([(cls.P3, 1, 40000)], 40000, bek_c,
                      created_at=(now - timedelta(days=20)).isoformat())["id"]
        with SessionLocal() as db:
            db.get(m.Sale, cls.S8).total = Decimal(70000)  # hisob xatosi
            db.get(m.Product, cls.P5).stock = Decimal(28)  # harakatsiz o'zgargan qoldiq
            db.get(m.Product, cls.P6).stock = Decimal(-2)
            db.add_all([
                m.Expense(type="expense", category="ijara", amount=Decimal(3000000), created_at=now - timedelta(days=5)),
                m.Expense(type="expense", category="ijara", amount=Decimal(1000000), created_at=now - timedelta(days=40)),
                m.ProductionTask(product_id=cls.P1, assigned_to=cls.admin_id, planned_qty=10, produced_qty=10,
                                 waste_qty=0, status="done", created_at=now - timedelta(days=40)),
                m.ProductionTask(product_id=cls.P1, assigned_to=cls.admin_id, planned_qty=5, produced_qty=5,
                                 waste_qty=0, status="pending_approval", created_at=now - timedelta(days=3)),
            ])
            db.commit()

    def ask(self, q):
        with SessionLocal() as db:
            return NamunaAI(db).ask(q)

    def findings(self):
        with SessionLocal() as db:
            return Insights(db).findings()

    def by_code(self):
        out = {}
        for f in self.findings():
            out.setdefault(f.code, []).append(f)
        return out

    # 1-2. Monitoring va muammolarni darajasi bilan aniqlash
    def test_stock_problems_and_recommendation(self):
        f = self.by_code()
        out = f["stock_out"]
        self.assertEqual([x.title for x in out], ["Kley tugadi"])
        self.assertEqual(out[0].severity, "critical")
        self.assertIn("xarid", out[0].recommendation)  # ishlab chiqarish tarixi yo'q
        low = {x.title: x for x in f["stock_low"]}
        g = low["Granit 60x60 qoldig‘i kamaymoqda"]
        self.assertEqual(g.severity, "warning")
        # 30 kunda 90 m2 → kuniga 3 m2; 10 m2 qoldiq ≈ 3 kunga
        self.assertIn("kuniga o‘rtacha 3 m2", g.detail)
        self.assertIn("taxminan 3 kunga yetadi", g.detail)
        self.assertIn("taxminiy", g.detail)
        self.assertIn("Ishlab chiqarishni rejalashtirishni tavsiya qilaman", g.recommendation)
        self.assertIn("80 m2", g.recommendation)  # 30 kunlik ehtiyoj 90 − 10
        self.assertEqual(set(low), {"Granit 60x60 qoldig‘i kamaymoqda"})

    def test_debt_problems(self):
        f = self.by_code()
        od = {x.title: x for x in f["debt_overdue"]}
        self.assertEqual(od["Ali Aliyev: nasiya muddati o‘tgan"].severity, "critical")  # 35 kun
        self.assertIn("5 000 000", od["Ali Aliyev: nasiya muddati o‘tgan"].detail)
        self.assertEqual(od["Vali Valiyev: nasiya muddati o‘tgan"].severity, "warning")  # 3 kun
        self.assertIn("100 000", od["Vali Valiyev: nasiya muddati o‘tgan"].detail)
        self.assertIn("+998901110000", od["Ali Aliyev: nasiya muddati o‘tgan"].recommendation)
        old = f["debt_old_no_due"][0]
        self.assertIn("160 000", old.detail)

    def test_calculation_errors(self):
        f = self.by_code()
        self.assertEqual(f["calc_total_short"][0].severity, "critical")
        self.assertEqual(f["calc_total_short"][0].evidence[0]["label"], f"Chek #{self.S8}")
        self.assertIn(f"Chek #{self.S8}", f["calc_overpaid"][0].evidence[0]["label"])
        self.assertNotIn("calc_paid_mismatch", f)
        self.assertNotIn("calc_cost_mismatch", f)
        self.assertEqual(f["calc_negative_stock"][0].evidence[0]["label"], "Plintus")
        self.assertEqual(f["calc_no_cost"][0].evidence[0]["label"], "Bordyur")
        below = f["calc_below_cost"][0]
        self.assertIn(f"Chek #{self.S9}", below.evidence[0]["label"])
        self.assertIn("zarar 10 000", below.evidence[0]["note"])

    def test_duplicates_and_stock_mismatch(self):
        f = self.by_code()
        self.assertEqual(f["dup_sales"][0].evidence[0]["label"], f"Chek #{self.S5} va #{self.S6} — Vali Valiyev")
        self.assertEqual(len(f["dup_sales"][0].evidence), 1)  # Marmar cheklari miqdori har xil
        self.assertEqual(f["dup_payments"][0].evidence[0]["label"], f"Chek #{self.S2}")
        self.assertNotIn("dup_purchases", f)
        self.assertNotIn("dup_customers", f)
        mm = {r["label"]: r for r in f["stock_mismatch"][0].evidence}
        self.assertEqual(set(mm), {"Mozaika", "Plintus"})
        self.assertEqual(mm["Mozaika"]["note"], "harakatlar bo‘yicha 30 dona")

    def test_trend_expenses_production(self):
        f = self.by_code()
        drop = f["sales_drop_week"][0]
        self.assertEqual(drop.severity, "critical")
        # 9 000 000 + bugungi 710 000 = 9 710 000 vs 33 000 000 → −71%
        self.assertIn("9 710 000", drop.detail)
        self.assertIn("33 000 000", drop.detail)
        self.assertIn("-71%", drop.detail)
        self.assertNotIn("sales_drop_month", f)  # o'tgan oyda yetarli chek yo'q — xulosa qilinmaydi
        sp = f["expense_spike"][0]
        self.assertEqual(sp.severity, "critical")
        self.assertIn("+200%", sp.detail)
        self.assertEqual(f["prod_waiting"][0].severity, "warning")
        self.assertNotIn("prod_waste", f)
        sev = [x.severity for x in self.findings()]
        self.assertEqual(sev, sorted(sev, key=["critical", "warning", "info"].index))

    # 4. Kunlik hisobot: savdo ≠ tushum ≠ foyda
    def test_daily_report(self):
        r = self.c.get("/ai/daily-report", headers=self.h).json()
        rows = {x["label"]: x for s in r["sections"] for x in s["rows"]}
        self.assertEqual(num(rows["Savdo"]["value"]), Decimal("710000"))
        self.assertEqual(rows["Savdo"]["note"], "4 ta chek")
        self.assertEqual(num(rows["Shundan to‘langan"]["value"]), Decimal("610000"))
        self.assertEqual(num(rows["Nasiyaga qolgan"]["value"]), Decimal("100000"))
        self.assertEqual(num(rows["Jami tushum"]["value"]), Decimal("610000"))
        self.assertEqual(num(rows["Tannarx"]["value"]), Decimal("350000"))
        self.assertEqual(num(rows["Yalpi foyda"]["value"]), Decimal("360000"))
        self.assertEqual(num(rows["Xarajatlar"]["value"]), Decimal("0"))
        self.assertEqual(num(rows["Sof foyda"]["value"]), Decimal("360000"))
        self.assertEqual(rows["Yangi mijozlar"]["value"], "4 ta")
        self.assertEqual(num(rows["Umumiy qarzdorlik (hozir)"]["value"]), Decimal("5260000"))
        self.assertEqual(rows["Muddati o‘tgan nasiyalar"]["value"], "2 ta chek")
        self.assertEqual(rows["Tugagan (sotilayotgan) mahsulotlar"]["value"], "1 ta")
        self.assertEqual(rows["Eng kam miqdordan past"]["value"], "1 ta")
        self.assertEqual(num(rows["Ombor qiymati (tannarxda)"]["value"]), Decimal("42280000"))
        self.assertEqual(rows["Tasdiq kutayotganlar"]["value"], "1 ta")
        self.assertTrue(any("Tushum foyda emas" in x for x in r["methodology"]))
        # Moliya bo'limi bilan bir xil
        f = self.c.get("/finance/summary", headers=self.h,
                       params={"date_from": self.today.isoformat(), "date_to": self.today.isoformat()}).json()
        self.assertEqual(num(rows["Jami tushum"]["value"]), Decimal(str(f["cash_collected"])))
        self.assertEqual(self.c.get("/ai/daily-report", headers=self.h, params={"day": "21-12"}).status_code, 400)
        res = self.ask("kunlik hisobot")
        self.assertEqual(res["tool"], "get_daily_report")
        self.assertIn("savdo 710 000 so‘m (4 ta chek), tushum 610 000 so‘m", res["answer"])
        kecha = self.ask("kechagi kunlik hisobot")
        self.assertIn((self.today - timedelta(days=1)).strftime("%d.%m.%Y"), kecha["answer"])

    # 5. Chuqur javoblar
    def test_why_sales_dropped(self):
        res = self.ask("Nega shu hafta savdo kamaydi?")
        self.assertEqual(res["tool"], "explain_sales_change")
        self.assertIn("-71%", res["answer"])
        self.assertIn("o‘rtacha chek kichiklashgani", res["answer"])  # −45.29 mln vs +22 mln
        self.assertIn("«Marmar»", res["answer"])
        self.assertIn("tashqi", res["answer"])  # tashqi sabablar fakt sifatida aytilmaydi
        rows = {x["label"]: x for x in res["rows"]}
        self.assertEqual(num(rows["Cheklar soni ta’siri"]["value"]), Decimal("22000000"))
        self.assertEqual(num(rows["O‘rtacha chek ta’siri"]["value"]), Decimal("-45290000"))
        self.assertEqual(rows["Marmar"]["value"], "-33 000 000 so‘m")
        self.assertEqual(rows["Bek Bekov"]["value"], "-33 000 000 so‘m")

    def test_focus_products(self):
        res = self.ask("Qaysi mahsulotga ko'proq e'tibor berishimiz kerak?")
        self.assertEqual(res["tool"], "get_focus_products")
        labels = [x["label"] for x in res["rows"]]
        self.assertLess(labels.index("Kley"), labels.index("Granit 60x60"))  # avval tugagani
        best = labels[labels.index("ENG KO‘P FOYDA KELTIRAYOTGANLAR (oxirgi 90 kun)") + 1:][:4]
        self.assertEqual(best, ["Marmar", "Granit 60x60", "Kley", "Plita 3060"])
        frozen = labels.index("PULI OMBORDA TURIB QOLGAN (60 kundan beri sotilmagan)")
        self.assertEqual(labels[frozen + 1], "Mozaika")
        self.assertIn("Bordyur", next(x["note"] for x in res["rows"] if x["label"] == "DIQQAT"))

    def test_debt_analysis(self):
        res = self.ask("Qarzdorlik bo'yicha qanday muammolar bor?")
        self.assertEqual(res["tool"], "analyze_debts")
        self.assertIn("Jami qarz 5 260 000 so‘m", res["answer"])
        self.assertIn("2 ta mijozning to‘lov muddati o‘tgan", res["answer"])
        self.assertIn("1 ta nasiyaga muddat belgilanmagan", res["answer"])
        self.assertIn("1 ta qarzli chekda mijoz telefoni yo‘q", res["answer"])
        rows = {x["label"]: x for x in res["rows"]}
        self.assertEqual(num(rows["0–30 kun"]["value"]), Decimal("5100000"))
        self.assertEqual(num(rows["61–90 kun"]["value"]), Decimal("160000"))
        self.assertEqual(num(rows["Muddati o‘tgan"]["value"]), Decimal("5100000"))

    def test_most_profitable(self):
        res = self.ask("Qaysi mahsulotlar foydaliroq?")
        self.assertEqual(res["tool"], "get_most_profitable")
        self.assertIn("eng ko‘p foyda keltirgan — Marmar (13 200 000 so‘m, marja 40%)", res["answer"])
        self.assertIn("marjasi eng yuqori — Kley (50%)", res["answer"])
        self.assertIn("xarajatlar ayirilmagan", res["answer"])
        rows = {x["label"]: x for x in res["rows"]}
        self.assertEqual(num(rows["4. Plita 3060"]["value"]), Decimal("140000"))
        self.assertIn("Bordyur", rows["DIQQAT"]["note"])  # tannarxsiz — hisobga olinmadi

    def test_insights_answer_and_api(self):
        res = self.ask("Muammolar bormi?")
        self.assertEqual(res["tool"], "get_business_insights")
        self.assertIn("ta jiddiy", res["answer"])
        self.assertIn("qarorni siz qabul qilasiz", res["answer"])
        self.assertTrue(res["rows"][0]["label"].startswith("[Jiddiy]"))
        r = self.c.get("/ai/insights", headers=self.h)
        self.assertEqual(r.status_code, 200)
        body = r.json()
        self.assertEqual(body["counts"]["critical"], 6)
        self.assertEqual(self.c.get("/ai/insights", headers=self.kassir).status_code, 403)
        self.assertEqual(self.c.get("/ai/daily-report", headers=self.kassir).status_code, 403)

    # 6. Proaktiv ogohlantirishlar
    def test_event_alerts_after_sale(self):
        with SessionLocal() as db:
            alerts = db.scalars(select(m.Notification).where(m.Notification.kind == "ai_alert",
                                                             m.Notification.title.not_like("%kunlik%"))
                                .order_by(m.Notification.id)).all()
        titles = [a.title for a in alerts if not a.message.endswith("so‘rang.")]
        self.assertIn("Namuna AI: Granit 60x60 kam qoldi", titles)
        self.assertIn("Namuna AI: Kley tugadi", titles)
        nasiya = [a for a in alerts if a.title == "Namuna AI: yangi nasiya"]
        self.assertEqual(len(nasiya), 3)  # S1, S2, S3
        self.assertIn("5 000 000 so‘m nasiyaga qoldi", nasiya[0].message)
        self.assertIn("muddati belgilanmagan", nasiya[2].message)

    def test_daily_scan_once_and_hidden_from_cashier(self):
        with SessionLocal() as db:
            before = db.scalar(select(func.count(m.Notification.id)).where(m.Notification.kind == "ai_alert"))
        r = self.c.get("/notifications", headers=self.h, params={"limit": 100})
        self.assertEqual(r.status_code, 200)
        with SessionLocal() as db:
            after = db.scalar(select(func.count(m.Notification.id)).where(m.Notification.kind == "ai_alert"))
            self.assertEqual(after - before, 7)  # 6 ta jiddiy + 1 ta xulosa
            self.assertEqual(daily_scan(db), 0)  # shu kuni qayta yozilmaydi
            self.assertEqual(daily_scan(db, force=True), 1)  # majburan: faqat xulosa, jiddiylar takrorlanmaydi
        self.assertTrue(any(n["kind"] == "ai_alert" for n in r.json()))
        k = self.c.get("/notifications", headers=self.kassir, params={"limit": 100}).json()
        self.assertFalse(any(n["kind"] == "ai_alert" for n in k))
        self.assertEqual(self.c.post("/notifications", headers=self.kassir,
                                     json={"title": "x", "message": "y", "kind": "ai_alert"}).status_code, 403)

    # 7. Nazorat: tahlil hech narsani o'zgartirmaydi
    def test_analysis_changes_nothing(self):
        def snapshot():
            with SessionLocal() as db:
                return (
                    [(p.id, p.stock, p.price, p.cost_price) for p in db.scalars(select(m.Product).order_by(m.Product.id))],
                    [(s.id, s.total, s.paid, s.status) for s in db.scalars(select(m.Sale).order_by(m.Sale.id))],
                    db.scalar(select(func.count(m.Payment.id))), db.scalar(select(func.count(m.Expense.id))),
                    db.scalar(select(func.count(m.AiAction.id))))
        before = snapshot()
        for q in ("Muammolar bormi?", "Kunlik hisobot", "Nega savdo kamaydi?", "Qaysi mahsulotlar foydaliroq?",
                  "Qarzdorlik bo'yicha qanday muammolar bor?", "Qaysi mahsulotga e'tibor berish kerak?",
                  "Tavsiya ber"):
            res = self.ask(q)
            self.assertIsNone(res["action"], q)  # hech qanday amal rejasi ham tuzilmaydi
        self.c.get("/ai/insights", headers=self.h)
        self.c.get("/ai/daily-report", headers=self.h)
        self.assertEqual(snapshot(), before)


if __name__ == "__main__":
    unittest.main()
