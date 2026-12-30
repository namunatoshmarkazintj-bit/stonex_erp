"""Eshikdagi QR skaner: toq skan — kirdi, juft — chiqdi; 15 daqiqa ichidagi teskari juftlik hisoblanmaydi;
tasdiqlangan skan o'z vaqtidan hisoblanadi; tanaffus ishlagan soatga kirmaydi."""
import os
import tempfile
import unittest
from datetime import datetime, timedelta
from decimal import Decimal
from unittest import mock

os.environ.setdefault("DATABASE_URL", "sqlite:///" + os.path.join(tempfile.mkdtemp(), "scan.db"))
os.environ.setdefault("ADMIN_PASSWORD", "admin-test-123")

from fastapi.testclient import TestClient  # noqa: E402

from app import models as m  # noqa: E402
from app.database import Base, SessionLocal, engine  # noqa: E402
from app.main import app  # noqa: E402
from app.routers import attendance as att  # noqa: E402
from app.security import hash_password  # noqa: E402

DAY = "2026-11-10"


def at(hm: str) -> datetime:
    h, mi = (int(x) for x in hm.split(":"))
    return datetime(2026, 11, 10, h, mi)


class ScanTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        Base.metadata.create_all(engine)
        with SessionLocal() as db:
            for u, r in (("kadmin", "admin"), ("kkassa", "kassir"), ("kali", "ishchi"), ("kvali", "ishchi"),
                         ("kgul", "ishchi"), ("kbek", "ishchi"), ("koff", "ishchi"), ("ktel", "ishchi"), ("kt15", "ishchi")):
                db.add(m.User(username=u, full_name=u.upper(), role=r, password_hash=hash_password("p"),
                              is_active=True, salary=Decimal(3000000)))
            db.commit()
            cls.ids = {u.username: u.id for u in db.query(m.User)}
        cls.c = TestClient(app)

        def login(u):
            t = cls.c.post("/auth/login", json={"username": u, "password": "p"}).json()["access_token"]
            return {"Authorization": f"Bearer {t}"}
        cls.h, cls.k, cls.w = login("kadmin"), login("kkassa"), login("kali")
        cls.c.post("/attendance/shift-config", headers=cls.h, json={
            "start_time": "08:00", "end_time": "18:00", "grace_minutes": 10, "daily_hours": 8,
            "auto_checkout": True})

    def badge(self, user):
        r = self.c.get(f"/attendance/badge/{self.ids[user]}", headers=self.h)
        self.assertEqual(r.status_code, 200, r.text)
        return r.json()["code"]

    def scan(self, user, hm, headers=None, code=None):
        with mock.patch.object(att, "get_server_now", return_value=at(hm)):
            return self.c.post("/attendance/scan", headers=headers or self.k,
                               json={"code": code or self.badge(user), "device": "Eshik"})

    def day(self, user):
        with SessionLocal() as db:
            return db.query(m.Attendance).filter_by(user_id=self.ids[user], date=DAY).one_or_none()

    def test_1_in_out_and_short_break_not_counted(self):
        r = self.scan("kali", "07:55").json()
        self.assertEqual((r["kind"], r["result"]), ("in", "confirmed_later"))
        # 12:00 chiqdi, 12:10 qaytdi: tanaffus hisoblanmaydi (ikkalasi bekor)
        self.assertEqual(self.scan("kali", "12:00").json()["kind"], "out")
        r = self.scan("kali", "12:10").json()
        self.assertEqual((r["kind"], r["result"]), ("in", "cancelled_pair"))
        self.assertEqual(self.scan("kali", "17:55").json()["kind"], "out")
        d = self.day("kali")
        self.assertEqual((d.check_in, d.check_out, d.status), (at("07:55"), at("17:55"), "present"))
        self.assertEqual(d.worked_hours, Decimal("10.00"))

    def test_2_enter_and_leave_within_15_min_is_ignored(self):
        # 8:00 kirdi, 8:05 chiqib ketdi (narsa olib) -> hisoblanmaydi; 8:30 keldi -> kechikkan
        self.scan("kvali", "08:00")
        r = self.scan("kvali", "08:05").json()
        self.assertEqual((r["kind"], r["result"]), ("out", "cancelled_pair"))
        self.assertIsNone(self.day("kvali"))  # hech narsa yozilmaydi
        self.assertEqual(self.scan("kvali", "08:30").json()["kind"], "in")
        d = self.day("kvali")
        self.assertEqual((d.check_in, d.status), (at("08:30"), "late"))

    def test_3_confirmed_break_is_excluded_from_hours(self):
        self.scan("kgul", "08:00")
        self.scan("kgul", "13:00")  # chiqdi, 15 daqiqadan ko'p yo'q
        self.scan("kgul", "14:00")  # qaytdi
        self.scan("kgul", "18:00")
        d = self.day("kgul")
        self.assertEqual(d.worked_hours, Decimal("9.00"))  # 5 + 4 soat, 1 soat tanaffus kirmaydi
        self.assertEqual((d.check_in, d.check_out), (at("08:00"), at("18:00")))

    def test_4_double_read_is_one_scan_and_open_day_closes_at_shift_end(self):
        code = self.badge("kbek")
        self.scan("kbek", "08:00", code=code)
        with mock.patch.object(att, "get_server_now", return_value=at("08:00") + timedelta(seconds=5)):
            r = self.c.post("/attendance/scan", headers=self.k, json={"code": code}).json()
        self.assertEqual(r["result"], "repeat")
        with SessionLocal() as db:
            self.assertEqual(db.query(m.AttendanceScan).filter_by(user_id=self.ids["kbek"]).count(), 1)
        # chiqishni skanerlamay ketdi: ish vaqti tugagach 18:00 da yopiladi
        with mock.patch.object(att, "get_server_now", return_value=at("19:00")):
            self.c.get(f"/attendance?date={DAY}", headers=self.h)
        d = self.day("kbek")
        self.assertEqual((d.check_out, d.worked_hours), (at("18:00"), Decimal("10.00")))

    def test_5_security(self):
        code = self.badge("kali")
        self.assertEqual(self.c.post("/attendance/scan", json={"code": code}).status_code, 401)
        self.assertEqual(self.c.post("/attendance/scan", headers=self.w, json={"code": code}).status_code, 403)
        self.assertEqual(self.c.post("/attendance/scan", headers=self.k, json={"code": "NKX1-yolgon"}).status_code, 404)
        self.assertEqual(self.c.get(f"/attendance/badge/{self.ids['kali']}", headers=self.k).status_code, 403)
        # karta yangilansa eskisi ishlamaydi
        new = self.c.post(f"/attendance/badge/{self.ids['kali']}/renew", headers=self.h).json()["code"]
        self.assertNotEqual(new, code)
        self.assertEqual(self.c.post("/attendance/scan", headers=self.k, json={"code": code}).status_code, 404)
        self.assertTrue(new.startswith("NKX1-") and len(new) >= 20)

    def test_6_scans_list(self):
        r = self.c.get(f"/attendance/scans?date={DAY}", headers=self.k)
        self.assertEqual(r.status_code, 200)
        rows = r.json()
        self.assertTrue(any(x["cancelled"] for x in rows))
        self.assertTrue(all(x["full_name"] for x in rows))
        self.assertEqual(self.c.get(f"/attendance/scans?date={DAY}", headers=self.w).status_code, 403)

    def test_7_phone_qr_one_time_and_expiring(self):
        t = self.c.post("/auth/login", json={"username": "kvali", "password": "p"}).json()["access_token"]
        vh = {"Authorization": f"Bearer {t}"}
        q = self.c.get("/attendance/my-qr", headers=vh)
        self.assertEqual(q.status_code, 200, q.text)
        code = q.json()["code"]
        self.assertTrue(code.startswith("NKX2-"))
        r = self.scan("kvali", "15:00", code=code)
        self.assertEqual(r.status_code, 200, r.text)
        # Shu kodni qayta ishlatib (rasmga olib yuborib) bo'lmaydi
        self.assertEqual(self.scan("kvali", "16:00", code=code).status_code, 409)
        # Soxta imzo
        bad = code[:-3] + ("aaa" if not code.endswith("aaa") else "bbb")
        self.assertEqual(self.scan("kvali", "16:00", code=bad).status_code, 404)
        # Muddati o'tgan kod
        code2 = self.c.get("/attendance/my-qr", headers=vh).json()["code"]
        real = att.time_mod.time()
        with mock.patch.object(att.time_mod, "time", return_value=real + 120):
            self.assertEqual(self.scan("kvali", "16:00", code=code2).status_code, 410)
        # Karta yangilansa telefondagi eski kodlar ham ishlamaydi
        code3 = self.c.get("/attendance/my-qr", headers=vh).json()["code"]
        self.c.post(f"/attendance/badge/{self.ids['kvali']}/renew", headers=self.h)
        self.assertEqual(self.scan("kvali", "16:00", code=code3).status_code, 404)
        # Xo'jayinga QR yo'q
        self.assertEqual(self.c.get("/attendance/my-qr", headers=self.h).status_code, 404)

    def test_8_offline_queue_late_and_out_of_order(self):
        code = self.badge("koff")
        self.scan("koff", "08:00", code=code)  # internet bor edi
        # Internet yo'q edi: 12:00 chiqdi, 12:10 qaytdi; navbat kechikib, hatto teskari tartibda keldi
        with mock.patch.object(att, "get_server_now", return_value=at("13:00")):
            for hm in ("12:10", "12:00"):
                r = self.c.post("/attendance/scan", headers=self.k,
                                json={"code": code, "scanned_at": f"{DAY}T{hm}:00+05:00"})
                self.assertEqual(r.status_code, 200, r.text)
            # Navbat qayta yuborildi (javob yo'qolgan): takror yozilmaydi
            r = self.c.post("/attendance/scan", headers=self.k,
                            json={"code": code, "scanned_at": f"{DAY}T12:00:00+05:00"})
            self.assertEqual(r.json()["result"], "repeat")
        with SessionLocal() as db:
            rows = db.query(m.AttendanceScan).filter_by(user_id=self.ids["koff"]).order_by(m.AttendanceScan.scanned_at).all()
            self.assertEqual([(r.kind, r.cancelled) for r in rows], [("in", False), ("out", True), ("in", True)])
        self.scan("koff", "17:00", code=code)
        d = self.day("koff")
        self.assertEqual(d.worked_hours, Decimal("9.00"))  # 10 daqiqalik chiqish hisoblanmadi
        # Kelajakdagi vaqt rad etiladi
        with mock.patch.object(att, "get_server_now", return_value=at("13:00")):
            r = self.c.post("/attendance/scan", headers=self.k,
                            json={"code": code, "scanned_at": f"{DAY}T15:00:00+05:00"})
        self.assertEqual(r.status_code, 400)

    def test_9_phone_offline_code(self):
        import hashlib
        import hmac as _h
        t = self.c.post("/auth/login", json={"username": "ktel", "password": "p"}).json()["access_token"]
        key = self.c.get("/attendance/my-qr-key", headers={"Authorization": f"Bearer {t}"}).json()["key"]
        uid = self.ids["ktel"]
        when = datetime(2026, 11, 10, 9, 0, tzinfo=att.UZB_TZ)
        step = int(when.timestamp()) // 30

        def code_for(st):
            sig = _h.new(key.encode(), f"{uid}:{st}".encode(), hashlib.sha256).hexdigest()[:24]
            return f"NKX3-{uid}-{st}-{sig}"
        with mock.patch.object(att, "get_server_now", return_value=at("09:30")):
            ok = self.c.post("/attendance/scan", headers=self.k,
                             json={"code": code_for(step), "scanned_at": when.isoformat()})
            self.assertEqual(ok.status_code, 200, ok.text)
            self.assertEqual(ok.json()["kind"], "in")
            again = self.c.post("/attendance/scan", headers=self.k,
                                json={"code": code_for(step), "scanned_at": (when + timedelta(minutes=1)).isoformat()})
            self.assertEqual(again.status_code, 409)  # bir martalik
            old = self.c.post("/attendance/scan", headers=self.k,
                              json={"code": code_for(step - 20), "scanned_at": (when + timedelta(minutes=2)).isoformat()})
            self.assertEqual(old.status_code, 410)  # 10 daqiqa oldingi kod
            fake = self.c.post("/attendance/scan", headers=self.k,
                               json={"code": f"NKX3-{uid}-{step + 1}-{'0' * 24}", "scanned_at": when.isoformat()})
            self.assertEqual(fake.status_code, 404)

    def test_10_phone_code_every_15_seconds(self):
        import hashlib
        import hmac as _h
        t = self.c.post("/auth/login", json={"username": "kt15", "password": "p"}).json()["access_token"]
        j = self.c.get("/attendance/my-qr-key", headers={"Authorization": f"Bearer {t}"}).json()
        self.assertEqual(j["step"], 15)
        key, uid = j["key"], self.ids["kt15"]
        when = datetime(2026, 11, 10, 10, 0, tzinfo=att.UZB_TZ)
        st = int(when.timestamp()) // 15

        def nkx4(step):
            sig = _h.new(key.encode(), f"{uid}:{step}:15".encode(), hashlib.sha256).hexdigest()[:24]
            return f"NKX4-{uid}-{step}-{sig}"

        def post(code, minutes=0):
            with mock.patch.object(att, "get_server_now", return_value=at("10:30")):
                return self.c.post("/attendance/scan", headers=self.k, json={
                    "code": code, "scanned_at": (when + timedelta(minutes=minutes)).isoformat()})
        self.assertEqual(post(nkx4(st)).status_code, 200)
        self.assertEqual(post(nkx4(st), 1).status_code, 409)       # bir martalik
        self.assertEqual(post(nkx4(st - 9), 2).status_code, 410)   # 2 daqiqadan eski (9 x 15 s)
        # Eski 30 soniyalik kod imzosini NKX4 deb ko'rsatib bo'lmaydi
        old_sig = _h.new(key.encode(), f"{uid}:{st}".encode(), hashlib.sha256).hexdigest()[:24]
        self.assertEqual(post(f"NKX4-{uid}-{st}-{old_sig}", 3).status_code, 404)


if __name__ == "__main__":
    unittest.main()
