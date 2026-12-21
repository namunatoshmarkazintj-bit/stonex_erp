"""Phase 4 testlari: Autonomous AI Agent, Task Automation, Proactive Notifications, Advisor, Audit, Autonomy & Recovery (>= 50 holat)."""
from __future__ import annotations

import sys
import unittest
from datetime import datetime, timedelta
from decimal import Decimal
from pathlib import Path

from fastapi.testclient import TestClient
from sqlalchemy import create_engine, select
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

BACKEND = Path(__file__).resolve().parent.parent
if str(BACKEND) not in sys.path:
    sys.path.insert(0, str(BACKEND))

from app import models as m  # noqa: E402
from app import roles  # noqa: E402
from app.database import Base, get_db  # noqa: E402
from app.main import app  # noqa: E402
from app.security import hash_password  # noqa: E402
from app.services import ai_agent  # noqa: E402
from app.services.stock import add_movement  # noqa: E402


class Phase4Tests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.engine = create_engine(
            "sqlite://",
            connect_args={"check_same_thread": False},
            poolclass=StaticPool,
        )
        Base.metadata.create_all(cls.engine)
        cls.Session = sessionmaker(bind=cls.engine, expire_on_commit=False)

        def _override_db():
            db = cls.Session()
            try:
                yield db
            finally:
                db.close()

        app.dependency_overrides[get_db] = _override_db
        cls.client = TestClient(app)

        db = cls.Session()
        cls.admin = m.User(
            username="admin_p4",
            full_name="Admin Phase4",
            role=roles.ADMIN,
            password_hash=hash_password("pass123"),
            is_active=True,
        )
        cls.cashier = m.User(
            username="cashier_p4",
            full_name="Kassir Phase4",
            role=roles.CASHIER,
            password_hash=hash_password("pass123"),
            is_active=True,
        )
        db.add_all([cls.admin, cls.cashier])
        db.flush()

        cls.cust = m.Customer(name="Ali Ganiyev", phone="+998901112233")
        cls.cust2 = m.Customer(name="Vali Karimov", phone="+998902223344")
        db.add_all([cls.cust, cls.cust2])

        cls.p_low = m.Product(
            name="Krea 044 Oq Marmar 60x60",
            category="Kafel",
            sku="KR44P4",
            unit="m2",
            min_stock=Decimal("20"),
            price=Decimal("150000"),
            cost_price=Decimal("100000"),
            is_active=True,
        )
        cls.p_zero = m.Product(
            name="Anora Qora Granit 120x60",
            category="Kafel",
            sku="AN120P4",
            unit="m2",
            min_stock=Decimal("10"),
            price=Decimal("220000"),
            cost_price=Decimal("160000"),
            is_active=True,
        )
        cls.p_disc = m.Product(
            name="Tafovut Kafel 30x60",
            category="Kafel",
            sku="TF30P4",
            unit="m2",
            min_stock=Decimal("10"),
            price=Decimal("90000"),
            cost_price=Decimal("60000"),
            is_active=True,
        )
        db.add_all([cls.p_low, cls.p_zero, cls.p_disc])
        db.flush()

        add_movement(db, product_id=cls.p_low.id, qty_delta=Decimal("8"), kind=m.MV_OPENING,
                     note="Kam qoldiq", user_id=cls.admin.id)
        add_movement(db, product_id=cls.p_disc.id, qty_delta=Decimal("30"), kind=m.MV_OPENING,
                     note="Tafovut test", user_id=cls.admin.id)
        # Qasddan ombor tafovuti (stock != movement sum)
        cls.p_disc.stock = Decimal("22")

        now = m.get_server_now()
        # Muddati o'tgan qarz + savdo tarixi
        old_due = (now - timedelta(days=5)).strftime("%d.%m.%Y")
        s1 = m.Sale(
            customer_id=cls.cust.id,
            cashier_id=cls.admin.id,
            total=Decimal("1500000"),
            total_cost=Decimal("1000000"),
            paid=Decimal("500000"),
            status="completed",
            note=f"[Nasiya muddati: {old_due}]",
            created_at=now - timedelta(days=10),
        )
        db.add(s1)
        db.flush()
        db.add(m.SaleItem(
            sale_id=s1.id, product_id=cls.p_low.id, product_name=cls.p_low.name,
            quantity=Decimal("10"), unit_price=Decimal("150000"), unit_cost=Decimal("100000"),
            line_total=Decimal("1500000"),
        ))
        db.add(m.Payment(sale_id=s1.id, amount=Decimal("500000"), method="cash"))

        # Savdo keskin tushishini ko'rsatish uchun o'tgan haftada katta savdo
        s_prev = m.Sale(
            customer_id=cls.cust2.id,
            cashier_id=cls.admin.id,
            total=Decimal("20000000"),
            total_cost=Decimal("14000000"),
            paid=Decimal("0"),
            status="completed",
            created_at=now - timedelta(days=9),
        )
        db.add(s_prev)
        db.flush()
        db.add(m.SaleItem(
            sale_id=s_prev.id, product_id=cls.p_zero.id, product_name=cls.p_zero.name,
            quantity=Decimal("90"), unit_price=Decimal("220000"), unit_cost=Decimal("160000"),
            line_total=Decimal("19800000"),
        ))

        # Xarajatlar
        db.add(m.Expense(type="expense", note="Elektr energiya", category="Kommunal", amount=Decimal("2500000"), created_by=cls.admin.id))
        db.add(m.Expense(type="expense", note="Transport", category="Logistika", amount=Decimal("1200000"), created_by=cls.admin.id))

        # Xatoli action
        db.add(m.AiAction(
            user_id=cls.admin.id, user_name="Admin Phase4", tool="create_sale",
            question="Xatoli test", params_json="{}", summary="Test xato amal",
            status="failed", error="Ombor yetarli emas",
            expires_at=now + timedelta(minutes=15),
        ))
        db.commit()
        db.close()

        cls.admin_tok = cls._login("admin_p4", "pass123")
        cls.cashier_tok = cls._login("cashier_p4", "pass123")

    @classmethod
    def tearDownClass(cls):
        app.dependency_overrides.clear()

    @classmethod
    def _login(cls, u: str, p: str) -> str:
        r = cls.client.post("/auth/login", json={"username": u, "password": p})
        assert r.status_code == 200, r.text
        return r.json()["access_token"]

    def _hdr(self, admin: bool = True) -> dict[str, str]:
        return {"Authorization": f"Bearer {self.admin_tok if admin else self.cashier_tok}"}

    # ------------------------------------------------------------ 1. AUTONOMOUS & MULTI-STEP (12 holat)
    def test_01_decompose_and_multistep_execution(self):
        cmds = [
            ("Bugungi savdolarni tahlil qil, qarzdorlarni aniqlab, umumiy hisobot tayyorla", 3),
            ("Ali Ganiyevning oxirgi savdolarini tekshir, qarzini aniqlab, to'lov muddatini ko'rsat", 3),
            ("Omborda qancha Krea 044 qoldi va eng foydali mahsulotlar", 2),
            ("Bugungi tushum; xarajatlar; sof foyda", 3),
        ]
        for cmd, min_steps in cmds:
            with self.subTest(cmd=cmd):
                r = self.client.post("/ai/agent/execute", json={"command": cmd}, headers=self._hdr())
                self.assertEqual(r.status_code, 200, r.text)
                body = r.json()
                self.assertGreaterEqual(body["steps_count"], min_steps)
                self.assertTrue(body["answer"])
                self.assertIsNotNone(body["audit_id"])

    # ------------------------------------------------------------ 2. AUTONOMY LEVELS (10 holat)
    def test_02_autonomy_levels_enforcement(self):
        # Level 1 -> 3 -> 2
        for lvl in (1, 2, 3):
            with self.subTest(lvl=lvl):
                r = self.client.put("/ai/agent/autonomy", json={"level": lvl}, headers=self._hdr())
                self.assertEqual(r.status_code, 200, r.text)
                self.assertEqual(r.json()["level"], lvl)
                g = self.client.get("/ai/agent/autonomy", headers=self._hdr())
                self.assertEqual(g.json()["level"], lvl)

        # Level 1 (READ ONLY) o'zgartiruvchi amalni bloklaydi
        r1 = self.client.post(
            "/ai/agent/execute",
            json={"command": "Yangi mahsulot qo'sh: Test99, narxi 50000", "autonomy_level": 1},
            headers=self._hdr(),
        )
        self.assertEqual(r1.status_code, 200, r1.text)
        self.assertEqual(r1.json()["status"], "blocked")
        self.assertEqual(len(r1.json()["pending_actions"]), 0)

        # Level 2 va Level 3 moliyaviy/o'zgartiruvchi amalni tasdiqsiz bajarmaydi
        for lvl in (2, 3):
            with self.subTest(confirm_lvl=lvl):
                r = self.client.post(
                    "/ai/agent/execute",
                    json={"command": "Yangi mahsulot qo'sh: Test100, narxi 55000", "autonomy_level": lvl},
                    headers=self._hdr(),
                )
                self.assertEqual(r.status_code, 200, r.text)
                self.assertEqual(r.json()["status"], "pending_confirm")
                self.assertEqual(len(r.json()["pending_actions"]), 1)

    # ------------------------------------------------------------ 3. TASK AUTOMATION (12 holat)
    def test_03_task_automation_schedules_and_conditions(self):
        schedules = ["once", "daily", "weekly", "monthly"]
        created_ids = []
        for sc in schedules:
            with self.subTest(schedule=sc):
                r = self.client.post(
                    "/ai/agent/tasks",
                    json={"title": f"Vazifa {sc}", "command": "Bugungi savdo qancha?", "schedule_type": sc, "autonomy_level": 3},
                    headers=self._hdr(),
                )
                self.assertEqual(r.status_code, 201, r.text)
                tid = r.json()["id"]
                created_ids.append(tid)
                run_r = self.client.post(f"/ai/agent/tasks/{tid}/run", headers=self._hdr())
                self.assertEqual(run_r.status_code, 200, run_r.text)
                self.assertEqual(run_r.json()["status"], "ok")

        # Bir martalik vazifa bajarilgach is_active=False bo'ladi
        tasks_list = self.client.get("/ai/agent/tasks", headers=self._hdr()).json()
        once_task = next(t for t in tasks_list if t["id"] == created_ids[0])
        self.assertFalse(once_task["is_active"])

        # Shart asosida: low_stock bajariladi, high threshold (0) o'tkazib yuboriladi
        c1 = self.client.post(
            "/ai/agent/tasks",
            json={"title": "Shartli kam qoldiq", "command": "Proaktiv tekshiruv", "schedule_type": "conditional",
                  "condition": {"metric": "low_stock", "threshold": 15}, "autonomy_level": 3},
            headers=self._hdr(),
        ).json()
        r_c1 = self.client.post(f"/ai/agent/tasks/{c1['id']}/run", headers=self._hdr()).json()
        self.assertEqual(r_c1["status"], "ok")

        c2 = self.client.post(
            "/ai/agent/tasks",
            json={"title": "Shart bajarilmaydi", "command": "Umumiy hisobot", "schedule_type": "conditional",
                  "condition": {"metric": "low_stock", "threshold": -5}, "autonomy_level": 3},
            headers=self._hdr(),
        ).json()
        r_c2 = self.client.post(f"/ai/agent/tasks/{c2['id']}/run", headers=self._hdr()).json()
        self.assertEqual(r_c2["status"], "skipped")

        # Toggle, run-due, delete, invalid schedule
        tog = self.client.patch(f"/ai/agent/tasks/{c1['id']}/toggle", headers=self._hdr())
        self.assertEqual(tog.status_code, 200)
        due_r = self.client.post("/ai/agent/tasks/run-due", headers=self._hdr())
        self.assertEqual(due_r.status_code, 200)
        del_r = self.client.delete(f"/ai/agent/tasks/{c2['id']}", headers=self._hdr())
        self.assertTrue(del_r.json()["deleted"])
        bad = self.client.post(
            "/ai/agent/tasks",
            json={"title": "Xato", "command": "Test", "schedule_type": "hourly"},
            headers=self._hdr(),
        )
        self.assertEqual(bad.status_code, 400)

    # ------------------------------------------------------------ 4. PROACTIVE NOTIFICATIONS (8 holat)
    def test_04_proactive_notifications_all_events(self):
        r = self.client.post("/ai/agent/proactive-scan?force=true", headers=self._hdr())
        self.assertEqual(r.status_code, 200, r.text)
        alerts = r.json()["alerts"]
        cats = {a["category"] for a in alerts}
        for expected in ("low_stock", "overdue_debt", "sales_drop", "stock_discrepancy", "unpaid_payment", "failed_operation"):
            with self.subTest(category=expected):
                self.assertIn(expected, cats)

        # Notification jadvaliga yozilganini tekshirish
        db = self.Session()
        notifs = db.scalars(select(m.Notification).where(m.Notification.kind == m.NOTIF_AI)).all()
        db.close()
        self.assertGreaterEqual(len(notifs), 6)

    # ------------------------------------------------------------ 5. SMART BUSINESS ADVISOR (7 holat)
    def test_05_smart_business_advisor(self):
        r = self.client.get("/ai/agent/advisor", headers=self._hdr())
        self.assertEqual(r.status_code, 200, r.text)
        body = r.json()
        for key in ("produce_more", "reorder", "risky_customers", "top_profit_products", "cost_reduction"):
            with self.subTest(advisor_key=key):
                self.assertIsInstance(body[key], list)
                self.assertGreater(len(body[key]), 0)

        # Tabiiy tilda /ai/ask orqali maslahat so'rash
        for q in ("Biznes bo'yicha maslahat ber", "Xarajatlarni qayerda kamaytirish mumkin?"):
            with self.subTest(q=q):
                ans = self.client.post("/ai/ask", json={"question": q}, headers=self._hdr())
                self.assertEqual(ans.status_code, 200)
                self.assertEqual(ans.json()["tool"], "business_advisor")

    # ------------------------------------------------------------ 6. ERROR RECOVERY & DUPLICATE PREVENTION (6 holat)
    def test_06_error_recovery_and_idempotency(self):
        # Xatoli vazifa yaratish
        db = self.Session()
        t_err = m.AiAutomationTask(
            user_id=self.admin.id, user_name="Admin Phase4",
            title="Xatoli test vazifa", command="Bugungi savdo qancha?",
            schedule_type="daily", autonomy_level=3, is_active=True,
            last_status="error", last_error="Vaqtinchalik ulanish xatosi",
        )
        t_done = m.AiAutomationTask(
            user_id=self.admin.id, user_name="Admin Phase4",
            title="Allaqachon bajarilgan", command="Bugungi savdo qancha?",
            schedule_type="daily", autonomy_level=3, is_active=True,
            last_status="error", last_error="Qayta tekshiruv",
            idempotency_key="done-key-123",
        )
        db.add_all([t_err, t_done])
        db.flush()
        db.add(m.AiAuditLog(
            user_id=self.admin.id, user_name="Admin Phase4",
            command="Bugungi savdo qancha?", function_name="sales_total",
            autonomy_level=3, status="ok", idempotency_key="done-key-123",
        ))
        db.commit()
        err_id, done_id = t_err.id, t_done.id
        db.close()

        rec = self.client.get("/ai/agent/recovery", headers=self._hdr())
        self.assertEqual(rec.status_code, 200)
        self.assertGreaterEqual(len(rec.json()["failed_tasks"]), 1)
        self.assertGreaterEqual(len(rec.json()["failed_actions"]), 1)

        # Takrorlanishning oldini olish
        skip_r = self.client.post(f"/ai/agent/tasks/{done_id}/retry", headers=self._hdr())
        self.assertEqual(skip_r.status_code, 200)
        self.assertFalse(skip_r.json()["retried"])

        # Haqiqiy xatoli vazifani tiklash
        ok_r = self.client.post(f"/ai/agent/tasks/{err_id}/retry", headers=self._hdr())
        self.assertEqual(ok_r.status_code, 200)
        self.assertTrue(ok_r.json()["retried"])
        self.assertEqual(ok_r.json()["status"], "ok")

    # ------------------------------------------------------------ 7. AUDIT LOG & PERMISSIONS (5 holat)
    def test_07_audit_log_and_permissions(self):
        audit = self.client.get("/ai/agent/audit?limit=50", headers=self._hdr())
        self.assertEqual(audit.status_code, 200)
        logs = audit.json()
        self.assertGreaterEqual(len(logs), 5)
        self.assertTrue(all("command" in x and "function_name" in x and "status" in x for x in logs))

        # Sotuvchi/kassir uchun 403
        for method, path in (
            ("GET", "/ai/agent/autonomy"),
            ("POST", "/ai/agent/execute"),
            ("GET", "/ai/agent/advisor"),
            ("GET", "/ai/agent/audit"),
        ):
            with self.subTest(path=path):
                r = self.client.request(method, path, json={"command": "test"} if method == "POST" else None,
                                        headers=self._hdr(admin=False))
                self.assertEqual(r.status_code, 403)


if __name__ == "__main__":
    unittest.main()
