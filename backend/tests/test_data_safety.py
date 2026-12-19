"""Ma'lumot yo'qolishiga qarshi testlar (SQLite)."""
import os
import tempfile
import unittest

os.environ.setdefault("DATABASE_URL", "sqlite:///" + os.path.join(tempfile.mkdtemp(), "safety.db"))
os.environ.setdefault("ADMIN_PASSWORD", "admin-test-123")

from fastapi.testclient import TestClient  # noqa: E402

from sqlalchemy import event  # noqa: E402

from app import models as m  # noqa: E402
from app.database import Base, SessionLocal, engine  # noqa: E402
from app.main import app  # noqa: E402
from app.security import hash_password  # noqa: E402


class DataSafetyTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if engine.dialect.name != "sqlite":
            raise unittest.SkipTest("Faqat vaqtinchalik SQLite bazada ishga tushiriladi")
        Base.metadata.create_all(engine)
        with SessionLocal() as db:
            db.add(m.User(username="safety", full_name="S", role="admin",
                          password_hash=hash_password("p"), is_active=True))
            db.commit()
        cls.c = TestClient(app)
        r = cls.c.post("/auth/login", json={"username": "safety", "password": "p"})
        cls.h = {"Authorization": f"Bearer {r.json()['access_token']}"}

    def make(self, name, stock):
        return self.c.post("/products", headers=self.h, json={
            "name": name, "unit": "m2", "price": 100, "cost_price": 50,
            "initial_stock": stock}).json()["id"]

    def stock(self, pid):
        items = self.c.get("/products", headers=self.h).json()
        return next(float(p["stock"]) for p in items if p["id"] == pid)

    def sell(self, pid, qty, oid):
        return self.c.post("/sales", headers=self.h, json={
            "items": [{"product_id": pid, "quantity": qty, "unit": "base"}],
            "paid_amount": 100 * qty, "offline_id": oid})

    def buy(self, pid, qty):
        return self.c.post("/stock/purchase", headers=self.h, json={
            "product_id": pid, "quantity": qty, "unit": "base", "unit_cost": 50}).json()["id"]

    def test_offline_sale_saved_once_even_when_stock_is_gone(self):
        pid = self.make("Oflayn", 2)
        first = self.sell(pid, 2, "OFF-1-a")
        again = self.sell(pid, 2, "OFF-1-a")
        self.assertEqual((first.status_code, again.status_code), (201, 201))
        self.assertEqual(first.json()["id"], again.json()["id"])
        self.assertEqual(self.stock(pid), 0)

    def test_deleting_purchase_reduces_stock(self):
        pid = self.make("Xarid", 10)
        mv = self.buy(pid, 5)
        self.assertEqual(self.c.delete(f"/stock/movements/{mv}", headers=self.h).status_code, 204)
        self.assertEqual(self.stock(pid), 10)

    def test_cannot_delete_used_purchase_and_clean_is_atomic(self):
        a, b = self.make("AA", 0), self.make("BB", 0)
        self.buy(a, 5)
        mv_b = self.buy(b, 5)
        self.sell(b, 3, "OFF-2-b")
        self.assertEqual(self.c.delete(f"/stock/movements/{mv_b}", headers=self.h).status_code, 400)
        self.assertEqual(self.c.post("/stock/clean-purchases", headers=self.h, json={}).status_code, 400)
        self.assertEqual((self.stock(a), self.stock(b)), (5, 2))

    def test_destructive_endpoints_removed(self):
        for path in ("/sales/reset-all-data", "/sales/clean-old-sales", "/sales/cleanup-zero-cancelled",
                     "/sales/revert-test-sales", "/sales/restore-sale-49",
                     "/stock/clean-old-movements", "/users/reset-workers"):
            code = self.c.post(path, headers=self.h).status_code
            self.assertIn(code, (404, 405), path)

    def queries(self, call):
        count = []
        hook = lambda *a: count.append(1)  # noqa: E731
        event.listen(engine, "before_cursor_execute", hook)
        try:
            res = call()
        finally:
            event.remove(engine, "before_cursor_execute", hook)
        self.assertLess(res.status_code, 300, res.text)
        return len(count)

    def test_sale_query_count_does_not_grow_with_items(self):
        ids = [self.make(f"Tez{i}", 10) for i in range(12)]

        def sale(n):
            return self.c.post("/sales", headers=self.h, json={
                "items": [{"product_id": p, "quantity": 1, "unit": "base"} for p in ids[:n]],
                "paid_amount": 100 * n})
        one, many = self.queries(lambda: sale(1)), self.queries(lambda: sale(12))
        self.assertEqual(one, many)
        self.assertEqual((self.stock(ids[0]), self.stock(ids[11])), (8, 9))

    def test_same_product_twice_in_one_sale(self):
        pid = self.make("Ikki qator", 5)

        def sale(a, b):
            return self.c.post("/sales", headers=self.h, json={
                "items": [{"product_id": pid, "quantity": q, "unit": "base"} for q in (a, b)],
                "paid_amount": 100 * (a + b)}).status_code
        self.assertEqual(sale(3, 3), 400)
        self.assertEqual(self.stock(pid), 5)
        self.assertEqual(sale(3, 1.5), 201)
        self.assertEqual(self.stock(pid), 0.5)

    def test_lists_do_not_query_per_row(self):
        def fill(n):
            for _ in range(n):
                with SessionLocal() as db:
                    cust = m.Customer(name="Ro'yxat")
                    db.add(cust)
                    db.flush()
                    db.add(m.Sale(customer_id=cust.id, cashier_id=1, total=100, total_cost=1, paid=40,
                                  payments=[m.Payment(amount=40)]))
                    db.commit()
            return cust.id
        for path in ("/customers", "/finance/transactions"):
            fill(1)
            few = self.queries(lambda: self.c.get(path, headers=self.h))
            cid = fill(8)
            self.assertEqual(self.queries(lambda: self.c.get(path, headers=self.h)), few, path)
        row = self.c.get(f"/customers/{cid}", headers=self.h).json()
        self.assertEqual((float(row["total_spent"]), float(row["total_debt"]), row["sales_count"]), (100, 60, 1))

    def restore(self, content):
        return self.c.post("/backup/restore", headers=self.h, files={"file": ("b.sql", content)})

    def counts(self):
        with SessionLocal() as db:
            return {t.name: len(db.execute(t.select()).all()) for t in Base.metadata.sorted_tables}

    def test_backup_round_trip_keeps_special_text(self):
        name = "Xo'jayin; -- A\\B\nikki :998 12:30 100%"
        with SessionLocal() as db:
            cust = m.Customer(name=name)
            db.add(cust)
            db.commit()
            cid = cust.id
        self.sell(self.make("Zaxira", 5), 1, "OFF-3-c")
        before = self.counts()
        dump = self.c.get("/backup/sql", headers=self.h).content
        self.assertEqual(self.restore(dump).status_code, 200)
        self.assertEqual(self.counts(), before)
        with SessionLocal() as db:
            self.assertEqual(db.get(m.Customer, cid).name, name)

    def test_restore_rejects_partial_or_foreign_sql(self):
        self.sell(self.make("Himoya", 5), 1, "OFF-4-d")
        before = self.counts()
        dump = self.c.get("/backup/sql", headers=self.h).content.decode()
        mark = "-- Zaxiralash muvaffaqiyatli yakunlandi!"
        for bad in ("DELETE FROM sales;\n", dump[: len(dump) // 2],
                    f"DELETE FROM sales;\n{mark}\n", dump + "\nDROP TABLE sales;\n",
                    dump + "\nDELETE FROM sales WHERE 1=1;\n"):
            self.assertEqual(self.restore(bad.encode()).status_code, 400, bad[:40])
        self.assertEqual(self.counts(), before)


if __name__ == "__main__":
    unittest.main()
