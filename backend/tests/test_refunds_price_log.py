"""Mijozga qaytarilgan pul moliyada va mahsulot narxi tarixi."""
import os
import tempfile
import unittest
from datetime import timedelta
from decimal import Decimal

os.environ.setdefault("DATABASE_URL", "sqlite:///" + os.path.join(tempfile.mkdtemp(), "refunds.db"))
os.environ.setdefault("ADMIN_PASSWORD", "admin-test-123")

from fastapi.testclient import TestClient  # noqa: E402
from sqlalchemy import select  # noqa: E402

from app import models as m  # noqa: E402
from app.database import Base, SessionLocal, engine  # noqa: E402
from app.main import app  # noqa: E402
from app.security import hash_password  # noqa: E402
from app.services.refunds import backfill_refunds  # noqa: E402


class RefundsAndPriceLogTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if engine.dialect.name != "sqlite":
            raise unittest.SkipTest("Faqat vaqtinchalik SQLite bazada ishga tushiriladi")
        Base.metadata.create_all(engine)
        with SessionLocal() as db:
            db.add(m.User(username="refadmin", full_name="Ref Admin", role="admin",
                          password_hash=hash_password("p"), is_active=True))
            db.commit()
        cls.c = TestClient(app)
        r = cls.c.post("/auth/login", json={"username": "refadmin", "password": "p"})
        cls.h = {"Authorization": f"Bearer {r.json()['access_token']}"}

    def make(self, name, stock=20, price=100, cost=50):
        r = self.c.post("/products", headers=self.h, json={
            "name": name, "unit": "m2", "price": price, "cost_price": cost, "initial_stock": stock})
        self.assertEqual(r.status_code, 201, r.text)
        return r.json()["id"]

    def sell(self, pid, qty, paid):
        r = self.c.post("/sales", headers=self.h, json={
            "items": [{"product_id": pid, "quantity": qty, "unit": "base"}], "paid_amount": paid,
            "customer_name": "Test mijoz", "customer_phone": "+998900000000"})
        self.assertEqual(r.status_code, 201, r.text)
        return r.json()["id"]

    def refunds(self, sid):
        with SessionLocal() as db:
            return [(e.amount, e.note) for e in db.scalars(select(m.Expense).where(
                m.Expense.type == "refund", m.Expense.note.like(f"%:{sid}]%"))).all()]

    def test_cancel_records_refund_and_zeroes_cost(self):
        pid = self.make("Ref bekor plitka")
        before = self.c.get("/finance/summary", headers=self.h).json()
        sid = self.sell(pid, 3, 300)
        r = self.c.post(f"/sales/{sid}/cancel", headers=self.h, json={"reason": "xato chek"})
        self.assertEqual(r.status_code, 200, r.text)
        self.assertEqual([float(a) for a, _ in self.refunds(sid)], [300.0])
        with SessionLocal() as db:
            self.assertEqual(db.get(m.Sale, sid).total_cost, Decimal(0))
        after = self.c.get("/finance/summary", headers=self.h).json()
        # bekor qilingan chek kassani ham, tushumni ham, tannarxni ham o'zgartirmaydi
        self.assertAlmostEqual(float(after["cash_collected"]), float(before["cash_collected"]), places=2)
        self.assertAlmostEqual(float(after["revenue"]), float(before["revenue"]), places=2)
        self.assertAlmostEqual(float(after["cogs"]), float(before["cogs"]), places=2)
        self.assertAlmostEqual(float(after["refunds"]) - float(before["refunds"]), 300, places=2)
        # Qaytarilgan pul chiqim emas: jurnalda savdo tushumidan ayiriladigan manfiy kirim
        tx = self.c.get("/finance/transactions?type=expense", headers=self.h).json()
        self.assertFalse(any(t["category"] == "Mijozga qaytarilgan pul" for t in tx))
        tx = self.c.get("/finance/transactions?type=income", headers=self.h).json()
        mine = [t for t in tx if t["category"] == "Mijozga qaytarilgan pul" and f"#{sid}" in (t["note"] or "")]
        self.assertEqual([(t["type"], float(t["amount"])) for t in mine], [("income", -300.0)])

        # Tiklanganda qaytarilgan pul yozuvi o'chadi va tannarx qaytadi
        r = self.c.post(f"/sales/{sid}/restore", headers=self.h)
        self.assertEqual(r.status_code, 200, r.text)
        self.assertEqual(self.refunds(sid), [])
        with SessionLocal() as db:
            self.assertEqual(db.get(m.Sale, sid).total_cost, Decimal("150.00"))

    def test_cancelled_order_is_not_debt(self):
        pid = self.make("Ref buyurtma plitka")
        r = self.c.post("/sales", headers=self.h, json={
            "items": [{"product_id": pid, "quantity": 5, "unit": "base"}], "paid_amount": 100,
            "status": "order", "customer_name": "Buyurtma mijozi"})
        self.assertEqual(r.status_code, 201, r.text)
        sid, cid = r.json()["id"], r.json()["customer"]["id"]

        def debt():
            listed = sid in [s["id"] for s in self.c.get("/sales/debts", headers=self.h).json()]
            customer = self.c.get(f"/customers/{cid}", headers=self.h).json()
            return listed, float(customer["total_debt"]), customer["sales_count"]

        self.assertEqual(debt(), (True, 400.0, 1))

        def cash():
            return float(self.c.get("/finance/summary", headers=self.h).json()["cash_collected"])

        with_advance = cash()
        r = self.c.post(f"/sales/{sid}/cancel", headers=self.h, json={"reason": "mijoz olmadi"})
        self.assertEqual(r.status_code, 200, r.text)
        self.assertEqual(debt(), (False, 0.0, 0))

        # Avans kassadan chiqim bo'ladi, bekor qilingan buyurtmaga to'lov olinmaydi
        self.assertEqual([float(a) for a, _ in self.refunds(sid)], [100.0])
        self.assertAlmostEqual(cash(), with_advance - 100, places=2)
        r = self.c.post(f"/sales/{sid}/payments", headers=self.h, json={"amount": 50})
        self.assertEqual(r.status_code, 400)

        # Tiklanganda avans ham qaytadi
        r = self.c.post(f"/sales/{sid}/restore", headers=self.h)
        self.assertEqual(r.status_code, 200, r.text)
        self.assertEqual((r.json()["status"], float(r.json()["paid"])), ("order", 100.0))
        self.assertEqual(self.refunds(sid), [])
        self.assertAlmostEqual(cash(), with_advance, places=2)
        self.assertEqual(debt(), (True, 400.0, 1))

    def test_return_records_cash_refund_only(self):
        pid = self.make("Ref qaytarish plitka")
        sid = self.sell(pid, 4, 300)  # 400 so'mlik, 100 qarz
        r = self.c.post(f"/sales/{sid}/return", headers=self.h, json={
            "items": [{"product_id": pid, "quantity": 2}], "reason": "ortib qoldi"})
        self.assertEqual(r.status_code, 200, r.text)
        # 200 qaytdi: 100 qarzdan ayrildi, 100 naqd qaytarildi
        self.assertEqual([float(a) for a, _ in self.refunds(sid)], [100.0])

    def test_backfill_old_returns_once(self):
        pid = self.make("Ref eski plitka")
        sid = self.sell(pid, 2, 200)
        with SessionLocal() as db:  # eski kod: qaytarishda to'lov o'zgarmagan, yozuv yo'q
            s = db.get(m.Sale, sid)
            s.status, s.total, s.paid = "returned", Decimal(0), Decimal(0)
            s.note = (s.note or "") + " [Qaytarildi: 200 so'm (01.12.2026)]"
            db.commit()
            self.assertGreaterEqual(backfill_refunds(db), 1)
            self.assertEqual(backfill_refunds(db), 0)
        self.assertEqual([float(a) for a, _ in self.refunds(sid)], [200.0])

    def test_backfill_old_cancelled_order_advance(self):
        pid = self.make("Ref eski buyurtma")
        ids = []
        for _ in range(2):
            r = self.c.post("/sales", headers=self.h, json={
                "items": [{"product_id": pid, "quantity": 5, "unit": "base"}], "paid_amount": 150,
                "status": "order", "customer_name": "Eski buyurtmachi"})
            self.assertEqual(r.status_code, 201, r.text)
            ids.append(r.json()["id"])
        sid, active = ids
        with SessionLocal() as db:  # eski kod: avans "paid" da qolgan, chiqim yozilmagan
            s = db.get(m.Sale, sid)
            s.status = "cancelled"
            s.note = "[Buyurtma bekor qilindi: Admin (05.12.2026) — sabab: olmadi]"
            db.commit()
            self.assertEqual(backfill_refunds(db), 1)
            self.assertEqual(backfill_refunds(db), 0)
            self.assertEqual(db.get(m.Sale, sid).paid, Decimal(0))
            self.assertEqual(db.get(m.Sale, active).paid, Decimal(150))
            e = db.scalar(select(m.Expense).where(m.Expense.note.like(f"%:{sid}]%")))
            self.assertEqual((e.amount, e.created_at.strftime("%d.%m.%Y")), (Decimal(150), "05.12.2026"))
        self.assertEqual(self.refunds(active), [])
        # Tiklansa avans qaytadi
        r = self.c.post(f"/sales/{sid}/restore", headers=self.h)
        self.assertEqual((r.status_code, float(r.json()["paid"])), (200, 150.0))
        self.assertEqual(self.refunds(sid), [])

    def test_return_period_is_the_one_printed_on_receipt(self):
        pid = self.make("Ref muddat plitka", stock=500)

        def try_return(days_ago, note):
            sid = self.sell(pid, 2, 200)
            with SessionLocal() as db:
                s = db.get(m.Sale, sid)
                s.note, s.created_at = note, m.get_server_now() - timedelta(days=days_ago)
                db.commit()
            r = self.c.post(f"/sales/{sid}/return", headers=self.h, json={
                "items": [{"product_id": pid, "quantity": 1}], "reason": "muddat"})
            return r.status_code, r.text

        for n in (3, 14, 30, 45):
            note = f"[Chegirma: 5 000 so‘m] [Qaytarish: {n} kun]"
            self.assertEqual(try_return(n, note)[0], 200, n)
            code, text = try_return(n + 1, note)
            self.assertEqual(code, 400, n)
            self.assertIn(f"{n} kun", text)
        # Muddat yozilmagan eski chek: chekda 14 kun chop etiladi
        self.assertEqual(try_return(14, None)[0], 200)
        self.assertEqual(try_return(15, None)[0], 400)

    def test_missing_currency_rate_is_not_stored_as_one(self):
        pid = self.make("Ref kurs plitka")
        body = {"items": [{"product_id": pid, "quantity": 1}], "paid_amount": 100}
        r = self.c.post("/sales", headers=self.h, json=body)
        self.assertEqual((r.status_code, r.json()["currency_rate"]), (201, None))
        r = self.c.post("/sales", headers=self.h, json={**body, "currency_rate": 12119})
        self.assertEqual(float(r.json()["currency_rate"]), 12119)

    def test_price_history(self):
        pid = self.make("Ref narx plitka", price=90172.5, cost=81756.4)
        r = self.c.patch(f"/products/{pid}", headers=self.h, json={"price": 95000})
        self.assertEqual(r.status_code, 200, r.text)
        r = self.c.post("/stock/purchase", headers=self.h, json={
            "product_id": pid, "quantity": 20, "unit_cost": 70000})
        self.assertEqual(r.status_code, 201, r.text)
        hist = self.c.get(f"/products/{pid}/price-history", headers=self.h).json()
        fields = [(h["field"], h["source"]) for h in hist]
        self.assertIn(("price", "edit"), fields)
        self.assertIn(("cost_price", "purchase"), fields)
        edit = next(h for h in hist if h["field"] == "price")
        self.assertEqual((edit["old_value"], edit["new_value"]), (90172.5, 95000.0))
        self.assertEqual(edit["user_name"], "Ref Admin")
        all_rows = self.c.get("/products/price-history", headers=self.h).json()
        self.assertTrue(any(h["product_id"] == pid for h in all_rows))


if __name__ == "__main__":
    unittest.main()
