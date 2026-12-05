"""Xizmatlar narxi (kesish, faska, silliqlash, chizish) serverda doimiy saqlanishi."""
import os
import tempfile
import unittest

os.environ.setdefault("DATABASE_URL", "sqlite:///" + os.path.join(tempfile.mkdtemp(), "svcprices.db"))
os.environ.setdefault("ADMIN_PASSWORD", "admin-test-123")

from fastapi.testclient import TestClient  # noqa: E402

from app import models as m  # noqa: E402
from app.database import Base, SessionLocal, engine  # noqa: E402
from app.main import app  # noqa: E402
from app.security import hash_password  # noqa: E402


class ServicePricesTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if engine.dialect.name != "sqlite":
            raise unittest.SkipTest("Faqat vaqtinchalik SQLite bazada ishga tushiriladi")
        Base.metadata.create_all(engine)
        with SessionLocal() as db:
            for username, role in (("svcadmin", "admin"), ("svckassir", "kassir")):
                db.add(m.User(username=username, full_name=username, role=role,
                              password_hash=hash_password("p"), is_active=True))
            db.commit()
        cls.c = TestClient(app)

    def auth(self, username):
        r = self.c.post("/auth/login", json={"username": username, "password": "p"})
        return {"Authorization": f"Bearer {r.json()['access_token']}"}

    def test_prices_persist_and_merge(self):
        admin = self.auth("svcadmin")
        r = self.c.post("/settings/service-prices", headers=admin,
                        json={"prices": {"chamfer": 24000, "cut_m2": 15000, "unknown": 5}})
        self.assertEqual(r.status_code, 200, r.text)
        self.c.post("/settings/service-prices", headers=admin, json={"prices": {"groove": 12000}})
        got = self.c.get("/settings/service-prices", headers=self.auth("svckassir")).json()["prices"]
        self.assertEqual(got["chamfer"], 24000)
        self.assertEqual(got["cut_m2"], 15000)
        self.assertEqual(got["groove"], 12000)
        self.assertNotIn("unknown", got)

    def test_only_admin_can_change(self):
        r = self.c.post("/settings/service-prices", headers=self.auth("svckassir"),
                        json={"prices": {"chamfer": 1}})
        self.assertEqual(r.status_code, 403)

    def test_negative_price_rejected(self):
        r = self.c.post("/settings/service-prices", headers=self.auth("svcadmin"),
                        json={"prices": {"chamfer": -1}})
        self.assertEqual(r.status_code, 400)


if __name__ == "__main__":
    unittest.main()
