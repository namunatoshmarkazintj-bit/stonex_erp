"""Phase 6 Testlari: Multi-Agent Ecosystem, 15 modul va >= 100 kompleks test holati."""
from __future__ import annotations

import io
import os
import sys
import unittest
import zipfile
from datetime import timedelta
from decimal import Decimal
from pathlib import Path
from unittest.mock import patch

from fastapi.testclient import TestClient
from PIL import Image
from sqlalchemy import create_engine, func, select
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
from app.services.stock import add_movement  # noqa: E402


def _make_xlsx() -> bytes:
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w") as zf:
        zf.writestr("xl/sharedStrings.xml", "<sst><si><t>Krea 888</t></si><si><t>155000</t></si></sst>")
        zf.writestr(
            "xl/worksheets/sheet1.xml",
            '<worksheet><sheetData><row><c t="s"><v>0</v></c><c t="s"><v>1</v></c></row></sheetData></worksheet>',
        )
    return buf.getvalue()


def _make_docx() -> bytes:
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w") as zf:
        zf.writestr("word/document.xml", '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body><w:p><w:r><w:t>Namuna Tosh Jilo Shartnoma 4500000</w:t></w:r></w:p></w:body></w:document>')
    return buf.getvalue()


def _make_png() -> bytes:
    buf = io.BytesIO()
    Image.new("RGB", (32, 32), (240, 240, 240)).save(buf, format="PNG")
    return buf.getvalue()


