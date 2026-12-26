"""Kirim-chiqim tekshiruvi: to'g'ri oqimda xato yo'q; ataylab buzilgan qoldiq, chek va xarid topiladi."""
import os
import tempfile
import unittest
from decimal import Decimal

os.environ.setdefault("DATABASE_URL", "sqlite:///" + os.path.join(tempfile.mkdtemp(), "audit.db"))
os.environ.setdefault("ADMIN_PASSWORD", "admin-test-123")

from fastapi.testclient import TestClient  # noqa: E402

from app import models as m  # noqa: E402
from app.database import Base, SessionLocal, engine  # noqa: E402
from app.main import app  # noqa: E402
from app.security import hash_password  # noqa: E402


class StockAuditTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        Base.metadata.create_all(engine)
        with SessionLocal() as db:
            db.add_all([m.User(username=u, full_name=u, role=r, password_hash=hash_password("p"), is_active=True)
                        for u, r in (("aadmin", "admin"), ("akassir", "kassir"))])
            db.commit()
        cls.c = TestClient(app)

        def login(u):
            t = cls.c.post("/auth/login", json={"username": u, "password": "p"}).json()["access_token"]
            return {"Authorization": f"Bearer {t}"}
        cls.h, cls.k = login("aadmin"), login("akassir")
        p = cls.c.post("/products", headers=cls.h, json={"name": "Krea 044", "unit": "m2", "price": 100,
                                                          "cost_price": 50, "initial_stock": 10}).json()
        cls.pid = p["id"]
        # xarid +100
        assert cls.c.post("/stock/purchase", headers=cls.h, json={
            "product_id": cls.pid, "quantity": 100, "unit_cost": 50}).status_code == 201

        def sale(q):
            r = cls.c.post("/sales", headers=cls.h, json={
                "items": [{"product_id": cls.pid, "quantity": q, "unit": "base"}], "paid_amount": q * 100,
                "payment_method": "naqd"})
            assert r.status_code == 201, r.text
            return r.json()["id"]
        cls.s1 = sale(20)  # oddiy
        cls.s2 = sale(10)  # qisman qaytariladi (3)
        assert cls.c.post(f"/sales/{cls.s2}/return", headers=cls.h,
                          json={"items": [{"product_id": cls.pid, "quantity": 3}], "reason": "t"}).status_code == 200
        cls.s3 = sale(5)  # bekor qilinadi
        assert cls.c.post(f"/sales/{cls.s3}/cancel", headers=cls.h, json={"reason": "xato"}).status_code == 200
        cls.s4 = sale(4)  # bekor qilinib, tiklanadi
        cls.c.post(f"/sales/{cls.s4}/cancel", headers=cls.h, json={"reason": "xato"})
        assert cls.c.post(f"/sales/{cls.s4}/restore", headers=cls.h).status_code == 200

    def audit(self):
        r = self.c.get("/stock/audit", headers=self.h)
        self.assertEqual(r.status_code, 200, r.text)
        return r.json()

    def test_1_clean_flow_has_no_problems(self):
        a = self.audit()
        self.assertTrue(a["summary"]["hammasi_togri"], a)
        row = next(x for x in a["products"] if x["product_id"] == self.pid)
        # kirim: 10 boshlang'ich + 100 xarid + 3 qaytarish + 5 bekor + 4 bekor = 122
        # chiqim: 20 + 10 + 5 + 4 + 4 (tiklash) = 43; qoldiq 79
        self.assertEqual((row["kirim"], row["chiqim"], row["qoldiq"], row["farq"]), ("122", "43", "79", "0"))
        self.assertEqual(row["turlar"]["Xarid"], "100")

    def test_2_broken_data_is_found(self):
        with SessionLocal() as db:
            p = db.get(m.Product, self.pid)
            p.stock = Decimal(70)  # qoldiq harakatlarsiz o'zgargan
            mv = db.query(m.StockMovement).filter_by(ref_type="sale", ref_id=self.s1).first()
            db.delete(mv)  # chek omborga yozilmagan
            db.add(m.StockMovement(product_id=self.pid, qty_delta=Decimal(5), kind=m.MV_PURCHASE))  # narxsiz
            db.add(m.StockMovement(product_id=self.pid, qty_delta=Decimal(-1), kind=m.MV_SALE,
                                   ref_type="sale", ref_id=99999))  # egasiz
            db.commit()
        a = self.audit()
        s = a["summary"]
        self.assertFalse(s["hammasi_togri"])
        self.assertEqual((s["qoldiq_farqi"], s["chek_farqi"], s["egasiz_harakat"], s["shubhali_xarid"]), (1, 1, 1, 1))
        cm = a["sale_mismatch"][0]
        self.assertEqual((cm["sale_id"], cm["chekda"], cm["ombordan_chiqqan"]), (self.s1, "20", "0"))
        self.assertEqual(a["suspicious_purchases"][0]["sabab"], "xarid narxi kiritilmagan")

    def test_3_permissions(self):
        self.assertEqual(self.c.get("/stock/audit", headers=self.k).status_code, 403)


if __name__ == "__main__":
    unittest.main()
