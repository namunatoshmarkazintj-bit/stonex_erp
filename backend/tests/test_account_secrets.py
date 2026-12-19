"""Master/admin parollari faqat muhitdagi xeshdan olinishi."""
import os
import tempfile
import unittest

os.environ.setdefault("DATABASE_URL", "sqlite:///" + os.path.join(tempfile.mkdtemp(), "secrets.db"))
os.environ.setdefault("ADMIN_PASSWORD", "admin-test-123")

from fastapi.testclient import TestClient  # noqa: E402

from app import models as m  # noqa: E402
from app.account_secrets import sync_privileged_accounts  # noqa: E402
from app.database import Base, SessionLocal, engine  # noqa: E402
from app.main import app  # noqa: E402
from app.security import hash_password  # noqa: E402


class AccountSecretsTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if engine.dialect.name != "sqlite":
            raise unittest.SkipTest("Faqat vaqtinchalik SQLite bazada ishga tushiriladi")
        Base.metadata.create_all(engine)
        cls.c = TestClient(app)

    def tearDown(self):
        os.environ.pop("MASTER_PASSWORD_HASH", None)
        os.environ.pop("ADMIN_PASSWORD_HASH", None)

    def login(self, username, password):
        return self.c.post("/auth/login", json={"username": username, "password": password}).status_code

    def test_old_master_password_is_closed_without_hash(self):
        with SessionLocal() as db:
            master = db.query(m.User).filter_by(username="master").first()
            if master is None:
                db.add(m.User(username="master", full_name="T", role="master",
                              password_hash=hash_password("master777"), is_active=True, can_login=True))
            else:
                master.password_hash = hash_password("master777")
                master.is_active = master.can_login = True
            db.commit()
        self.assertEqual(self.login("master", "master777"), 200)
        sync_privileged_accounts()
        self.assertEqual(self.login("master", "master777"), 401)
        with SessionLocal() as db:
            self.assertIsNotNone(db.query(m.User).filter_by(username="master").first())

    def test_master_uses_env_hash(self):
        os.environ["MASTER_PASSWORD_HASH"] = hash_password("Juda-Maxfiy-Parol-2026!")
        sync_privileged_accounts()
        self.assertEqual(self.login("master", "Juda-Maxfiy-Parol-2026!"), 200)
        self.assertEqual(self.login("master", "master777"), 401)

    def test_plain_text_env_value_is_ignored(self):
        os.environ["MASTER_PASSWORD_HASH"] = "oddiy-ochiq-parol"
        sync_privileged_accounts()
        self.assertEqual(self.login("master", "oddiy-ochiq-parol"), 401)

    def test_admin_uses_env_hash(self):
        with SessionLocal() as db:
            if db.query(m.User).filter_by(username="admin").first() is None:
                db.add(m.User(username="admin", full_name="A", role="admin",
                              password_hash=hash_password("eski-parol-123"), is_active=True, can_login=True))
                db.commit()
        os.environ["ADMIN_PASSWORD_HASH"] = hash_password("Admin-Yangi-Parol-2026!")
        sync_privileged_accounts()
        self.assertEqual(self.login("admin", "Admin-Yangi-Parol-2026!"), 200)
        self.assertEqual(self.login("admin", "eski-parol-123"), 401)

    def test_admin_can_change_username(self):
        with SessionLocal() as db:
            for uname, role in (("loginadmin", "admin"), ("loginkassir", "kassir"), ("bandlogin", "kassir")):
                if db.query(m.User).filter_by(username=uname).first() is None:
                    db.add(m.User(username=uname, full_name=uname, role=role,
                                  password_hash=hash_password("parol-12345"), is_active=True, can_login=True))
            db.commit()
            kassir_id = db.query(m.User).filter_by(username="loginkassir").first().id
        tok = self.c.post("/auth/login", json={"username": "loginadmin", "password": "parol-12345"}).json()["access_token"]
        h = {"Authorization": f"Bearer {tok}"}
        self.assertEqual(self.c.patch(f"/users/{kassir_id}", headers=h, json={"username": "bandlogin"}).status_code, 409)
        self.assertEqual(self.c.patch(f"/users/{kassir_id}", headers=h, json={"username": "master"}).status_code, 400)
        self.assertEqual(self.c.patch(f"/users/{kassir_id}", headers=h, json={"username": "ab"}).status_code, 400)
        r = self.c.patch(f"/users/{kassir_id}", headers=h, json={"username": "yangi_kassir"})
        self.assertEqual(r.status_code, 200, r.text)
        self.assertEqual(self.login("yangi_kassir", "parol-12345"), 200)

    def test_password_changed_in_app_is_not_reverted(self):
        os.environ["ADMIN_PASSWORD_HASH"] = hash_password("Bir-Martalik-Parol-2026!")
        sync_privileged_accounts()
        with SessionLocal() as db:
            admin = db.query(m.User).filter_by(username="admin").first()
            admin.password_hash = hash_password("Ilovada-Ozgartirildi-1!")
            db.commit()
        sync_privileged_accounts()  # server qayta ishga tushdi: xesh o'zgarmagan
        self.assertEqual(self.login("admin", "Ilovada-Ozgartirildi-1!"), 200)

    def test_decoy_password_alerts_and_never_logs_in(self):
        self.assertEqual(self.login("admin", "admin77777"), 401)
        with SessionLocal() as db:
            alerts = db.query(m.Notification).filter(m.Notification.title.like("%Shubhali kirish%")).count()
        self.assertGreaterEqual(alerts, 1)


if __name__ == "__main__":
    unittest.main()
