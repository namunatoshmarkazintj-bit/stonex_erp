"""Xarid to'lovlari: qisman to'lash, tahrirlash va eski (izohdagi) qarzlar."""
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

    def new_product(self, name, stock=10):
        return self.c.post("/products", headers=self.h, json={
            "name": name, "unit": "m2", "price": 100, "cost_price": 50,
            "initial_stock": stock}).json()["id"]

    def purchase(self, pid, qty=5, cost=1000, **extra):
        r = self.c.post("/stock/purchase", headers=self.h, json={
            "product_id": pid, "quantity": qty, "unit_cost": cost, **extra})
        self.assertEqual(r.status_code, 201, r.text)
        return r.json()

    def product(self, pid):
        return next(p for p in self.c.get("/products", headers=self.h).json() if p["id"] == pid)

    def test_debt_purchase_partial_then_full_payment(self):
        pid = self.new_product("Qisman")
        mv = self.purchase(pid, payment_method="debt", supplier="Ali", due_date="2027-01-01")
        self.assertEqual(float(mv["total_cost"]), 5000)
        self.assertEqual(float(mv["debt"]), 5000)
        self.assertEqual(mv["supplier"], "Ali")
        stock = self.product(pid)["stock"]

        r = self.c.post(f"/stock/movements/{mv['id']}/pay", headers=self.h,
                        json={"amount": 2000, "method": "bank"})
        self.assertEqual(r.status_code, 200, r.text)
        self.assertEqual(float(r.json()["paid_amount"]), 2000)
        self.assertEqual(float(r.json()["debt"]), 3000)
        self.assertEqual(r.json()["payments"][0]["method"], "bank")

        too_much = self.c.post(f"/stock/movements/{mv['id']}/pay", headers=self.h, json={"amount": 3001})
        self.assertEqual(too_much.status_code, 400)

        rest = self.c.post(f"/stock/movements/{mv['id']}/pay", headers=self.h, json={})
        self.assertEqual(rest.status_code, 200, rest.text)
        self.assertEqual(float(rest.json()["debt"]), 0)
        self.assertEqual(len(rest.json()["payments"]), 2)
        self.assertEqual(self.product(pid)["stock"], stock)
        again = self.c.post(f"/stock/movements/{mv['id']}/pay", headers=self.h, json={})
        self.assertEqual(again.status_code, 400)

    def test_cash_purchase_has_no_debt(self):
        pid = self.new_product("Naqd")
        mv = self.purchase(pid, payment_method="cash")
        self.assertEqual(float(mv["debt"]), 0)
        r = self.c.post(f"/stock/movements/{mv['id']}/pay", headers=self.h, json={})
        self.assertEqual(r.status_code, 400)

    def test_legacy_note_debt_is_detected_and_payable(self):
        pid = self.new_product("Eski")
        mv = self.purchase(pid, note="Yetkazib beruvchi: Vali • To‘lov: Nasiya/Qarz [Qaytarish: 01.01.2027] • Yuk #7")
        self.assertEqual(mv["payment_method"], "debt")
        self.assertEqual(mv["supplier"], "Vali")
        self.assertEqual(float(mv["debt"]), 5000)
        r = self.c.post(f"/stock/movements/{mv['id']}/pay", headers=self.h, json={"amount": 1000})
        self.assertEqual(r.status_code, 200, r.text)
        self.assertEqual(float(r.json()["debt"]), 4000)
        self.assertEqual(r.json()["supplier"], "Vali")
        self.assertEqual(r.json()["note"], "Yuk #7")

    def test_old_client_empty_body_pays_in_full(self):
        pid = self.new_product("Eski klient")
        mv = self.purchase(pid, note="To‘lov: Nasiya/Qarz [Qaytarish: muddatsiz]")
        r = self.c.post(f"/stock/movements/{mv['id']}/pay", headers=self.h)
        self.assertEqual(r.status_code, 200, r.text)
        self.assertEqual(float(r.json()["debt"]), 0)

    def test_edit_quantity_cost_and_payment(self):
        pid = self.new_product("Tahrir", stock=10)  # 10 x 50
        mv = self.purchase(pid, qty=10, cost=150, payment_method="debt")  # 20 dona, o'rtacha 100
        self.assertEqual(float(self.product(pid)["stock"]), 20)
        r = self.c.put(f"/stock/movements/{mv['id']}", headers=self.h, json={
            "quantity": 5, "unit_cost": 200, "supplier": "Yangi", "paid_amount": 400, "note": "tuzatildi"})
        self.assertEqual(r.status_code, 200, r.text)
        out = r.json()
        self.assertEqual(float(out["qty_delta"]), 5)
        self.assertEqual(float(out["total_cost"]), 1000)
        self.assertEqual(float(out["debt"]), 600)
        self.assertEqual(out["supplier"], "Yangi")
        p = self.product(pid)
        self.assertEqual(float(p["stock"]), 15)
        self.assertAlmostEqual(float(p["cost_price"]), (10 * 50 + 5 * 200) / 15, places=1)

        cash = self.c.put(f"/stock/movements/{mv['id']}", headers=self.h, json={"payment_method": "cash"})
        self.assertEqual(float(cash.json()["debt"]), 0)

    def test_edit_cannot_make_stock_negative(self):
        pid = self.new_product("Ishlatilgan", stock=0)
        mv = self.purchase(pid, qty=10, cost=100, payment_method="cash")
        self.c.post("/stock/adjust", headers=self.h, json={"product_id": pid, "delta": -8, "note": "x"})
        r = self.c.put(f"/stock/movements/{mv['id']}", headers=self.h, json={"quantity": 1})
        self.assertEqual(r.status_code, 400)

    def test_paid_more_than_total_rejected(self):
        pid = self.new_product("Ortiqcha")
        r = self.c.post("/stock/purchase", headers=self.h, json={
            "product_id": pid, "quantity": 1, "unit_cost": 100, "payment_method": "debt", "paid_amount": 101})
        self.assertEqual(r.status_code, 400)

    def test_delete_purchase_with_payments(self):
        pid = self.new_product("O'chirish")
        mv = self.purchase(pid, payment_method="debt")
        self.c.post(f"/stock/movements/{mv['id']}/pay", headers=self.h, json={"amount": 100})
        r = self.c.delete(f"/stock/movements/{mv['id']}", headers=self.h)
        self.assertEqual(r.status_code, 204, r.text)


if __name__ == "__main__":
    unittest.main()
