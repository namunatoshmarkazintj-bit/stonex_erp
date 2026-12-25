"""Qaytarishda savdo tannarxi ham kamayishi va eski yozuvlarni tuzatish testlari (SQLite)."""
import os
import tempfile
import unittest
from datetime import timedelta
from decimal import Decimal

os.environ.setdefault("DATABASE_URL", "sqlite:///" + os.path.join(tempfile.mkdtemp(), "retcost.db"))
os.environ.setdefault("ADMIN_PASSWORD", "admin-test-123")

from fastapi.testclient import TestClient  # noqa: E402

from app import models as m  # noqa: E402
from app.database import Base, SessionLocal, engine  # noqa: E402
from app.main import app  # noqa: E402
from app.security import hash_password  # noqa: E402


class ReturnCostTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if engine.dialect.name != "sqlite":
            raise unittest.SkipTest("Faqat vaqtinchalik SQLite bazada ishga tushiriladi")
        Base.metadata.create_all(engine)
        with SessionLocal() as db:
            db.add(m.User(username="retcost", full_name="R", role="admin",
                          password_hash=hash_password("p"), is_active=True))
            db.commit()
        cls.c = TestClient(app)
        r = cls.c.post("/auth/login", json={"username": "retcost", "password": "p"})
        cls.h = {"Authorization": f"Bearer {r.json()['access_token']}"}

    def _sale_with_return(self, name):
        pid = self.c.post("/products", headers=self.h, json={
            "name": name, "unit": "dona", "price": 50000, "cost_price": 30000,
            "initial_stock": 100}).json()["id"]
        sale = self.c.post("/sales", headers=self.h, json={
            "items": [{"product_id": pid, "quantity": 10, "unit": "base"}],
            "paid_amount": 500000})
        self.assertEqual(sale.status_code, 201, sale.text)
        sid = sale.json()["id"]
        r = self.c.post(f"/sales/{sid}/return", headers=self.h, json={
            "items": [{"product_id": pid, "quantity": 3}], "reason": "test"})
        self.assertEqual(r.status_code, 200, r.text)
        return sid

    def _total_cost(self, sid):
        with SessionLocal() as db:
            return db.get(m.Sale, sid).total_cost

    def test_return_period_is_the_one_printed_on_receipt(self):
        pid = self.c.post("/products", headers=self.h, json={
            "name": "Muddat plitka", "unit": "dona", "price": 100, "cost_price": 50,
            "initial_stock": 500}).json()["id"]

        def try_return(days_ago, note):
            r = self.c.post("/sales", headers=self.h, json={
                "items": [{"product_id": pid, "quantity": 2, "unit": "base"}], "paid_amount": 200})
            self.assertEqual(r.status_code, 201, r.text)
            sid = r.json()["id"]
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

    def test_return_reduces_total_cost(self):
        sid = self._sale_with_return("Qaytish tannarx")
        # 10 x 30 000 = 300 000; 3 dona qaytdi -> 7 x 30 000 = 210 000
        self.assertEqual(self._total_cost(sid), Decimal("210000.00"))
        with SessionLocal() as db:
            self.assertEqual(db.get(m.Sale, sid).total, Decimal("350000.00"))

    def test_maintenance_fixes_old_records_once(self):
        sid = self._sale_with_return("Eski xato")
        with SessionLocal() as db:  # eski xatoni takrorlaymiz: tannarx qaytishdan oldingidek qolgan
            db.get(m.Sale, sid).total_cost = Decimal("300000.00")
            db.commit()

        dry = self.c.post("/maintenance/recalc-return-costs", headers=self.h).json()
        self.assertFalse(dry["applied"])
        self.assertIn(sid, [s["sale_id"] for s in dry["savdolar"]])
        self.assertEqual(self._total_cost(sid), Decimal("300000.00"))  # ko'rish rejimi hech narsa yozmaydi

        done = self.c.post("/maintenance/recalc-return-costs?apply=true", headers=self.h).json()
        self.assertTrue(done["applied"])
        self.assertEqual(self._total_cost(sid), Decimal("210000.00"))

        again = self.c.post("/maintenance/recalc-return-costs?apply=true", headers=self.h).json()
        self.assertEqual(again["tuzatildi"], 0)

    def test_maintenance_requires_admin(self):
        r = self.c.post("/maintenance/recalc-return-costs")
        self.assertEqual(r.status_code, 401)


if __name__ == "__main__":
    unittest.main()
