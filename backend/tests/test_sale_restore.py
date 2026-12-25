"""Xato bekor qilingan chekni tiklash."""
import os
import tempfile
import unittest

os.environ.setdefault("DATABASE_URL", "sqlite:///" + os.path.join(tempfile.mkdtemp(), "restore.db"))
os.environ.setdefault("ADMIN_PASSWORD", "admin-test-123")

from fastapi.testclient import TestClient  # noqa: E402

from app import models as m  # noqa: E402
from app.database import Base, SessionLocal, engine  # noqa: E402
from app.main import app  # noqa: E402
from app.security import hash_password  # noqa: E402


class SaleRestoreTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if engine.dialect.name != "sqlite":
            raise unittest.SkipTest("Faqat vaqtinchalik SQLite bazada ishga tushiriladi")
        Base.metadata.create_all(engine)
        with SessionLocal() as db:
            for username, role in (("rstadmin", "admin"), ("rstkassir", "kassir")):
                db.add(m.User(username=username, full_name=username, role=role,
                              password_hash=hash_password("p"), is_active=True))
            db.commit()
        cls.c = TestClient(app)
        cls.h = cls.auth("rstadmin")

    @classmethod
    def auth(cls, username):
        r = cls.c.post("/auth/login", json={"username": username, "password": "p"})
        return {"Authorization": f"Bearer {r.json()['access_token']}"}

    def make(self, name, stock):
        return self.c.post("/products", headers=self.h, json={
            "name": name, "unit": "m2", "price": 100, "cost_price": 50,
            "initial_stock": stock}).json()["id"]

    def stock(self, pid):
        return float(next(p for p in self.c.get("/products", headers=self.h).json() if p["id"] == pid)["stock"])

    def test_restore_completed_sale(self):
        pid = self.make("Tiklash plitka", 10)
        sale = self.c.post("/sales", headers=self.h, json={
            "items": [{"product_id": pid, "quantity": 3, "unit": "base"}], "paid_amount": 300}).json()
        self.c.post(f"/sales/{sale['id']}/cancel", headers=self.h, json={"reason": "bilmasdan"})
        self.assertEqual(self.stock(pid), 10)

        self.assertEqual(self.c.post(f"/sales/{sale['id']}/restore", headers=self.auth("rstkassir")).status_code, 403)
        r = self.c.post(f"/sales/{sale['id']}/restore", headers=self.h)
        self.assertEqual(r.status_code, 200, r.text)
        out = r.json()
        self.assertEqual(out["status"], "completed")
        self.assertEqual(float(out["total"]), 300)
        self.assertEqual(float(out["paid"]), 300)
        self.assertNotIn("[Bekor qilindi:", out["note"] or "")
        self.assertIn("[Tiklandi:", out["note"] or "")
        self.assertEqual(self.stock(pid), 7)
        self.assertEqual(self.c.post(f"/sales/{sale['id']}/restore", headers=self.h).status_code, 400)

    def test_cancelled_order_is_not_debt(self):
        pid = self.make("Buyurtma plitka", 10)
        r = self.c.post("/sales", headers=self.h, json={
            "items": [{"product_id": pid, "quantity": 5, "unit": "base"}], "paid_amount": 100,
            "status": "order", "customer_name": "Buyurtma mijozi"})
        self.assertEqual(r.status_code, 201, r.text)
        sid, cid = r.json()["id"], r.json()["customer"]["id"]

        def debt():
            listed = sid in [s["id"] for s in self.c.get("/sales/debts", headers=self.h).json()]
            customer = self.c.get(f"/customers/{cid}", headers=self.h).json()
            return listed, float(customer["total_debt"])

        self.assertEqual(debt(), (True, 400.0))
        r = self.c.post(f"/sales/{sid}/cancel", headers=self.h, json={"reason": "mijoz olmadi"})
        self.assertEqual(r.status_code, 200, r.text)
        self.assertEqual(debt(), (False, 0.0))

    def test_restore_blocked_when_stock_used(self):
        pid = self.make("Ishlatilgan plitka", 5)
        sale = self.c.post("/sales", headers=self.h, json={
            "items": [{"product_id": pid, "quantity": 5, "unit": "base"}], "paid_amount": 500}).json()
        self.c.post(f"/sales/{sale['id']}/cancel", headers=self.h, json={"reason": "bilmasdan"})
        self.c.post("/sales", headers=self.h, json={
            "items": [{"product_id": pid, "quantity": 4, "unit": "base"}], "paid_amount": 400})
        r = self.c.post(f"/sales/{sale['id']}/restore", headers=self.h)
        self.assertEqual(r.status_code, 400)
        self.assertEqual(self.stock(pid), 1)


if __name__ == "__main__":
    unittest.main()
