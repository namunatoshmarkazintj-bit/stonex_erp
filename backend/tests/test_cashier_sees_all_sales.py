"""Kassir hamma xodimlarning cheklarini ko'radi (raqamlarda bo'shliq ko'rinmasin)."""
import os
import tempfile
import unittest

os.environ.setdefault("DATABASE_URL", "sqlite:///" + os.path.join(tempfile.mkdtemp(), "cashier.db"))
os.environ.setdefault("ADMIN_PASSWORD", "admin-test-123")

from fastapi.testclient import TestClient  # noqa: E402

from app import models as m  # noqa: E402
from app.database import Base, SessionLocal, engine  # noqa: E402
from app.main import app  # noqa: E402
from app.security import hash_password  # noqa: E402


class CashierSeesAllSalesTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if engine.dialect.name != "sqlite":
            raise unittest.SkipTest("Faqat vaqtinchalik SQLite bazada ishga tushiriladi")
        Base.metadata.create_all(engine)
        with SessionLocal() as db:
            for name, role in (("csadmin", "admin"), ("cskassir", "kassir"), ("cskassir2", "kassir")):
                db.add(m.User(username=name, full_name=name, role=role,
                              password_hash=hash_password("p"), is_active=True))
            db.commit()
        cls.c = TestClient(app)

    def h(self, name):
        t = self.c.post("/auth/login", json={"username": name, "password": "p"}).json()["access_token"]
        return {"Authorization": f"Bearer {t}"}

    def test_cashier_sees_sales_of_admin_and_other_cashiers(self):
        admin, k1, k2 = self.h("csadmin"), self.h("cskassir"), self.h("cskassir2")
        pid = self.c.post("/products", headers=admin, json={
            "name": "Ro'yxat tovari", "unit": "m2", "price": 100, "cost_price": 50, "initial_stock": 50}).json()["id"]

        def sell(h):
            r = self.c.post("/sales", headers=h, json={
                "items": [{"product_id": pid, "quantity": 1, "unit": "base"}], "paid_amount": 100})
            self.assertEqual(r.status_code, 201, r.text)
            return r.json()["id"]
        ids = [sell(k1), sell(admin), sell(k2), sell(k1)]
        for h in (k1, k2, admin):
            got = [s["id"] for s in self.c.get("/sales", headers=h).json()]
            self.assertTrue(set(ids) <= set(got), got)
        names = {s["id"]: s.get("cashier_name") for s in self.c.get("/sales", headers=k1).json()}
        self.assertEqual(names[ids[1]], "csadmin")


if __name__ == "__main__":
    unittest.main()
