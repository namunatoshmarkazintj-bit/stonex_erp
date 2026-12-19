"""Kassada qalamcha bilan narx o'zgartirish: asl narx saqlanadi, oshirilsa faqat rahbariyatga xabar."""
import os
import tempfile
import unittest

os.environ.setdefault("DATABASE_URL", "sqlite:///" + os.path.join(tempfile.mkdtemp(), "manualprice.db"))
os.environ.setdefault("ADMIN_PASSWORD", "admin-test-123")

from fastapi.testclient import TestClient  # noqa: E402

from app import models as m  # noqa: E402
from app.database import Base, SessionLocal, engine  # noqa: E402
from app.main import app  # noqa: E402
from app.security import hash_password  # noqa: E402


class ManualPriceTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if engine.dialect.name != "sqlite":
            raise unittest.SkipTest("Faqat vaqtinchalik SQLite bazada ishga tushiriladi")
        Base.metadata.create_all(engine)
        with SessionLocal() as db:
            for name, role in (("mp_admin", "admin"), ("mp_kassir", "kassir")):
                db.add(m.User(username=name, full_name=name, role=role,
                              password_hash=hash_password("p"), is_active=True))
            db.commit()
        cls.c = TestClient(app)
        cls.admin, cls.cashier = cls.login("mp_admin"), cls.login("mp_kassir")
        cls.tile = cls.c.post("/products", headers=cls.admin, json={
            "name": "Narx plitka", "unit": "m2", "price": 100000, "cost_price": 50000,
            "initial_stock": 100}).json()

    @classmethod
    def login(cls, name):
        r = cls.c.post("/auth/login", json={"username": name, "password": "p"})
        return {"Authorization": f"Bearer {r.json()['access_token']}"}

    def sell(self, price, **extra):
        r = self.c.post("/sales", headers=self.cashier, json={
            "items": [{"product_id": self.tile["id"], "quantity": 2, "price": price, **extra}],
            "paid_amount": price * 2})
        self.assertEqual(r.status_code, 201, r.text)
        return r.json()

    def alerts(self, headers):
        r = self.c.get("/notifications", headers=headers, params={"limit": 100})
        self.assertEqual(r.status_code, 200, r.text)
        return [n for n in r.json() if n["kind"] == "price_up"]

    def test_manual_price(self):
        before = len(self.alerts(self.admin))
        low = self.sell(90000, manual_price=90000)
        self.assertEqual(float(low["total"]), 180000)
        self.sell(100000)
        self.assertEqual(len(self.alerts(self.admin)), before)

        high = self.sell(120000, manual_price=120000)
        self.assertEqual(float(high["total"]), 240000)
        self.assertFalse(high["note"])  # chekda iz qolmaydi
        alerts = self.alerts(self.admin)
        self.assertEqual(len(alerts), before + 1)
        self.assertIn("100 000 dan 120 000", alerts[0]["message"])
        self.assertIn("2 m2, jami +40 000", alerts[0]["message"])

        # Kassir xabarni ko'rmaydi va o'qilgan deb belgilay olmaydi
        self.assertEqual(self.alerts(self.cashier), [])
        self.c.put("/notifications/read-all", headers=self.cashier)
        r = self.c.put(f"/notifications/{alerts[0]['id']}/read", headers=self.cashier)
        self.assertEqual(r.status_code, 404)
        self.assertFalse(self.alerts(self.admin)[0]["is_read"])

        p = next(x for x in self.c.get("/products", headers=self.admin).json()
                 if x["id"] == self.tile["id"])
        self.assertEqual(float(p["price"]), 100000)

    def test_below_cost_blocked(self):
        item = {"product_id": self.tile["id"], "quantity": 1, "price": 49999}
        body = {"items": [item], "paid_amount": 49999}
        r = self.c.post("/sales", headers=self.cashier, json=body)
        self.assertEqual(r.status_code, 400, r.text)
        self.assertIn("tannarxdan past", r.json()["detail"])
        self.assertNotIn("50000", r.json()["detail"])  # tannarx kassirga oshkor qilinmaydi

        self.sell(50000)  # tannarxning o'zida mumkin

        # Oflaynda sotib bo'lingan savdo yo'qolmaydi
        r = self.c.post("/sales", headers=self.cashier,
                        json={**body, "created_at": "2026-12-01T10:00:00"})
        self.assertEqual(r.status_code, 201, r.text)


if __name__ == "__main__":
    unittest.main()
