"""Mijozlar sayti uchun ochiq katalog: parolsiz, narx va ichki ma'lumotlarsiz."""
import os
import tempfile
import unittest

os.environ.setdefault("DATABASE_URL", "sqlite:///" + os.path.join(tempfile.mkdtemp(), "public.db"))
os.environ.setdefault("ADMIN_PASSWORD", "admin-test-123")

from fastapi.testclient import TestClient  # noqa: E402

from app import models as m  # noqa: E402
from app.database import Base, SessionLocal, engine  # noqa: E402
from app.main import app  # noqa: E402
from app.routers import public  # noqa: E402
from app.security import hash_password  # noqa: E402

SECRET_FIELDS = {"price", "cost_price", "stock", "reserved_qty", "price_sort1", "price_sort1_5", "price_sort2",
                 "supplier", "qr_code", "cutting_rate", "waste_ratio", "min_stock"}


class PublicCatalogTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if engine.dialect.name != "sqlite":
            raise unittest.SkipTest("Faqat vaqtinchalik SQLite bazada ishga tushiriladi")
        Base.metadata.create_all(engine)
        with SessionLocal() as db:
            db.add(m.User(username="pubadmin", full_name="pubadmin", role="admin",
                          password_hash=hash_password("p"), is_active=True))
            db.commit()
        cls.c = TestClient(app)
        h = {"Authorization": "Bearer " + cls.c.post("/auth/login", json={
            "username": "pubadmin", "password": "p"}).json()["access_token"]}

        def make(name, stock, category, **kw):
            r = cls.c.post("/products", headers=h, json={"name": name, "unit": "m2", "price": 250000,
                                                         "cost_price": 190000, "initial_stock": stock,
                                                         "category": category, **kw})
            assert r.status_code == 201, r.text
            return r.json()["id"]
        cls.bor = make("Krea 044", 30, "Kafel", tile_length=60, tile_width=60)
        cls.tugagan = make("Angola black", 0, "Kerama granit")
        cls.xizmat = make("Razmer kesish", 0, "Xizmat")
        cls.ochirilgan = make("Eski tovar", 5, "Kafel")
        with SessionLocal() as db:
            db.get(m.Product, cls.bor).image_url = "/uploads/products/krea.jpg"
            db.get(m.Product, cls.tugagan).image_url = "C:\\Users\\telefon\\rasm.jpg"  # lokal yo'l chiqmasin
            db.get(m.Product, cls.ochirilgan).deleted_at = m.get_server_now()
            db.commit()

    def setUp(self):
        public._cache.update(at=0.0, items=None)

    def test_open_without_login_and_no_secrets(self):
        r = self.c.get("/public/catalog")
        self.assertEqual(r.status_code, 200, r.text)
        items = {x["name"]: x for x in r.json()}
        self.assertEqual(set(items), {"Krea 044", "Angola black"})  # xizmat va o'chirilgan yo'q
        for x in items.values():
            self.assertFalse(SECRET_FIELDS & set(x), x)
        self.assertNotIn("250000", r.text)
        self.assertNotIn("190000", r.text)
        krea = items["Krea 044"]
        self.assertTrue(krea["in_stock"])
        self.assertEqual((krea["tile_length"], krea["tile_width"]), (60.0, 60.0))
        self.assertEqual(krea["images"], ["/uploads/products/krea.jpg"])
        self.assertFalse(items["Angola black"]["in_stock"])
        self.assertEqual(items["Angola black"]["images"], [])

    def test_single_product(self):
        self.assertEqual(self.c.get(f"/public/catalog/{self.bor}").json()["name"], "Krea 044")
        for pid in (self.xizmat, self.ochirilgan, 999999):
            self.assertEqual(self.c.get(f"/public/catalog/{pid}").status_code, 404)

    def test_other_routes_still_need_login(self):
        for path in ("/products", "/sales", "/customers", "/finance/summary"):
            self.assertEqual(self.c.get(path).status_code, 401, path)


if __name__ == "__main__":
    unittest.main()
