"""Xaridlar oynasi: eski xaridlar ko'p savdo harakatlari orasida yo'qolib qolmaydi; o'chirish iz qoldiradi."""
import os
import tempfile
import unittest
from decimal import Decimal

os.environ.setdefault("DATABASE_URL", "sqlite:///" + os.path.join(tempfile.mkdtemp(), "purch.db"))
os.environ.setdefault("ADMIN_PASSWORD", "admin-test-123")

from fastapi.testclient import TestClient  # noqa: E402

from app import models as m  # noqa: E402
from app.database import Base, SessionLocal, engine  # noqa: E402
from app.main import app  # noqa: E402
from app.security import hash_password  # noqa: E402


class PurchasesVisibilityTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        Base.metadata.create_all(engine)
        with SessionLocal() as db:
            db.add(m.User(username="padmin", full_name="Ombor admin", role="admin",
                          password_hash=hash_password("p"), is_active=True))
            db.commit()
        cls.c = TestClient(app)
        t = cls.c.post("/auth/login", json={"username": "padmin", "password": "p"}).json()["access_token"]
        cls.h = {"Authorization": f"Bearer {t}"}
        r = cls.c.post("/products", headers=cls.h, json={"name": "Krea 044", "unit": "m2", "price": 100,
                                                          "cost_price": 50, "initial_stock": 0})
        cls.pid = r.json()["id"]

    def purchase(self, qty):
        r = self.c.post("/stock/purchase", headers=self.h, json={
            "product_id": self.pid, "quantity": qty, "unit_cost": 50, "supplier": "Toshkent Kafel"})
        self.assertEqual(r.status_code, 201, r.text)
        return r.json()["id"]

    def test_old_purchase_survives_many_sales(self):
        old = self.purchase(1000)
        # 600 ta savdo harakati (eski «oxirgi 500 ta» chegarasidan ko'p)
        with SessionLocal() as db:
            db.add_all([m.StockMovement(product_id=self.pid, qty_delta=Decimal("-1"), kind=m.MV_SALE)
                        for _ in range(600)])
            db.commit()
        allm = self.c.get("/stock/movements", headers=self.h).json()
        self.assertNotIn(old, [x["id"] for x in allm])  # eski usulda ko'rinmasdi — xato shu edi
        only = self.c.get("/stock/movements", headers=self.h, params={"kind": "purchase", "limit": 5000}).json()
        self.assertIn(old, [x["id"] for x in only])
        self.assertTrue(all(x["kind"] == "purchase" for x in only))

    def test_delete_leaves_a_trace(self):
        mid = self.purchase(5)
        self.assertEqual(self.c.delete(f"/stock/movements/{mid}", headers=self.h).status_code, 204)
        notes = self.c.get("/notifications", headers=self.h, params={"limit": 100}).json()
        n = next(x for x in notes if x["title"] == "Xarid o‘chirildi")
        self.assertIn("Ombor admin", n["message"])
        self.assertIn("Krea 044", n["message"])
        self.assertIn("Toshkent Kafel", n["message"])

    def test_clean_all_leaves_a_trace(self):
        self.purchase(3)
        r = self.c.post("/stock/clean-purchases", headers=self.h)
        self.assertEqual(r.status_code, 200, r.text)
        notes = self.c.get("/notifications", headers=self.h, params={"limit": 100}).json()
        n = next(x for x in notes if x["title"] == "Barcha xaridlar o‘chirildi")
        self.assertIn("Ombor admin", n["message"])


if __name__ == "__main__":
    unittest.main()
