import os
import tempfile
import unittest
from decimal import Decimal

os.environ.setdefault("DATABASE_URL", f"sqlite:///{os.path.join(tempfile.mkdtemp(), 'sec_test.db')}")
os.environ.setdefault("ADMIN_PASSWORD", "admin-sec-123")

from fastapi.testclient import TestClient  # noqa: E402
from sqlalchemy import select  # noqa: E402

from app import models as m  # noqa: E402
from app.database import Base, SessionLocal, engine  # noqa: E402
from app.main import app  # noqa: E402
from app.security import hash_password  # noqa: E402
from app.services.stock import add_movement  # noqa: E402


class SecurityHardeningTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if engine.dialect.name != "sqlite":
            raise unittest.SkipTest("Faqat vaqtinchalik SQLite bazada ishga tushiriladi")
        Base.metadata.create_all(engine)
        with SessionLocal() as db:
            if not db.scalar(select(m.User).where(m.User.username == "sec_admin")):
                db.add(m.User(
                    username="sec_admin",
                    full_name="Sec Admin",
                    role="admin",
                    password_hash=hash_password("sec-admin-123"),
                    is_active=True,
                ))
                db.commit()
        cls.c = TestClient(app)
        r = cls.c.post("/auth/login", json={"username": "sec_admin", "password": "sec-admin-123"})
        assert r.status_code == 200
        cls.admin_h = {"Authorization": f"Bearer {r.json()['access_token']}"}

        # Foydalanuvchilar
        for uname, role, pw in (
            ("sec_kassir", "kassir", "parol12345"),
            ("sec_ishchi", "ishchi", "parol12345"),
            ("sec_haydovchi", "haydovchi", "parol12345"),
        ):
            res = cls.c.post(
                "/users",
                headers=cls.admin_h,
                json={"username": uname, "full_name": uname, "password": pw, "role": role},
            )
            assert res.status_code == 201

        cls.kassir_token = cls.c.post(
            "/auth/login", json={"username": "sec_kassir", "password": "parol12345"}
        ).json()["access_token"]
        cls.kassir_h = {"Authorization": f"Bearer {cls.kassir_token}"}

        cls.ishchi_h = {
            "Authorization": f"Bearer {cls.c.post('/auth/login', json={'username': 'sec_ishchi', 'password': 'parol12345'}).json()['access_token']}"
        }
        cls.driver_h = {
            "Authorization": f"Bearer {cls.c.post('/auth/login', json={'username': 'sec_haydovchi', 'password': 'parol12345'}).json()['access_token']}"
        }

        with SessionLocal() as db:
            p = db.scalar(select(m.Product).where(m.Product.sku == "SEC-TILE"))
            if p is None:
                p = m.Product(
                    name="Xavfsizlik Plitka",
                    sku="SEC-TILE",
                    qr_code="SEC-TILE",
                    unit="m2",
                    price=Decimal("150000"),
                    cost_price=Decimal("95000"),
                    category="Kafel",
                )
                db.add(p)
                db.flush()
                add_movement(db, product_id=p.id, qty_delta=Decimal("100"), kind=m.MV_OPENING, note="init")
                db.commit()
            cls.prod_id = p.id

    def test_permissions_endpoint_requires_admin(self):
        self.assertEqual(self.c.get("/settings/permissions").status_code, 401)
        orig_res = self.c.get("/settings/permissions", headers=self.kassir_h)
        self.assertEqual(orig_res.status_code, 200)
        orig = orig_res.json()

        payload = {"permissions": {"kassir": {"dashboard": True, "view_cost_price": True}}}
        self.assertEqual(
            self.c.post("/settings/permissions", headers=self.kassir_h, json=payload).status_code,
            403,
        )
        self.assertEqual(
            self.c.post("/settings/permissions", headers=self.ishchi_h, json=payload).status_code,
            403,
        )
        self.assertEqual(
            self.c.post("/settings/permissions", headers=self.admin_h, json={"permissions": orig}).status_code,
            200,
        )

    def test_health_and_setup_db_do_not_leak_internals(self):
        h = self.c.get("/health")
        self.assertEqual(h.status_code, 200)
        self.assertEqual(h.json(), {"status": "ok"})

        s = self.c.get("/setup-db")
        self.assertEqual(s.status_code, 200)
        body = s.json()
        self.assertNotIn("accounts", body)
        self.assertNotIn("trace", body)

    def test_cost_price_hidden_for_non_authorized_roles_and_check_price_works(self):
        # Kassir tannarxni ko'ra olmaydi (0 qaytadi)
        prods_kassir = self.c.get("/products", headers=self.kassir_h).json()
        sec_k = next(p for p in prods_kassir if p["id"] == self.prod_id)
        self.assertEqual(float(sec_k["cost_price"]), 0.0)

        by_code_k = self.c.get("/products/by-code/SEC-TILE", headers=self.kassir_h).json()
        self.assertEqual(float(by_code_k["cost_price"]), 0.0)

        # Admin haqiqiy tannarxni ko'radi
        prods_admin = self.c.get("/products", headers=self.admin_h).json()
        sec_a = next(p for p in prods_admin if p["id"] == self.prod_id)
        self.assertEqual(float(sec_a["cost_price"]), 95000.0)

        # check-price endpoint tannarx raqamini ochmasdan bool qaytaradi
        low = self.c.get(f"/products/{self.prod_id}/check-price?price=90000", headers=self.kassir_h)
        self.assertEqual(low.status_code, 200)
        self.assertTrue(low.json()["below_cost"])

        ok = self.c.get(f"/products/{self.prod_id}/check-price?price=95000", headers=self.kassir_h)
        self.assertEqual(ok.status_code, 200)
        self.assertFalse(ok.json()["below_cost"])

    def test_deliveries_and_notifications_role_checks(self):
        delivery_payload = {
            "vehicle_number": "01A777AA",
            "vehicle_model": "Labo",
            "driver_name": "Test Haydovchi",
            "recipient_name": "Mijoz",
            "items": [],
        }
        self.assertEqual(
            self.c.post("/deliveries", headers=self.ishchi_h, json=delivery_payload).status_code,
            403,
        )
        self.assertEqual(
            self.c.post("/deliveries", headers=self.driver_h, json=delivery_payload).status_code,
            403,
        )
        self.assertEqual(
            self.c.get("/deliveries", headers=self.ishchi_h).status_code,
            403,
        )

        self.assertEqual(
            self.c.post(
                "/notifications",
                headers=self.kassir_h,
                json={"title": "Test", "message": "Xabar", "kind": "info"},
            ).status_code,
            403,
        )

    def test_csv_export_prevents_formula_injection(self):
        exp = self.c.post(
            "/finance/transactions",
            headers=self.admin_h,
            json={"type": "expense", "category": "Boshqa", "amount": 5000, "payment_method": "cash", "note": "=CMD|'/C calc'!A0"},
        )
        self.assertEqual(exp.status_code, 201)
        csv_res = self.c.get("/finance/export", headers=self.admin_h)
        self.assertEqual(csv_res.status_code, 200)
        self.assertIn("'=CMD", csv_res.text)

    def test_blocked_or_disabled_employee_token_rejected_immediately(self):
        # Alohida xodim yaratib, bloklanganda tokeni darhol 401 qaytarishini tekshirish
        created = self.c.post(
            "/users",
            headers=self.admin_h,
            json={"username": "temp_emp", "full_name": "Temp Emp", "password": "parol12345", "role": "kassir"},
        )
        self.assertEqual(created.status_code, 201)
        uid = created.json()["id"]

        login_res = self.c.post("/auth/login", json={"username": "temp_emp", "password": "parol12345"})
        self.assertEqual(login_res.status_code, 200)
        emp_h = {"Authorization": f"Bearer {login_res.json()['access_token']}"}
        self.assertEqual(self.c.get("/auth/me", headers=emp_h).status_code, 200)

        # 1. Admin bloklaydi (is_active=False)
        self.assertEqual(
            self.c.patch(f"/users/{uid}", headers=self.admin_h, json={"is_active": False}).status_code,
            200,
        )
        me_after_block = self.c.get("/auth/me", headers=emp_h)
        self.assertEqual(me_after_block.status_code, 401)
        self.assertEqual(self.c.get("/products", headers=emp_h).status_code, 401)

        # 2. Qayta faollashtirib, can_login=False qilinsa ham darhol 401
        self.c.patch(f"/users/{uid}", headers=self.admin_h, json={"is_active": True, "can_login": False})
        self.assertEqual(self.c.get("/auth/me", headers=emp_h).status_code, 401)

        # Bloklangandan keyin eski token qayta yoqilganda ham o'lik bo'lib qoladi (token_version)
        self.c.patch(f"/users/{uid}", headers=self.admin_h, json={"can_login": True})
        self.assertEqual(self.c.get("/auth/me", headers=emp_h).status_code, 401)

        # Yangi login qilib kirgach, arxivlansa (DELETE /users/{id}) yana darhol 401 bo'ladi
        relogin = self.c.post("/auth/login", json={"username": "temp_emp", "password": "parol12345"})
        self.assertEqual(relogin.status_code, 200)
        emp_h2 = {"Authorization": f"Bearer {relogin.json()['access_token']}"}
        self.assertEqual(self.c.get("/auth/me", headers=emp_h2).status_code, 200)
        self.assertEqual(self.c.delete(f"/users/{uid}", headers=self.admin_h).status_code, 200)
        self.assertEqual(self.c.get("/auth/me", headers=emp_h2).status_code, 401)

    def test_logout_refresh_headers_uploads_and_audit_logs(self):
        # 1. Xavfsizlik sarlavhalari va root da docs yashirilgani
        root_res = self.c.get("/")
        self.assertEqual(root_res.status_code, 200)
        self.assertNotIn("docs", root_res.json())
        self.assertIn("max-age=", root_res.headers.get("strict-transport-security", ""))
        self.assertEqual(root_res.headers.get("x-frame-options"), "DENY")
        self.assertEqual(root_res.headers.get("x-content-type-options"), "nosniff")
        self.assertIn("no-store", root_res.headers.get("cache-control", ""))

        # 2. Refresh va Logout token_version bekor qilishi
        created = self.c.post(
            "/users",
            headers=self.admin_h,
            json={"username": "sec_refresh", "full_name": "Refresh User", "password": "KuchliParol99!", "role": "kassir"},
        )
        self.assertEqual(created.status_code, 201)
        lres = self.c.post("/auth/login", json={"username": "sec_refresh", "password": "KuchliParol99!"})
        self.assertEqual(lres.status_code, 200)
        body = lres.json()
        acc = body["access_token"]
        ref = body["refresh_token"]
        self.assertTrue(ref)

        # Access token /auth/refresh da o'tmaydi, refresh token esa /auth/me da o'tmaydi
        self.assertEqual(self.c.post("/auth/refresh", json={"refresh_token": acc}).status_code, 401)
        self.assertEqual(self.c.get("/auth/me", headers={"Authorization": f"Bearer {ref}"}).status_code, 401)

        # Refresh orqali yangi access token olish
        ref_res = self.c.post("/auth/refresh", json={"refresh_token": ref})
        self.assertEqual(ref_res.status_code, 200)
        acc2 = ref_res.json()["access_token"]
        self.assertEqual(self.c.get("/auth/me", headers={"Authorization": f"Bearer {acc2}"}).status_code, 200)

        # Bir qurilmada chiqish boshqa qurilmani (masalan telefonni) chiqarib yubormaydi
        other = self.c.post("/auth/login", json={"username": "sec_refresh", "password": "KuchliParol99!"}).json()
        self.assertEqual(self.c.post("/auth/logout", headers={"Authorization": f"Bearer {acc2}"}).status_code, 200)
        self.assertEqual(self.c.get("/auth/me", headers={"Authorization": f"Bearer {other['access_token']}"}).status_code, 200)
        self.assertEqual(self.c.post("/auth/refresh", json={"refresh_token": other["refresh_token"]}).status_code, 200)
        # Parol almashtirilsa esa hamma qurilmadagi sessiyalar bekor bo'ladi
        uid = created.json()["id"]
        self.assertEqual(self.c.patch(f"/users/{uid}", headers=self.admin_h,
                                      json={"password": "YangiKuchli77!"}).status_code, 200)
        self.assertEqual(self.c.get("/auth/me", headers={"Authorization": f"Bearer {other['access_token']}"}).status_code, 401)
        self.assertEqual(self.c.post("/auth/refresh", json={"refresh_token": other["refresh_token"]}).status_code, 401)
        self.assertEqual(self.c.post("/auth/refresh", json={"refresh_token": ref}).status_code, 401)

        # 3. Himoyalangan mijoz rasmlari (/uploads/customers/...)
        png_bytes = b"\x89PNG\r\n\x1a\n" + b"\x00" * 32
        up = self.c.post(
            "/customers/upload-image",
            headers=self.admin_h,
            files={"file": ("id.png", png_bytes, "image/png")},
        )
        self.assertEqual(up.status_code, 200)
        signed_url = up.json()["image_url"]
        raw_url = signed_url.split("?", 1)[0]
        self.assertEqual(self.c.get(raw_url).status_code, 401)
        self.assertEqual(self.c.get(f"{raw_url}?exp=9999999999&sig=bad").status_code, 401)
        self.assertEqual(self.c.get(signed_url).status_code, 200)
        self.assertEqual(self.c.get(raw_url, headers=self.kassir_h).status_code, 200)

        # 4. Audit logs faqat Admin/Master uchun
        self.assertEqual(self.c.get("/audit-logs", headers=self.kassir_h).status_code, 403)
        logs = self.c.get("/audit-logs?limit=20", headers=self.admin_h)
        self.assertEqual(logs.status_code, 200)
        self.assertTrue(any(row["action"] == "logout" for row in logs.json()))

        # 5. Zaxira HMAC imzo tekshiruvi
        dump = self.c.get("/backup/sql", headers=self.admin_h).text
        self.assertIn("-- HMAC-SHA256:", dump)
        tampered = dump.replace("TO'LIQ ZAXIRA NUSXASI", "BUZILGAN NOM")
        self.assertEqual(
            self.c.post("/backup/restore", headers=self.admin_h, files={"file": ("t.sql", tampered.encode())}).status_code,
            400,
        )

    def test_backup_device_token_is_backup_only_and_revocable(self):
        self.assertEqual(self.c.post("/backup/device-token", headers=self.kassir_h).status_code, 403)
        created = self.c.post("/users", headers=self.admin_h, json={
            "username": "zaxira_admin", "full_name": "Z", "password": "KuchliParol99!", "role": "admin"})
        self.assertEqual(created.status_code, 201)
        lres = self.c.post("/auth/login", json={"username": "zaxira_admin", "password": "KuchliParol99!"})
        own_h = {"Authorization": f"Bearer {lres.json()['access_token']}"}
        token = self.c.post("/backup/device-token", headers=own_h).json()["token"]
        dev_h = {"Authorization": f"Bearer {token}"}

        # Faqat zaxira olishga yaraydi, boshqa hech narsaga
        dump = self.c.get("/backup/auto", headers=dev_h)
        self.assertEqual(dump.status_code, 200)
        self.assertIn("-- HMAC-SHA256:", dump.text)
        for path in ("/auth/me", "/backup/sql", "/backup/excel", "/products", "/users"):
            self.assertEqual(self.c.get(path, headers=dev_h).status_code, 401, path)
        self.assertEqual(self.c.post("/auth/refresh", json={"refresh_token": token}).status_code, 401)
        self.assertEqual(self.c.post(
            "/backup/restore", headers=dev_h, files={"file": ("b.sql", dump.content)}).status_code, 401)

        # Oddiy sessiya tokenlari bu yo'ldan o'tmaydi
        for h in ({}, self.kassir_h, self.admin_h):
            self.assertEqual(self.c.get("/backup/auto", headers=h).status_code, 401)

        # Admin chiqib ketsa ham ishlaydi, paroli almashsa bekor bo'ladi
        self.assertEqual(self.c.post("/auth/logout", headers=own_h).status_code, 200)
        self.assertEqual(self.c.get("/backup/auto", headers=dev_h).status_code, 200)
        with SessionLocal() as db:
            db.get(m.User, created.json()["id"]).password_hash = hash_password("YangiParol88!")
            db.commit()
        self.assertEqual(self.c.get("/backup/auto", headers=dev_h).status_code, 401)


if __name__ == "__main__":
    unittest.main()