class Phase6EnterpriseTests(unittest.TestCase):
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
            username="admin_p6", full_name="Admin Phase6", role=roles.ADMIN,
            password_hash=hash_password("pass123"), is_active=True,
        )
        cls.cashier = m.User(
            username="cashier_p6", full_name="Kassir Phase6", role=roles.CASHIER,
            password_hash=hash_password("pass123"), is_active=True,
        )
        db.add_all([cls.admin, cls.cashier])
        db.flush()

        cls.c1 = m.Customer(name="Ali Ganiyev", phone="+998901234567")
        cls.c2 = m.Customer(name="Vali Olimov", phone="+998907654321")
        db.add_all([cls.c1, cls.c2])

        cls.p1 = m.Product(
            name="Krea 044 Oq Marmar 60x60", category="Kafel", sku="KR044P6", unit="m2",
            min_stock=Decimal("15"), price=Decimal("120000"), cost_price=Decimal("90000"),
            color="oq", is_active=True,
        )
        cls.p2 = m.Product(
            name="Anora Qora Granit 120x60", category="Kafel", sku="AN120P6", unit="m2",
            min_stock=Decimal("10"), price=Decimal("185000"), cost_price=Decimal("140000"),
            color="qora", is_active=True,
        )
        cls.p3 = m.Product(
            name="Zararli Kafel 30x60", category="Kafel", sku="ZR30P6", unit="m2",
            min_stock=Decimal("10"), price=Decimal("80000"), cost_price=Decimal("95000"),
            is_active=True,
        )
        db.add_all([cls.p1, cls.p2, cls.p3])
        db.flush()

        add_movement(db, product_id=cls.p1.id, qty_delta=Decimal("50"), kind=m.MV_OPENING,
                     note="Omborga kirim", user_id=cls.admin.id)
        add_movement(db, product_id=cls.p2.id, qty_delta=Decimal("6"), kind=m.MV_OPENING,
                     note="Kam qoldiq", user_id=cls.admin.id)
        add_movement(db, product_id=cls.p3.id, qty_delta=Decimal("25"), kind=m.MV_OPENING,
                     note="Tafovut", user_id=cls.admin.id)
        cls.p3.stock = Decimal("18")  # qasddan tafovut

        now = m.get_server_now()
        # 2 ta bir xil takroriy savdo + muddati o'tgan qarz + tannarxdan past sotuv
        for i in range(2):
            s = m.Sale(
                customer_id=cls.c1.id, cashier_id=cls.admin.id,
                total=Decimal("1850000"), total_cost=Decimal("1400000"),
                paid=Decimal("1000000"), status="completed",
                note=f"[Nasiya muddati: {(now - timedelta(days=4)):%d.%m.%Y}]",
                created_at=now - timedelta(minutes=2),
            )
            db.add(s)
            db.flush()
            db.add(m.SaleItem(
                sale_id=s.id, product_id=cls.p2.id, product_name=cls.p2.name,
                quantity=Decimal("10"), unit_price=Decimal("185000"), unit_cost=Decimal("140000"),
                line_total=Decimal("1850000"),
            ))
            db.add(m.Payment(sale_id=s.id, amount=Decimal("1000000"), method="cash"))

        s_bad = m.Sale(
            customer_id=cls.c2.id, cashier_id=cls.admin.id,
            total=Decimal("800000"), total_cost=Decimal("950000"),
            paid=Decimal("500000"), status="completed", created_at=now,
        )
        db.add(s_bad)
        db.flush()
        db.add(m.SaleItem(
            sale_id=s_bad.id, product_id=cls.p3.id, product_name=cls.p3.name,
            quantity=Decimal("10"), unit_price=Decimal("80000"), unit_cost=Decimal("95000"),
            line_total=Decimal("800000"),
        ))
        db.add(m.Payment(sale_id=s_bad.id, amount=Decimal("800000"), method="cash"))  # paid mismatch

        db.add(m.ProductionTask(
            product_id=cls.p1.id, assigned_to=cls.admin.id,
            planned_qty=Decimal("100"), produced_qty=Decimal("92"), waste_qty=Decimal("8"),
            status="done", note="Kesish sexi",
        ))
        db.add(m.Expense(type="expense", category="Elektr", amount=Decimal("400000"),
                         note="Sex elektr", created_by=cls.admin.id))
        db.commit()
        db.close()

        cls.admin_tok = cls._login("admin_p6", "pass123")
        cls.cashier_tok = cls._login("cashier_p6", "pass123")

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

    # 1..20: Multi-Agent Architecture & Inter-Agent Security
    def test_01_multi_agent_and_security_controls(self):
        agents = self.client.get("/ai/enterprise/agents", headers=self._hdr()).json()
        self.assertEqual(len(agents), 50)  # 9 asosiy + 41 mutaxassis (ai_agents_catalog.py)
        names = {a["name"] for a in agents}
        for exp in ("director", "finance", "warehouse", "sales", "customer", "production", "marketing", "security", "analytics"):
            self.assertIn(exp, names)

        # Director barcha agentlarga murojaat qila oladi
        for target in ("finance", "warehouse", "sales", "customer", "production", "marketing", "security", "analytics"):
            with self.subTest(director_to=target):
                r = self.client.post(
                    "/ai/enterprise/agents/delegate",
                    json={"caller_agent": "director", "target_agent": target},
                    headers=self._hdr(),
                )
                self.assertEqual(r.status_code, 200, r.text)

        # Ruxsatsiz agentlararo kirishlar bloklanadi (403)
        forbidden_pairs = [
            ("marketing", "finance"),
            ("marketing", "security"),
            ("warehouse", "security"),
            ("customer", "finance"),
            ("production", "marketing"),
            ("sales", "security"),
        ]
        for caller, target in forbidden_pairs:
            with self.subTest(forbidden=f"{caller}->{target}"):
                r = self.client.post(
                    "/ai/enterprise/agents/delegate",
                    json={"caller_agent": caller, "target_agent": target},
                    headers=self._hdr(),
                )
                self.assertEqual(r.status_code, 403)

        # Director koordinatsiyasi
        for cmd in (
            "Ombor, moliya va mijozlar holatini tekshir",
            "Ishlab chiqarish, narx va reklama studio holatini ko'rsat",
            "Xavfsizlik va prognoz tahlilini ber",
        ):
            r = self.client.post("/ai/enterprise/director/coordinate", json={"command": cmd}, headers=self._hdr())
            self.assertEqual(r.status_code, 200)
            self.assertGreaterEqual(len(r.json()["agents_invoked"]), 2)

    # 21..38: Director, Smart Inventory, Financial Guardian, Customer, Pricing, Production
    def test_02_domain_intelligence_modules(self):
        for p in ("daily", "weekly", "monthly"):
            r = self.client.get(f"/ai/enterprise/director/brief?period={p}", headers=self._hdr())
            self.assertEqual(r.status_code, 200)
            self.assertEqual(r.json()["period"], p)

        inv = self.client.get("/ai/enterprise/inventory", headers=self._hdr()).json()
        self.assertGreaterEqual(inv["low_stock_count"], 1)
        self.assertGreaterEqual(inv["discrepancy_count"], 1)

        fin = self.client.get("/ai/enterprise/finance-guardian", headers=self._hdr()).json()
        self.assertEqual(fin["status"], "attention_needed")
        self.assertGreaterEqual(len(fin["calculation_mismatches"]), 1)
        self.assertGreaterEqual(len(fin["duplicate_operations"]), 1)
        self.assertGreaterEqual(len(fin["below_cost_sales"]), 1)

        cust = self.client.get("/ai/enterprise/customers", headers=self._hdr()).json()
        self.assertGreaterEqual(cust["total_customers"], 2)
        self.assertIn("Xavfli (Qarzdor)", cust["segments"])

        price = self.client.get("/ai/enterprise/pricing", headers=self._hdr()).json()
        self.assertGreaterEqual(price["products_analyzed"], 3)
        self.assertEqual(len(price["items"][0]["scenarios"]), 3)

        prod = self.client.get("/ai/enterprise/production", headers=self._hdr()).json()
        self.assertEqual(prod["total_tasks"], 1)
        self.assertEqual(prod["yield_pct"], 92.0)

    # 39..55: Document Intelligence (Excel, Word, CSV, TXT, PNG, PDF)
    def test_03_document_intelligence(self):
        docs = [
            ("narxlar.xlsx", _make_xlsx(), False, "xlsx"),
            ("shartnoma.docx", _make_docx(), False, "docx"),
            ("kirim.csv", "Krea 555,140000\nAnora,180000".encode(), True, "csv"),
            ("izoh.txt", "Krea 044 50 kv".encode(), False, "txt"),
            ("yorliq.png", _make_png(), False, "png"),
            ("hujjat.pdf", b"%PDF-1.4 (Krea 044 120000) %%EOF", False, "pdf"),
        ]
        for fname, data, imp, fmt in docs:
            with self.subTest(doc=fname):
                r = self.client.post(
                    "/ai/enterprise/documents/analyze",
                    files={"file": (fname, data, "application/octet-stream")},
                    data={"question": "Tahlil qil", "propose_import": "true" if imp else "false"},
                    headers=self._hdr(),
                )
                self.assertEqual(r.status_code, 200, r.text)
                self.assertEqual(r.json()["format"], fmt)
                self.assertTrue(r.json()["needs_confirmation"])
                if imp:
                    self.assertIsNotNone(r.json()["action"])
                    self.assertEqual(r.json()["action"]["status"], "pending")

        bad = self.client.post(
            "/ai/enterprise/documents/analyze",
            files={"file": ("empty.txt", b"", "text/plain")},
            headers=self._hdr(),
        )
        self.assertEqual(bad.status_code, 400)

    # 56..70: AI Communication (SMS/Telegram + Confirmation) & Workflow Builder
    def test_04_communication_and_workflow_builder(self):
        # SMS va Telegram tasdiqsiz yuborilmaydi
        d_sms = self.client.post(
            "/ai/enterprise/messages",
            json={"customer_id": self.c1.id, "channel": "sms", "message_text": "Qarzingizni eslatamiz"},
            headers=self._hdr(),
        ).json()
        self.assertEqual(d_sms["status"], "pending")
        c_sms = self.client.post(f"/ai/enterprise/messages/{d_sms['id']}/confirm?send=true", headers=self._hdr()).json()
        self.assertEqual(c_sms["status"], "approved")  # SMS shlyuzsiz soxta 'sent' qilmaydi

        d_tg = self.client.post(
            "/ai/enterprise/messages",
            json={"customer_id": self.c2.id, "channel": "telegram", "recipient": "123456", "message_text": "Salom"},
            headers=self._hdr(),
        ).json()
        c_tg = self.client.post(f"/ai/enterprise/messages/{d_tg['id']}/confirm?send=false", headers=self._hdr()).json()
        self.assertEqual(c_tg["status"], "cancelled")

        msgs = self.client.get("/ai/enterprise/messages", headers=self._hdr()).json()
        self.assertGreaterEqual(len(msgs), 2)

        # Workflow Builder
        for trig, act in (("low_stock", "notify"), ("overdue_debt", "advisor_brief"), ("manual", "propose_reorder")):
            wf = self.client.post(
                "/ai/enterprise/workflows",
                json={"name": f"WF {trig}", "trigger_type": trig, "action_type": act},
                headers=self._hdr(),
            )
            self.assertEqual(wf.status_code, 201)
            run_r = self.client.post(f"/ai/enterprise/workflows/{wf.json()['id']}/run", headers=self._hdr())
            self.assertEqual(run_r.status_code, 200)
            self.assertTrue(run_r.json()["triggered"])

    # 71..105: Knowledge Graph, Self-Diagnostics, Smart Search, Business Simulator (DB unmodified), RBAC
    def test_05_graph_diagnostics_search_simulator_and_rbac(self):
        kg = self.client.get("/ai/enterprise/knowledge-graph", headers=self._hdr()).json()
        self.assertGreater(kg["nodes_count"], 5)
        self.assertGreater(kg["edges_count"], 3)

        diag = self.client.get("/ai/enterprise/diagnostics", headers=self._hdr()).json()
        self.assertIn("health", diag)

        for q in ("Krea", "Ali", "Elektr", "Kesish", "Anora", "oq", "qora", "KR044"):
            with self.subTest(search=q):
                sr = self.client.get(f"/ai/enterprise/search?q={q}", headers=self._hdr())
                self.assertEqual(sr.status_code, 200)
                self.assertGreaterEqual(sr.json()["total_hits"], 1)

        # Simulator: haqiqiy bazadagi savdo soni va narxlar o'zgarmasligi shart
        db = self.Session()
        sales_before = db.scalar(select(func.count(m.Sale.id)))
        db.close()

        for p_chg, v_chg in ((10, 0), (-5, 20), (0, -10), (15, 10), (-10, 30)):
            with self.subTest(sim=(p_chg, v_chg)):
                sim = self.client.post(
                    "/ai/enterprise/simulate",
                    json={"price_change_pct": p_chg, "volume_change_pct": v_chg, "days": 30},
                    headers=self._hdr(),
                )
                self.assertEqual(sim.status_code, 200)
                self.assertTrue(sim.json()["simulation_only"])
                self.assertFalse(sim.json()["db_modified"])

        db = self.Session()
        sales_after = db.scalar(select(func.count(m.Sale.id)))
        db.close()
        self.assertEqual(sales_before, sales_after)

        # RBAC: Kassir barcha Enterprise endpointlardan 403 oladi
        for method, path in (
            ("GET", "/ai/enterprise/agents"),
            ("GET", "/ai/enterprise/director/brief"),
            ("GET", "/ai/enterprise/inventory"),
            ("GET", "/ai/enterprise/finance-guardian"),
            ("GET", "/ai/enterprise/customers"),
            ("GET", "/ai/enterprise/pricing"),
            ("GET", "/ai/enterprise/production"),
            ("GET", "/ai/enterprise/knowledge-graph"),
            ("GET", "/ai/enterprise/diagnostics"),
            ("GET", "/ai/enterprise/search?q=Krea"),
            ("POST", "/ai/enterprise/simulate"),
        ):
            with self.subTest(rbac=path):
                r = self.client.request(method, path, json={} if method == "POST" else None, headers=self._hdr(admin=False))
                self.assertEqual(r.status_code, 403)


if __name__ == "__main__":
    unittest.main()
