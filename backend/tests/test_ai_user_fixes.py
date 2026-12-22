"""Foydalanuvchi ko'rsatgan javoblar tuzatishi (2026-12-22):
  * «menga 76 chi chrkni chiqar» — chek raqami, «chi» va «chrk» xatosi bilan;
  * «kam qolgan mahsulotlar ro'yxati» — tugagan «tugagan» deb, avval sotilayotganlari, chegara va sotuv
    tezligi bilan, bir xil nomlilar ajratiladi.
"""
import os
import tempfile
import unittest
from decimal import Decimal as D

os.environ.setdefault("DATABASE_URL", "sqlite:///" + os.path.join(tempfile.mkdtemp(), "fixes.db"))

from app import models as m  # noqa: E402
from app.database import Base, SessionLocal, engine  # noqa: E402
from app.services.namuna_ai import NamunaAI  # noqa: E402


class UserFixesTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        Base.metadata.create_all(engine)
        with SessionLocal() as db:
            u = m.User(username="fx", full_name="fx", role="admin", password_hash="x")
            db.add(u)
            db.flush()
            ps = [m.Product(name="granit faska", unit="dona", price=D(1), cost_price=D(0), stock=D(0),
                            category="Qo'shimcha", tile_length=60, tile_width=2),
                  m.Product(name="granit faska", unit="dona", price=D(1), cost_price=D(0), stock=D(0),
                            category="Qo'shimcha", tile_length=120, tile_width=2),
                  m.Product(name="Krea 1002", unit="m2", price=D(100), cost_price=D(50), stock=D(0),
                            min_stock=D("14.4"), box_m2=D("1.44"), dona_m2=D("0.72")),
                  m.Product(name="Kley", unit="dona", price=D(10), cost_price=D(5), stock=D(3), min_stock=D(10)),
                  m.Product(name="Krea 044", unit="m2", price=D(100), cost_price=D(50), stock=D(500))]
            db.add_all(ps)
            db.flush()
            s = m.Sale(cashier_id=u.id, total=D(200), total_cost=D(100), paid=D(200), status="completed")
            db.add(s)
            db.flush()
            db.add(m.SaleItem(sale_id=s.id, product_id=ps[2].id, product_name="Krea 1002", quantity=D(2),
                              unit_price=D(100), unit_cost=D(50), line_total=D(200)))
            db.commit()
            cls.sale_id = s.id

    def ask(self, q):
        with SessionLocal() as db:
            return NamunaAI(db).ask(q)

    def test_receipt_with_typo_and_ordinal(self):
        for q in (f"menga {self.sale_id} chi chrkni chiqar", f"{self.sale_id}-chi chekni ko'rsat",
                  f"chrk {self.sale_id}", f"#{self.sale_id}"):
            with self.subTest(q=q):
                r = self.ask(q)
                self.assertIn(r["tool"], ("get_receipt", "get_sale_by_id"), (q, r["answer"]))
                self.assertIn(f"#{self.sale_id}", r["answer"] + str(r["rows"]))
                self.assertNotIn("topilmadi", r["answer"])
        r = self.ask("menga 76 chi chrkni chiqar")
        self.assertIn("#76", r["answer"])  # yo'q chek — ochiq aytiladi, «tushunmadim» emas
        self.assertTrue(r["understood"])

    def test_low_stock_list_is_readable(self):
        r = self.ask("menga kam qolgan mahsulotlar royhatini chiqarib ber")
        self.assertEqual(r["tool"], "get_low_stock")
        rows = r["rows"]
        self.assertEqual(rows[0]["label"], "Krea 1002")  # tugagan va sotilayotgan — birinchi
        self.assertEqual(rows[0]["value"], "tugagan")  # «0 m2 (≈ 0 pachka, 0 dona)» emas
        self.assertIn("30 kunda 2 m2 sotilgan", rows[0]["note"])
        labels = [x["label"] for x in rows]
        self.assertIn("granit faska (60×2, Qo'shimcha)", labels)  # bir xil nomlilar ajratiladi
        self.assertIn("granit faska (120×2, Qo'shimcha)", labels)
        self.assertIn("chegara 15 dona", next(x["note"] for x in rows if x["label"].startswith("granit")))
        self.assertNotIn("Krea 044", labels)
        self.assertIn("4 ta mahsulot kam qolgan: 3 tasi tugagan", r["answer"])


if __name__ == "__main__":
    unittest.main()
