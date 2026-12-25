"""Bloklangan mijozga savdo va buyurtma qilib bo'lmaydi; bloklashni faqat admin qiladi."""
import os
import tempfile
import unittest
from datetime import timedelta

os.environ.setdefault("DATABASE_URL", "sqlite:///" + os.path.join(tempfile.mkdtemp(), "block.db"))
os.environ.setdefault("ADMIN_PASSWORD", "admin-test-123")

from fastapi.testclient import TestClient  # noqa: E402

from app import models as m  # noqa: E402
from app.database import Base, SessionLocal, engine  # noqa: E402
from app.main import app  # noqa: E402
from app.security import hash_password  # noqa: E402


class CustomerBlockTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if engine.dialect.name != "sqlite":
            raise unittest.SkipTest("Faqat vaqtinchalik SQLite bazada ishga tushiriladi")
        Base.metadata.create_all(engine)
        with SessionLocal() as db:
            for name, role in (("blkadmin", "admin"), ("blkkassir", "kassir")):
                db.add(m.User(username=name, full_name=name, role=role,
                              password_hash=hash_password("p"), is_active=True))
            db.commit()
        cls.c = TestClient(app)

        def login(u):
            r = cls.c.post("/auth/login", json={"username": u, "password": "p"})
            return {"Authorization": f"Bearer {r.json()['access_token']}"}

        cls.admin, cls.kassir = login("blkadmin"), login("blkkassir")
        cls.pid = cls.c.post("/products", headers=cls.admin, json={
            "name": "Blok kafel", "unit": "m2", "price": 100, "cost_price": 50,
            "initial_stock": 100}).json()["id"]

    def new_customer(self, name, phone):
        r = self.c.post("/customers", headers=self.kassir, json={"name": name, "phone": phone})
        self.assertEqual(r.status_code, 201, r.text)
        return r.json()["id"]

    def sell(self, h=None, paid=100, **customer):
        return self.c.post("/sales", headers=h or self.kassir, json={
            "items": [{"product_id": self.pid, "quantity": 1, "unit": "base"}],
            "paid_amount": paid, **customer})

    def test_blocked_customer_cannot_buy_and_unblock_restores(self):
        cid = self.new_customer("Qora ro'yxat", "+998901112233")
        self.assertEqual(self.sell(customer_id=cid).status_code, 201)

        # Kassir bloklay olmaydi, admin bloklaydi
        self.assertEqual(self.c.post(f"/customers/{cid}/block", headers=self.kassir,
                                     json={"reason": "x"}).status_code, 403)
        r = self.c.post(f"/customers/{cid}/block", headers=self.admin, json={"reason": "Qarzini to'lamadi"})
        self.assertEqual(r.status_code, 200)
        self.assertTrue(r.json()["is_blocked"])
        self.assertEqual(r.json()["blocked_reason"], "Qarzini to'lamadi")
        self.assertEqual(r.json()["blocked_by_name"], "blkadmin")
        listed = next(x for x in self.c.get("/customers", headers=self.kassir).json() if x["id"] == cid)
        self.assertTrue(listed["is_blocked"])

        # Tanlab, ism yoki telefon bilan yozib ham, buyurtma qilib ham sotib bo'lmaydi
        r = self.sell(customer_id=cid)
        self.assertEqual(r.status_code, 400)
        self.assertIn("bloklangan", r.json()["detail"])
        self.assertIn("Qarzini to'lamadi", r.json()["detail"])
        self.assertEqual(self.sell(customer_name="Boshqa ism", customer_phone="+998901112233").status_code, 400)
        self.assertEqual(self.sell(customer_name="qora RO'YXAT").status_code, 400)
        self.assertEqual(self.sell(paid=0, customer_id=cid).status_code, 400)  # nasiya ham

        # Blokdan oldin oflayn qilingan savdo keyin kelsa qabul qilinadi, keyingisi emas
        with SessionLocal() as db:
            blocked_at = db.get(m.Customer, cid).blocked_at
        before = (blocked_at - timedelta(hours=1)).isoformat()
        after = (blocked_at + timedelta(minutes=5)).isoformat()
        self.assertEqual(self.sell(customer_id=cid, created_at=before, offline_id="BLK-OFF-1").status_code, 201)
        self.assertEqual(self.sell(customer_id=cid, created_at=after, offline_id="BLK-OFF-2").status_code, 400)

        # Blokdan chiqarilgach yana sotiladi
        self.assertEqual(self.c.post(f"/customers/{cid}/unblock", headers=self.kassir).status_code, 403)
        r = self.c.post(f"/customers/{cid}/unblock", headers=self.admin)
        self.assertFalse(r.json()["is_blocked"])
        self.assertIsNone(r.json()["blocked_reason"])
        self.assertEqual(self.sell(customer_id=cid).status_code, 201)

        actions = [a["action"] for a in self.c.get("/audit-logs?limit=50", headers=self.admin).json()]
        self.assertIn("customer_block", actions)
        self.assertIn("customer_unblock", actions)

    def test_other_customers_and_walk_in_sales_are_not_affected(self):
        blocked = self.new_customer("Bloklangan B", "+998907770000")
        self.c.post(f"/customers/{blocked}/block", headers=self.admin, json={})
        ok = self.new_customer("Yaxshi mijoz", "+998907771111")
        self.assertEqual(self.sell(customer_id=ok).status_code, 201)
        self.assertEqual(self.sell().status_code, 201)  # mijozsiz chakana savdo


if __name__ == "__main__":
    unittest.main()
