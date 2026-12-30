"""Xavfsizlik tekshiruvi tuzatishlari: ochiq /setup-db yo'q, yetkazishni faqat haydovchi oladi,
o'chirilgan studiya yopiq, bir oflayn savdo ikki marta yozilmaydi."""
import os
import tempfile
import unittest

os.environ.setdefault("DATABASE_URL", "sqlite:///" + os.path.join(tempfile.mkdtemp(), "privacy.db"))
os.environ.setdefault("ADMIN_PASSWORD", "admin-test-123")

from fastapi.testclient import TestClient  # noqa: E402

from app import brand  # noqa: E402
from app import models as m  # noqa: E402
from app.database import Base, SessionLocal, engine  # noqa: E402
from app.main import app  # noqa: E402
from app.security import hash_password  # noqa: E402


class PrivacyFixesTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        Base.metadata.create_all(engine)
        with SessionLocal() as db:
            db.add_all([m.User(username=u, full_name=u, role=r, password_hash=hash_password("p"), is_active=True)
                        for u, r in (("padmin", "admin"), ("pkassir", "kassir"), ("pishchi", "ishchi"),
                                     ("phay", "haydovchi"))])
            db.commit()
        cls.c = TestClient(app)

        def login(u):
            t = cls.c.post("/auth/login", json={"username": u, "password": "p"}).json()["access_token"]
            return {"Authorization": f"Bearer {t}"}
        cls.h, cls.k, cls.w, cls.d = login("padmin"), login("pkassir"), login("pishchi"), login("phay")

    def test_setup_db_removed(self):
        self.assertEqual(self.c.get("/setup-db").status_code, 404)

    def test_only_driver_accepts_delivery(self):
        for h in (self.h, self.k, self.w):
            self.assertEqual(self.c.post("/deliveries/1/accept", headers=h).status_code, 403)
        self.assertEqual(self.c.post("/deliveries/999999/accept", headers=self.d).status_code, 404)

    def test_studio_closed_when_disabled(self):
        old = getattr(brand, "STUDIO_ENABLED", True)
        try:
            brand.STUDIO_ENABLED = False
            self.assertEqual(self.c.get("/studio/designs", headers=self.h).status_code, 404)
            brand.STUDIO_ENABLED = True
            self.assertNotEqual(self.c.get("/studio/designs", headers=self.h).status_code, 404)
        finally:
            brand.STUDIO_ENABLED = old

    def test_offline_sale_resent_is_not_duplicated(self):
        p = self.c.post("/products", headers=self.h, json={"name": "Oflayn kafel", "unit": "m2", "price": 100,
                                                            "cost_price": 50, "initial_stock": 5}).json()
        body = {"items": [{"product_id": p["id"], "quantity": 5}], "paid_amount": 500, "offline_id": "dev1-abc-001"}
        r1 = self.c.post("/sales", headers=self.k, json=body)
        self.assertEqual(r1.status_code, 201, r1.text)
        # Qoldiq endi 0: takroriy yuborish rad etilmasligi va yangi chek yaratmasligi kerak
        r2 = self.c.post("/sales", headers=self.k, json=body)
        self.assertIn(r2.status_code, (200, 201), r2.text)
        self.assertEqual(r2.json()["id"], r1.json()["id"])
        with SessionLocal() as db:
            self.assertEqual(db.query(m.Sale).filter(m.Sale.id == r1.json()["id"]).count(), 1)
            mv = db.query(m.StockMovement).filter_by(ref_type="sale", ref_id=r1.json()["id"]).count()
            self.assertEqual(mv, 1)
            self.assertEqual(float(db.get(m.Product, p["id"]).stock), 0.0)


if __name__ == "__main__":
    unittest.main()
