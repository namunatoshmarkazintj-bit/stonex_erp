"""Xodim kabineti: /attendance/my-salary faqat o'z davomati va maoshini qaytaradi;
ishlagan puli, ish orasida olgan pullari va oy oxirida qoladigan puli admin hisoboti bilan bir xil."""
import os
import tempfile
import unittest
from decimal import Decimal

os.environ.setdefault("DATABASE_URL", "sqlite:///" + os.path.join(tempfile.mkdtemp(), "mysal.db"))
os.environ.setdefault("ADMIN_PASSWORD", "admin-test-123")

from fastapi.testclient import TestClient  # noqa: E402

from app import models as m  # noqa: E402
from app.database import Base, SessionLocal, engine  # noqa: E402
from app.main import app  # noqa: E402
from app.security import hash_password  # noqa: E402

MONTH = "2026-11"  # 30 kun


class MySalaryTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        Base.metadata.create_all(engine)
        with SessionLocal() as db:
            db.add_all([
                m.User(username="sadmin", full_name="S Admin", role="admin", password_hash=hash_password("p"), is_active=True),
                m.User(username="sali", full_name="Ali Ishchi", role="ishchi", password_hash=hash_password("p"),
                       is_active=True, salary=Decimal(3000000)),
                m.User(username="svali", full_name="Vali Kassir", role="kassir", password_hash=hash_password("p"),
                       is_active=True, salary=Decimal(6000000)),
            ])
            db.commit()
            cls.ali = db.query(m.User).filter_by(username="sali").one().id
            cls.vali = db.query(m.User).filter_by(username="svali").one().id
        cls.c = TestClient(app)

        def login(u):
            t = cls.c.post("/auth/login", json={"username": u, "password": "p"}).json()["access_token"]
            return {"Authorization": f"Bearer {t}"}
        cls.h, cls.a, cls.v = login("sadmin"), login("sali"), login("svali")
        # Ali 10 kun ishladi (vaqtida), Vali 5 kun
        for uid, n in ((cls.ali, 10), (cls.vali, 5)):
            for d in range(1, n + 1):
                day = f"{MONTH}-{d:02d}"
                r = cls.c.post("/attendance/record", headers=cls.h, json={
                    "user_id": uid, "date": day, "status": "present", "worked_hours": 8,
                    "check_in": f"{day}T08:00:00", "check_out": f"{day}T16:00:00"})
                assert r.status_code == 200, r.text
        # Aliga ish orasida 400 000 avans, Valiga 1 000 000
        for uid, amt in ((cls.ali, 400000), (cls.vali, 1000000)):
            assert cls.c.post("/attendance/pay-salary", headers=cls.h,
                              json={"user_id": uid, "month": MONTH, "amount": amt}).status_code == 200
        assert cls.c.post("/attendance/add-bonus", headers=cls.h,
                          json={"user_id": cls.ali, "month": MONTH, "amount": 50000, "reason": "yaxshi ish"}).status_code == 200

    def test_own_numbers_match_admin_report(self):
        me = self.c.get(f"/attendance/my-salary?month={MONTH}", headers=self.a)
        self.assertEqual(me.status_code, 200, me.text)
        j = me.json()
        r = j["report"]
        self.assertEqual(r["user_id"], self.ali)
        self.assertEqual(r["days_worked"], 10)
        self.assertEqual(len(j["days"]), 10)
        admin = next(x for x in self.c.get(f"/attendance/salary-report?month={MONTH}", headers=self.h).json()
                     if x["user_id"] == self.ali)
        for k in ("calculated_salary", "bonus", "deduction", "net_salary", "paid_amount", "remaining_salary"):
            self.assertEqual(Decimal(str(r[k])), Decimal(str(admin[k])), k)
        # 3 000 000 / 30 * 10 = 1 000 000 ishlagani + 50 000 mukofot; 400 000 olgan; qolgani 650 000
        self.assertEqual(Decimal(str(r["calculated_salary"])), Decimal(1000000))
        self.assertEqual(Decimal(str(r["paid_amount"])), Decimal(400000))
        self.assertEqual(Decimal(str(r["remaining_salary"])), Decimal(650000))
        self.assertEqual([Decimal(str(p["amount"])) for p in j["payments"]], [Decimal(400000)])
        self.assertEqual([Decimal(str(p["amount"])) for p in j["bonuses"]], [Decimal(50000)])

    def test_never_shows_other_employee(self):
        j = self.c.get(f"/attendance/my-salary?month={MONTH}", headers=self.v).json()
        self.assertEqual(j["report"]["user_id"], self.vali)
        text = str(j)
        self.assertNotIn("Ali Ishchi", text)
        self.assertEqual(Decimal(str(j["report"]["paid_amount"])), Decimal(1000000))
        self.assertTrue(all(d for d in j["days"]))
        self.assertEqual(len(j["days"]), 5)

    def test_requires_login_and_valid_month(self):
        self.assertEqual(self.c.get(f"/attendance/my-salary?month={MONTH}").status_code, 401)
        self.assertEqual(self.c.get("/attendance/my-salary?month=xx", headers=self.a).status_code, 400)


if __name__ == "__main__":
    unittest.main()
