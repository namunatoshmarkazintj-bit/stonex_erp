"""Qarzga olingan xaridni to'langan deb belgilash (POST /stock/movements/{id}/pay)."""
import os
import tempfile
import unittest

os.environ.setdefault("DATABASE_URL", "sqlite:///" + os.path.join(tempfile.mkdtemp(), "debtpay.db"))
os.environ.setdefault("ADMIN_PASSWORD", "admin-test-123")

from fastapi.testclient import TestClient  # noqa: E402

from app import models as m  # noqa: E402
from app.database import Base, SessionLocal, engine  # noqa: E402
from app.main import app  # noqa: E402
from app.security import hash_password  # noqa: E402


class PurchaseDebtPayTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if engine.dialect.name != "sqlite":
            raise unittest.SkipTest("Faqat vaqtinchalik SQLite bazada ishga tushiriladi")
        Base.metadata.create_all(engine)
        with SessionLocal() as db:
            db.add(m.User(username="debtpay", full_name="D", role="admin",
                          password_hash=hash_password("p"), is_active=True))
            db.commit()
        cls.c = TestClient(app)
        r = cls.c.post("/auth/login", json={"username": "debtpay", "password": "p"})
        cls.h = {"Authorization": f"Bearer {r.json()['access_token']}"}
        cls.pid = cls.c.post("/products", headers=cls.h, json={
            "name": "Qarz test", "unit": "m2", "price": 100, "cost_price": 50,
            "initial_stock": 10}).json()["id"]

    def _purchase(self, note):
        r = self.c.post("/stock/purchase", headers=self.h, json={
            "product_id": self.pid, "quantity": 5, "unit_cost": 1000, "note": note})
        self.assertEqual(r.status_code, 201, r.text)
        return r.json()

    def _stock(self):
        return next(p for p in self.c.get("/products", headers=self.h).json() if p["id"] == self.pid)["stock"]

    def test_pay_marks_debt_once_and_keeps_stock(self):
        mv = self._purchase("To‘lov: Nasiya/Qarz [Qaytarish: 01.01.2027]")
        stock_before = self._stock()
        r = self.c.post(f"/stock/movements/{mv['id']}/pay", headers=self.h)
        self.assertEqual(r.status_code, 200, r.text)
        self.assertIn("[To‘landi:", r.json()["note"])
        self.assertEqual(self._stock(), stock_before)
        again = self.c.post(f"/stock/movements/{mv['id']}/pay", headers=self.h)
        self.assertEqual(again.status_code, 400)

    def test_cash_purchase_cannot_be_paid(self):
        mv = self._purchase("Xarid kirimi")
        r = self.c.post(f"/stock/movements/{mv['id']}/pay", headers=self.h)
        self.assertEqual(r.status_code, 400)

    def test_long_note_stays_within_limit(self):
        mv = self._purchase("Yetkazib beruvchi: " + "A" * 200 + " • To‘lov: Nasiya/Qarz [Qaytarish: muddatsiz]")
        r = self.c.post(f"/stock/movements/{mv['id']}/pay", headers=self.h)
        self.assertEqual(r.status_code, 200, r.text)
        self.assertLessEqual(len(r.json()["note"]), 255)
        self.assertIn("[To‘landi:", r.json()["note"])


if __name__ == "__main__":
    unittest.main()
