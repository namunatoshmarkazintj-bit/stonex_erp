"""To'liq tekshiruvda (audit) topilgan 6 ta xato qaytmasligi uchun testlar."""
import os
import tempfile
import unittest
from decimal import Decimal

os.environ.setdefault("DATABASE_URL", "sqlite:///" + os.path.join(tempfile.mkdtemp(), "audit_fixes.db"))
os.environ.setdefault("ADMIN_PASSWORD", "admin-test-123")

from fastapi.testclient import TestClient  # noqa: E402
from sqlalchemy import func, select  # noqa: E402

from app import models as m  # noqa: E402
from app.database import Base, SessionLocal, engine  # noqa: E402
from app.main import app  # noqa: E402
from app.security import hash_password  # noqa: E402


class AuditFixesTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if engine.dialect.name != "sqlite":
            raise unittest.SkipTest("Faqat vaqtinchalik SQLite bazada ishga tushiriladi")
        Base.metadata.create_all(engine)
        with SessionLocal() as db:
            db.add(m.User(username="fixadmin", full_name="Fix Admin", role="admin",
                          password_hash=hash_password("p"), is_active=True))
            db.add(m.User(username="fixcash", full_name="Fix Kassir", role="cashier",
                          password_hash=hash_password("p"), is_active=True))
            db.commit()
        cls.c = TestClient(app)
        cls.h = cls._login("fixadmin")
        cls.hc = cls._login("fixcash")

    @classmethod
    def _login(cls, username):
        r = cls.c.post("/auth/login", json={"username": username, "password": "p"})
        return {"Authorization": f"Bearer {r.json()['access_token']}"}

    def make(self, name, stock=100, price=100, cost=50):
        r = self.c.post("/products", headers=self.h, json={
            "name": name, "unit": "m2", "price": price, "cost_price": cost, "initial_stock": stock})
        self.assertEqual(r.status_code, 201, r.text)
        return r.json()["id"]

    def sell(self, items, paid, **extra):
        r = self.c.post("/sales", headers=self.h, json={
            "items": [{"product_id": p, "quantity": q, "unit": "base", **({"price": pr} if pr else {})}
                      for p, q, pr in items],
            "paid_amount": paid, "customer_name": "Fix mijoz", "customer_phone": "+998900000077", **extra})
        self.assertEqual(r.status_code, 201, r.text)
        return r.json()["id"]

    def ret(self, sid, items):
        return self.c.post(f"/sales/{sid}/return", headers=self.h, json={"items": items})

    def stock(self, pid):
        with SessionLocal() as db:
            p = db.get(m.Product, pid)
            mv = db.scalar(select(func.coalesce(func.sum(m.StockMovement.qty_delta), 0))
                           .where(m.StockMovement.product_id == pid))
            return Decimal(str(p.stock)), Decimal(str(mv))

    def sale(self, sid):
        with SessionLocal() as db:
            s = db.get(m.Sale, sid)
            return float(s.total), float(s.paid), s.status

    # 1. Topshirilmagan buyurtmani qaytarib bo'lmaydi (omborga yo'q tovar qo'shilmaydi)
    def test_order_cannot_be_returned(self):
        pid = self.make("Fix buyurtma")
        sid = self.sell([(pid, 5, None)], 100, status="order")
        r = self.ret(sid, [{"product_id": pid, "quantity": 5}])
        self.assertEqual(r.status_code, 400, r.text)
        self.assertEqual(self.stock(pid), (Decimal(100), Decimal(100)))

    # 2. Qisman qaytarilgan chek bekor qilinib tiklansa, summa qaytgan tovarsiz qoladi
    def test_restore_after_partial_return_keeps_returned_part_out(self):
        pid = self.make("Fix tiklash")
        sid = self.sell([(pid, 10, None)], 1000)
        self.assertEqual(self.ret(sid, [{"product_id": pid, "quantity": 4}]).status_code, 200)
        self.assertEqual(self.c.post(f"/sales/{sid}/cancel", headers=self.h,
                                     json={"reason": "tekshiruv"}).status_code, 200)
        self.assertEqual(self.c.post(f"/sales/{sid}/restore", headers=self.h).status_code, 200)
        total, paid, status = self.sale(sid)
        self.assertEqual((total, paid, status), (600.0, 600.0, "completed"))
        self.assertEqual(self.stock(pid), (Decimal(94), Decimal(94)))

    # 3. Bir mahsulot ikki qatorda: har bir qator o'z narxida, alohida qaytariladi
    def test_same_product_on_two_lines(self):
        pid = self.make("Fix ikki qator")
        sid = self.sell([(pid, 2, 100), (pid, 3, 150)], 650)
        r = self.ret(sid, [{"product_id": pid, "quantity": 3, "line": 1}])
        self.assertEqual(r.status_code, 200, r.text)
        self.assertEqual(self.sale(sid)[:2], (200.0, 200.0))  # 3 x 150 qaytdi
        r = self.ret(sid, [{"product_id": pid, "quantity": 2}])  # qator ko'rsatilmasa ham topiladi
        self.assertEqual(r.status_code, 200, r.text)
        self.assertEqual(self.sale(sid), (0.0, 0.0, "returned"))
        self.assertEqual(self.stock(pid), (Decimal(100), Decimal(100)))
        # Noto'g'ri qator rad etiladi
        sid2 = self.sell([(pid, 1, None)], 100)
        self.assertEqual(self.ret(sid2, [{"product_id": pid, "quantity": 1, "line": 5}]).status_code, 400)

    # 4. Chekka tegishli ombor harakatini o'chirib bo'lmaydi
    def test_sale_movement_cannot_be_deleted(self):
        pid = self.make("Fix harakat")
        sid = self.sell([(pid, 3, None)], 300)
        with SessionLocal() as db:
            mv_id = db.scalar(select(m.StockMovement.id).where(
                m.StockMovement.ref_id == sid, m.StockMovement.kind == m.MV_SALE))
        r = self.c.delete(f"/stock/movements/{mv_id}", headers=self.h)
        self.assertEqual(r.status_code, 400, r.text)
        self.assertEqual(self.stock(pid), (Decimal(97), Decimal(97)))

    # 5. Xarid o'chirilganda o'rtacha tannarx xaridgacha bo'lgan holatga qaytadi
    def test_deleting_purchase_restores_cost(self):
        pid = self.make("Fix tannarx", stock=10, cost=50)
        r = self.c.post("/stock/purchase", headers=self.h, json={
            "product_id": pid, "quantity": 10, "unit_cost": 70, "payment_method": "cash"})
        self.assertEqual(r.status_code, 201, r.text)
        with SessionLocal() as db:
            self.assertEqual(db.get(m.Product, pid).cost_price, Decimal("60.00"))
        self.assertEqual(self.c.delete(f"/stock/movements/{r.json()['id']}", headers=self.h).status_code, 204)
        with SessionLocal() as db:
            self.assertEqual(db.get(m.Product, pid).cost_price, Decimal("50.00"))
        self.assertEqual(self.stock(pid), (Decimal(10), Decimal(10)))

    # 6. Qo'lda kiritilgan chiqimni faqat admin o'chiradi; qaytarilgan pul o'chmaydi; iz qoladi
    def test_delete_manual_expense(self):
        r = self.c.post("/finance/transactions", headers=self.h, json={
            "type": "expense", "category": "Xato chiqim", "amount": 160000, "payment_method": "cash"})
        self.assertEqual(r.status_code, 201, r.text)
        eid = r.json()["id"]
        self.assertEqual(r.json()["source"], "expense")
        before = float(self.c.get("/finance/summary", headers=self.h).json()["expenses"])
        self.assertEqual(self.c.delete(f"/finance/transactions/{eid}", headers=self.hc).status_code, 403)
        self.assertEqual(self.c.delete(f"/finance/transactions/{eid}", headers=self.h).status_code, 204)
        after = float(self.c.get("/finance/summary", headers=self.h).json()["expenses"])
        self.assertAlmostEqual(before - after, 160000, places=2)
        with SessionLocal() as db:
            self.assertTrue(db.scalar(select(func.count(m.Notification.id)).where(
                m.Notification.title == "Chiqim o‘chirildi", m.Notification.message.like("%Xato chiqim%"))))
        # Qaytarilgan pul (chek bilan bog'liq) o'chirilmaydi
        pid = self.make("Fix refund")
        sid = self.sell([(pid, 1, None)], 100)
        self.c.post(f"/sales/{sid}/cancel", headers=self.h, json={"reason": "tekshiruv"})
        with SessionLocal() as db:
            rid = db.scalar(select(m.Expense.id).where(m.Expense.type == "refund", m.Expense.note.like(f"%:{sid}]%")))
        self.assertEqual(self.c.delete(f"/finance/transactions/{rid}", headers=self.h).status_code, 400)


if __name__ == "__main__":
    unittest.main()
