"""Maxfiylik (moliya ruxsatlari, tannarx) va buyurtma topshirishdagi qoldiq tekshiruvi."""
import os
import tempfile
import unittest
from decimal import Decimal

os.environ.setdefault("DATABASE_URL", "sqlite:///" + os.path.join(tempfile.mkdtemp(), "privacy.db"))
os.environ.setdefault("ADMIN_PASSWORD", "admin-test-123")

from fastapi.testclient import TestClient  # noqa: E402

from app import models as m  # noqa: E402
from app.database import Base, SessionLocal, engine  # noqa: E402
from app.main import app  # noqa: E402
from app.routers.settings import DEFAULT_ROLE_PERMISSIONS  # noqa: E402
from app.security import hash_password  # noqa: E402


class PrivacyTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if engine.dialect.name != "sqlite":
            raise unittest.SkipTest("Faqat vaqtinchalik SQLite bazada ishga tushiriladi")
        Base.metadata.create_all(engine)
        with SessionLocal() as db:
            db.add(m.User(username="pvadmin", full_name="Pv Admin", role="admin",
                          password_hash=hash_password("p"), is_active=True))
            db.add(m.User(username="pvcash", full_name="Pv Kassir", role="kassir",
                          password_hash=hash_password("p"), is_active=True))
            db.commit()
        cls.c = TestClient(app)
        cls.h = cls._login("pvadmin")
        cls.hc = cls._login("pvcash")

    @classmethod
    def _login(cls, username):
        r = cls.c.post("/auth/login", json={"username": username, "password": "p"})
        return {"Authorization": f"Bearer {r.json()['access_token']}"}

    def set_cashier(self, **perms):
        all_perms = {k: dict(v) for k, v in DEFAULT_ROLE_PERMISSIONS.items()}
        all_perms["kassir"].update(perms)
        r = self.c.post("/settings/permissions", headers=self.h, json={"permissions": all_perms})
        self.assertEqual(r.status_code, 200, r.text)

    def tearDown(self):
        self.set_cashier()  # standart ruxsatlarga qaytarish

    def test_cashier_without_cost_permission_gets_no_cost_or_profit(self):
        self.set_cashier(finance=True, view_cost_price=False)
        s = self.c.get("/finance/summary", headers=self.hc).json()
        self.assertTrue(s["cost_hidden"])
        for k in ("cogs", "gross_profit", "net_profit", "stock_cost_value"):
            self.assertEqual(float(s[k]), 0, k)
        mc = self.c.get("/finance/monthly-comparison", headers=self.hc).json()
        self.assertEqual(float(mc["current"]["cogs"]), 0)
        self.assertEqual(float(mc["current"]["net_profit"]), 0)
        for group in ("categories", "products", "payment"):
            rows = self.c.get(f"/finance/revenue-breakdown?group_by={group}", headers=self.hc).json()
            self.assertTrue(all(float(r["profit"]) == 0 for r in rows), group)
        # Admin hammasini ko'radi
        self.assertFalse(self.c.get("/finance/summary", headers=self.h).json()["cost_hidden"])

    def test_finance_switched_off_is_enforced_by_server(self):
        self.set_cashier(finance=False, dashboard=False)
        for path in ("/finance/summary", "/finance/transactions", "/finance/monthly-comparison",
                     "/finance/revenue-breakdown", "/finance/export", "/expenses"):
            self.assertEqual(self.c.get(path, headers=self.hc).status_code, 403, path)
        r = self.c.post("/finance/transactions", headers=self.hc, json={
            "type": "expense", "category": "x", "amount": 1000, "payment_method": "cash"})
        self.assertEqual(r.status_code, 403)
        # Admin ishlayveradi
        self.assertEqual(self.c.get("/finance/transactions", headers=self.h).status_code, 200)

    def test_export_has_no_wrong_brand_name(self):
        r = self.c.get("/finance/export", headers=self.h)
        self.assertEqual(r.status_code, 200)
        self.assertNotIn("StoneX ERP", r.text)


class FulfillStockTest(unittest.TestCase):
    """Buyurtma topshirilganda bir mahsulotning hamma qatorlari birga tekshiriladi."""

    @classmethod
    def setUpClass(cls):
        Base.metadata.create_all(engine)
        with SessionLocal() as db:
            if not db.query(m.User).filter_by(username="ffadmin").first():
                db.add(m.User(username="ffadmin", full_name="Ff Admin", role="admin",
                              password_hash=hash_password("p"), is_active=True))
                db.commit()
        cls.c = TestClient(app)
        r = cls.c.post("/auth/login", json={"username": "ffadmin", "password": "p"})
        cls.h = {"Authorization": f"Bearer {r.json()['access_token']}"}

    def test_two_lines_cannot_exceed_stock_on_fulfill(self):
        pid = self.c.post("/products", headers=self.h, json={
            "name": "Ff plitka", "unit": "m2", "price": 100, "cost_price": 50, "initial_stock": 10}).json()["id"]
        order = self.c.post("/sales", headers=self.h, json={
            "items": [{"product_id": pid, "quantity": 6, "unit": "base"}],
            "paid_amount": 0, "status": "order", "customer_name": "Ff", "customer_phone": "+998900000555"})
        self.assertEqual(order.status_code, 201, order.text)
        sid = order.json()["id"]
        # Buyurtma qilingandan keyin qoldiq boshqa chek bilan kamaydi (zaxira hisobga olinmagan eski holat)
        with SessionLocal() as db:
            db.get(m.Product, pid).stock = Decimal(5)
            db.commit()
        r = self.c.post(f"/sales/{sid}/fulfill", headers=self.h, json={})
        self.assertEqual(r.status_code, 400, r.text)
        with SessionLocal() as db:
            self.assertEqual(db.get(m.Product, pid).stock, Decimal(5))
            self.assertEqual(db.get(m.Sale, sid).status, "order")


if __name__ == "__main__":
    unittest.main()
