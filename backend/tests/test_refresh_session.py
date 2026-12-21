"""Bir marta kirgach ilova har kuni login so'ramasligi: 30 kunlik refresh token."""
import os
import tempfile
import time
import unittest

os.environ.setdefault("DATABASE_URL", "sqlite:///" + os.path.join(tempfile.mkdtemp(), "refresh.db"))
os.environ.setdefault("ADMIN_PASSWORD", "admin-test-123")

from fastapi.testclient import TestClient  # noqa: E402

from app import models as m  # noqa: E402
from app.config import settings  # noqa: E402
from app.database import Base, SessionLocal, engine  # noqa: E402
from app.main import app  # noqa: E402
from app.security import _sign, hash_password  # noqa: E402


class RefreshSessionTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if engine.dialect.name != "sqlite":
            raise unittest.SkipTest("Faqat vaqtinchalik SQLite bazada ishga tushiriladi")
        Base.metadata.create_all(engine)
        with SessionLocal() as db:
            for name in ("rfadmin", "rfkassir"):
                db.add(m.User(username=name, full_name=name, role="admin" if name == "rfadmin" else "kassir",
                              password_hash=hash_password("p"), is_active=True))
            db.commit()
        cls.c = TestClient(app)

    def login(self, name="rfadmin"):
        r = self.c.post("/auth/login", json={"username": name, "password": "p"})
        self.assertEqual(r.status_code, 200, r.text)
        return r.json()

    def me(self, token):
        return self.c.get("/auth/me", headers={"Authorization": f"Bearer {token}"}).status_code

    def refresh(self, token):
        return self.c.post("/auth/refresh", json={"refresh_token": token})

    def set_user(self, name, **kw):
        with SessionLocal() as db:
            u = db.query(m.User).filter_by(username=name).one()
            for k, v in kw.items():
                setattr(u, k, v)
            db.commit()
            return u.id

    def test_expired_access_is_renewed_without_password(self):
        j = self.login()
        self.assertTrue(j["refresh_token"])
        uid = j["user"]["id"]
        expired = _sign({"sub": str(uid), "exp": int(time.time()) - 60}, settings.secret_key)
        self.assertEqual(self.me(expired), 401)
        r = self.refresh(j["refresh_token"])
        self.assertEqual(r.status_code, 200, r.text)
        self.assertEqual(self.me(r.json()["access_token"]), 200)
        # Har yangilashda yangi 30 kunlik kalit: ilova ishlatilsa muddati cho'zilib boradi
        self.assertEqual(self.refresh(r.json()["refresh_token"]).status_code, 200)

    def test_tokens_cannot_swap_roles(self):
        j = self.login()
        self.assertEqual(self.me(j["refresh_token"]), 401)  # refresh oddiy kalit emas
        self.assertEqual(self.refresh(j["access_token"]).status_code, 401)
        self.assertEqual(self.refresh(j["refresh_token"][:-3] + "abc").status_code, 401)
        uid = j["user"]["id"]
        old = _sign({"sub": str(uid), "exp": int(time.time()) - 1, "typ": "refresh", "pw": "x"}, settings.secret_key)
        self.assertEqual(self.refresh(old).status_code, 401)

    def test_password_change_and_block_end_the_session(self):
        j = self.login("rfkassir")
        self.set_user("rfkassir", password_hash=hash_password("p"))  # parol almashtirildi
        self.assertEqual(self.refresh(j["refresh_token"]).status_code, 401)
        j = self.login("rfkassir")
        self.set_user("rfkassir", is_active=False)
        self.assertEqual(self.refresh(j["refresh_token"]).status_code, 401)
        self.set_user("rfkassir", is_active=True)


if __name__ == "__main__":
    unittest.main()
