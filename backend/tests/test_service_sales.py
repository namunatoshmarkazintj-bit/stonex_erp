"""Xizmatlar (kesish, faska...) sotilganda ombor qoldig'i o'zgarmasligi."""
import os
import tempfile
import unittest

os.environ.setdefault("DATABASE_URL", "sqlite:///" + os.path.join(tempfile.mkdtemp(), "svcsales.db"))
os.environ.setdefault("ADMIN_PASSWORD", "admin-test-123")

from fastapi.testclient import TestClient  # noqa: E402

from app import models as m  # noqa: E402
from app.database import Base, SessionLocal, engine, ensure_service_products  # noqa: E402
from app.main import app  # noqa: E402
from app.security import hash_password  # noqa: E402


class ServiceSalesTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if engine.dialect.name != "sqlite":
            raise unittest.SkipTest("Faqat vaqtinchalik SQLite bazada ishga tushiriladi")
        Base.metadata.create_all(engine)
        with SessionLocal() as db:
            db.add(m.User(username="svcsale", full_name="S", role="admin",
                          password_hash=hash_password("p"), is_active=True))
            db.commit()
        ensure_service_products()
        ensure_service_products()  # ikkinchi chaqiruv takroriy mahsulot yaratmaydi
        cls.c = TestClient(app)
        r = cls.c.post("/auth/login", json={"username": "svcsale", "password": "p"})
        cls.h = {"Authorization": f"Bearer {r.json()['access_token']}"}

    def products(self):
        return self.c.get("/products", headers=self.h).json()

    def by_sku(self, sku):
        return next(p for p in self.products() if p["sku"] == sku)

    def test_service_products_created_once(self):
        skus = [p["sku"] for p in self.products() if (p["sku"] or "").startswith("SRV-")]
        self.assertEqual(len(skus), len(set(skus)))
        self.assertIn("SRV-CUT-M2", skus)
        self.assertEqual(self.by_sku("SRV-CHAMFER")["category"], "Xizmat")

    def test_service_sale_does_not_touch_stock(self):
        tile = self.c.post("/products", headers=self.h, json={
            "name": "Test plitka", "unit": "m2", "price": 100, "cost_price": 50,
            "initial_stock": 10}).json()
        cut = self.by_sku("SRV-CUT-M2")
        r = self.c.post("/sales", headers=self.h, json={
            "items": [
                {"product_id": cut["id"], "quantity": 5, "unit": "base", "price": 15000},
                {"product_id": tile["id"], "quantity": 2, "unit": "base"},
            ],
            "paid_amount": 75200})
        self.assertEqual(r.status_code, 201, r.text)
        sale = r.json()
        self.assertEqual(float(self.by_sku("SRV-CUT-M2")["stock"]), 0)
        self.assertEqual(float(next(p for p in self.products() if p["id"] == tile["id"])["stock"]), 8)

        no_reason = self.c.post(f"/sales/{sale['id']}/cancel", headers=self.h)
        self.assertEqual(no_reason.status_code, 400)
        blank = self.c.post(f"/sales/{sale['id']}/cancel", headers=self.h, json={"reason": "  "})
        self.assertEqual(blank.status_code, 400)
        cancel = self.c.post(f"/sales/{sale['id']}/cancel", headers=self.h, json={"reason": "Xato kiritilgan"})
        self.assertIn(cancel.status_code, (200, 201), cancel.text)
        self.assertIn("Xato kiritilgan", cancel.json().get("note") or "")
        self.assertEqual(float(self.by_sku("SRV-CUT-M2")["stock"]), 0)
        self.assertEqual(float(next(p for p in self.products() if p["id"] == tile["id"])["stock"]), 10)

    def test_below_cost_sale_rejected(self):
        tile = self.c.post("/products", headers=self.h, json={
            "name": "Tannarx Kafel", "unit": "m2", "price": 120000, "cost_price": 90000,
            "initial_stock": 20}).json()
        # Tannarxdan past narx rad etiladi
        bad = self.c.post("/sales", headers=self.h, json={
            "items": [{"product_id": tile["id"], "quantity": 2, "unit": "base", "price": 85000}],
            "paid_amount": 170000})
        self.assertEqual(bad.status_code, 400)
        self.assertIn("tannarx", bad.json()["detail"].lower())

        # Tannarxning o'zida sotishga ruxsat beriladi
        ok = self.c.post("/sales", headers=self.h, json={
            "items": [{"product_id": tile["id"], "quantity": 2, "unit": "base", "price": 90000}],
            "paid_amount": 180000})
        self.assertEqual(ok.status_code, 201, ok.text)


if __name__ == "__main__":
    unittest.main()
