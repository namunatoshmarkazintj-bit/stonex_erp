"""Qarz eslatmalari: yuborilgani hisoblanadi, ketmay qolgani (SMS tugagan, xato) hisoblanmaydi."""
import os
import tempfile
import unittest

os.environ.setdefault("DATABASE_URL", "sqlite:///" + os.path.join(tempfile.mkdtemp(), "reminders.db"))
os.environ.setdefault("ADMIN_PASSWORD", "admin-test-123")

from fastapi.testclient import TestClient  # noqa: E402

from app import models as m  # noqa: E402
from app.database import Base, SessionLocal, engine  # noqa: E402
from app.main import app  # noqa: E402
from app.security import hash_password  # noqa: E402


class DebtRemindersTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        Base.metadata.create_all(engine)
        with SessionLocal() as db:
            for u, r in (("rkassir", "kassir"), ("rishchi", "ishchi")):
                db.add(m.User(username=u, full_name=u, role=r, password_hash=hash_password("p"), is_active=True))
            db.commit()
        cls.c = TestClient(app)

        def login(u):
            t = cls.c.post("/auth/login", json={"username": u, "password": "p"}).json()["access_token"]
            return {"Authorization": f"Bearer {t}"}
        cls.h, cls.worker = login("rkassir"), login("rishchi")
        with SessionLocal() as db:
            admin = db.query(m.User).filter_by(role="kassir").first()
            p = m.Product(name="Krea", unit="m2", price=100, cost_price=50, stock=100)
            db.add(p)
            db.flush()
            sales = [m.Sale(cashier_id=admin.id, total=1000, total_cost=500, paid=200, status="completed")
                     for _ in range(2)]
            db.add_all(sales)
            db.commit()
            cls.s1, cls.s2 = sales[0].id, sales[1].id

    def debts(self):
        return {d["id"]: d for d in self.c.get("/sales/debts", headers=self.h).json()}

    def test_sent_counts_failed_does_not(self):
        self.assertEqual(self.debts()[self.s1]["reminder_count"], 0)
        r = self.c.post("/sales/reminders", headers=self.h, json={"sale_ids": [self.s1], "sent": True})
        self.assertEqual(r.status_code, 200, r.text)
        self.assertEqual(r.json()[0]["reminder_count"], 1)
        # SMS ketmay qoldi — yoziladi, lekin soniga qo'shilmaydi
        r = self.c.post("/sales/reminders", headers=self.h, json={"sale_ids": [self.s1], "sent": False})
        self.assertEqual(r.json()[0]["reminder_count"], 1)
        with SessionLocal() as db:
            self.assertEqual(db.query(m.DebtReminder).filter_by(sale_id=self.s1, status="failed").count(), 1)
        d = self.debts()[self.s1]
        self.assertEqual(d["reminder_count"], 1)
        self.assertIsNotNone(d["last_reminder_at"])

    def test_customer_reminder_marks_all_checks(self):
        r = self.c.post("/sales/reminders", headers=self.h,
                        json={"sale_ids": [self.s2, self.s2], "sent": True, "channel": "copy"})
        self.assertEqual([x["reminder_count"] for x in r.json()], [1])  # takror id bir marta
        self.assertEqual(self.c.post("/sales/reminders", headers=self.h,
                                     json={"sale_ids": [999999], "sent": True}).status_code, 404)
        self.assertEqual(self.c.post("/sales/reminders", headers=self.h,
                                     json={"sale_ids": [self.s2], "channel": "telegram"}).status_code, 422)

    def test_worker_cannot_record(self):
        self.assertEqual(self.c.post("/sales/reminders", headers=self.worker,
                                     json={"sale_ids": [self.s1]}).status_code, 403)


if __name__ == "__main__":
    unittest.main()
