"""Mahsulotlardan boshqa barcha ma'lumotni tozalash: faqat admin, tasdiq so'zi bilan."""
import os
import tempfile
import unittest

os.environ.setdefault("DATABASE_URL", "sqlite:///" + os.path.join(tempfile.mkdtemp(), "reset.db"))
os.environ.setdefault("ADMIN_PASSWORD", "admin-test-123")

from fastapi.testclient import TestClient  # noqa: E402

from app import models as m  # noqa: E402
from app.database import Base, SessionLocal, engine  # noqa: E402
from app.main import app  # noqa: E402
from app.security import hash_password  # noqa: E402


class ResetAllDataTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if engine.dialect.name != "sqlite":
            raise unittest.SkipTest("Faqat vaqtinchalik SQLite bazada ishga tushiriladi")
        Base.metadata.create_all(engine)
        with SessionLocal() as db:
            for name, role in (("rsadmin", "admin"), ("rskassir", "kassir")):
                db.add(m.User(username=name, full_name=name, role=role,
                              password_hash=hash_password("p"), is_active=True))
            db.commit()
        cls.c = TestClient(app)

        def login(u):
            r = cls.c.post("/auth/login", json={"username": u, "password": "p"})
            return {"Authorization": f"Bearer {r.json()['access_token']}"}

        cls.admin, cls.kassir = login("rsadmin"), login("rskassir")

    def stock(self, pid):
        return next(float(p["stock"]) for p in self.c.get("/products", headers=self.admin).json() if p["id"] == pid)

    def test_reset_keeps_products_and_returns_sold_stock(self):
        a = self.c.post("/products", headers=self.admin, json={
            "name": "Rs kafel", "unit": "m2", "price": 100, "cost_price": 50, "initial_stock": 10}).json()["id"]
        self.c.post("/stock/purchase", headers=self.admin, json={
            "product_id": a, "quantity": 5, "unit": "base", "unit_cost": 50})
        cid = self.c.post("/customers", headers=self.kassir, json={"name": "Rs mijoz"}).json()["id"]
        r = self.c.post("/sales", headers=self.kassir, json={
            "items": [{"product_id": a, "quantity": 4, "unit": "base"}], "paid_amount": 100, "customer_id": cid})
        self.assertEqual(r.status_code, 201, r.text)  # 300 so'm nasiya
        self.c.post("/finance/transactions", headers=self.admin, json={
            "type": "expense", "category": "Ijara", "amount": 5000, "payment_method": "cash"})
        self.assertEqual(self.stock(a), 11)  # 10 + 5 - 4

        # Kassir ishlata olmaydi; tasdiqsiz faqat ko'rsatadi, hech narsa o'chmaydi
        self.assertEqual(self.c.post("/maintenance/reset-all-data", headers=self.kassir, json={}).status_code, 403)
        dry = self.c.post("/maintenance/reset-all-data", headers=self.admin, json={"confirm": "ha"}).json()
        self.assertTrue(dry["dry_run"])
        self.assertGreaterEqual(dry["will_delete"]["sales"], 1)
        self.assertGreaterEqual(dry["will_delete"]["customers"], 1)
        self.assertGreaterEqual(dry["will_delete"]["expenses"], 1)
        self.assertGreaterEqual(dry["will_delete"]["payments"], 1)
        self.assertEqual(len(self.c.get("/sales", headers=self.admin).json()), dry["will_delete"]["sales"])

        r = self.c.post("/maintenance/reset-all-data", headers=self.admin,
                        json={"confirm": dry["confirm_text"]})
        self.assertEqual(r.status_code, 200, r.text)
        self.assertFalse(r.json()["dry_run"])

        self.assertEqual(self.c.get("/sales", headers=self.admin).json(), [])
        self.assertEqual(self.c.get("/customers", headers=self.admin).json(), [])
        with SessionLocal() as db:
            for mdl in (m.Sale, m.Payment, m.Expense, m.Customer, m.PurchasePayment, m.Notification):
                self.assertEqual(db.query(mdl).count(), 0, mdl.__tablename__)
            moves = db.query(m.StockMovement).filter(m.StockMovement.product_id == a).all()
            self.assertEqual([(mv.kind, float(mv.qty_delta)) for mv in moves], [("opening", 15.0)])
            self.assertEqual(db.query(m.User).filter(m.User.username.in_(["rsadmin", "rskassir"])).count(), 2)
        # Mahsulot qoladi, sotilgan 4 m² omborga qaytdi: 10 + 5 = 15
        self.assertEqual(self.stock(a), 15)
        summary = self.c.get("/finance/summary", headers=self.admin).json()
        self.assertEqual(float(summary["revenue"]), 0)
        self.assertEqual(float(summary["receivables"]), 0)
        # Tozalangandan keyin savdo yana ishlaydi
        self.assertEqual(self.c.post("/sales", headers=self.kassir, json={
            "items": [{"product_id": a, "quantity": 1, "unit": "base"}], "paid_amount": 100}).status_code, 201)
        self.assertIn("reset_all_data",
                      [x["action"] for x in self.c.get("/audit-logs?limit=20", headers=self.admin).json()])


if __name__ == "__main__":
    unittest.main()
