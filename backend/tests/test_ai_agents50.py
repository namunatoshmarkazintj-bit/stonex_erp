"""50 ta AI agent (9 asosiy + 41 mutaxassis) va buyruqsiz oyna ochilmasligi.

Tekshiriladi: hamma agent ishlaydi va natija beradi; bo'limlararo ruxsat (boshqa bo'lim agenti 403);
agentlar bazani o'zgartirmaydi; direktor buyrug'ida aytilgan mutaxassislar ishga tushadi;
oyna faqat aniq buyruq bilan ochiladi.
"""
import os
import tempfile
import unittest
from datetime import timedelta

os.environ.setdefault("DATABASE_URL", "sqlite:///" + os.path.join(tempfile.mkdtemp(), "agents50.db"))
os.environ.setdefault("ADMIN_PASSWORD", "admin-test-123")

from fastapi.testclient import TestClient  # noqa: E402
from sqlalchemy import func, select  # noqa: E402

from app import models as m  # noqa: E402
from app.database import Base, SessionLocal, engine  # noqa: E402
from app.main import app  # noqa: E402
from app.security import hash_password  # noqa: E402
from app.services.ai_agents_catalog import SPECIALISTS  # noqa: E402
from app.services.namuna_ai import NamunaAI  # noqa: E402


class Agents50Test(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if engine.dialect.name != "sqlite":
            raise unittest.SkipTest("Faqat vaqtinchalik SQLite bazada")
        Base.metadata.create_all(engine)
        with SessionLocal() as db:
            db.add(m.User(username="a50", full_name="a50", role="admin", password_hash=hash_password("p"),
                          is_active=True))
            db.commit()
        cls.c = TestClient(app)
        t = cls.c.post("/auth/login", json={"username": "a50", "password": "p"}).json()["access_token"]
        cls.h = {"Authorization": f"Bearer {t}"}
        for name, unit, stock in (("Krea 044", "m2", 100), ("Kley", "dona", 5)):
            r = cls.c.post("/products", headers=cls.h, json={"name": name, "unit": unit, "price": 100000,
                                                             "cost_price": 60000, "initial_stock": stock,
                                                             "category": "Kafel", "min_stock": 10})
            assert r.status_code == 201, r.text
            pid = r.json()["id"]
        r = cls.c.post("/sales", headers=cls.h, json={
            "items": [{"product_id": pid, "quantity": 2, "unit": "base"}], "paid_amount": 50000,
            "payment_method": "naqd", "customer_name": "Ali A50", "customer_phone": "+998901112233"})
        assert r.status_code == 201, r.text
        with SessionLocal() as db:
            s = db.get(m.Sale, r.json()["id"])
            s.created_at -= timedelta(days=3)
            db.commit()

    def delegate(self, target, caller="director"):
        return self.c.post("/ai/enterprise/agents/delegate", headers=self.h,
                           json={"caller_agent": caller, "target_agent": target})

    def snapshot(self):
        with SessionLocal() as db:
            return ([(p.id, p.stock, p.price) for p in db.scalars(select(m.Product).order_by(m.Product.id))],
                    [(s.id, s.total, s.paid, s.status) for s in db.scalars(select(m.Sale).order_by(m.Sale.id))],
                    db.scalar(select(func.count(m.Payment.id))), db.scalar(select(func.count(m.Customer.id))),
                    db.scalar(select(func.count(m.Expense.id))))

    def test_list_has_50_agents(self):
        agents = self.c.get("/ai/enterprise/agents", headers=self.h).json()
        self.assertEqual(len(agents), 50)
        self.assertEqual(len({a["name"] for a in agents}), 50)
        self.assertEqual(sum(1 for a in agents if a["type"] == "core"), 9)
        self.assertEqual(sum(1 for a in agents if a["type"] == "specialist"), 41)
        self.assertFalse(any(a["can_mutate"] for a in agents))
        self.assertTrue(all(a["description"] for a in agents))

    def test_every_agent_runs_and_changes_nothing(self):
        before = self.snapshot()
        agents = self.c.get("/ai/enterprise/agents", headers=self.h).json()
        for a in agents:
            with self.subTest(agent=a["name"]):
                r = self.delegate(a["name"])
                self.assertEqual(r.status_code, 200, r.text)
                data = r.json()["data"]
                self.assertTrue(data, a["name"])
                if a["type"] == "specialist":
                    self.assertTrue(data.get("summary"), (a["name"], data))
        self.assertEqual(self.snapshot(), before)  # 50 agent ishladi — baza o'zgarmadi

    def test_ask_agents_understand_their_question(self):
        for sp in SPECIALISTS:
            if sp.kind != "ask":
                continue
            with self.subTest(agent=sp.name):
                data = self.delegate(sp.name).json()["data"]
                self.assertTrue(data["understood"], (sp.name, data["summary"]))
                self.assertNotEqual(data["tool"], "permission_denied")

    def test_department_isolation(self):
        self.assertEqual(self.delegate("low_stock", caller="warehouse").status_code, 200)
        self.assertEqual(self.delegate("debtors", caller="customer").status_code, 200)
        self.assertEqual(self.delegate("cash_in", caller="finance").status_code, 200)
        self.assertEqual(self.delegate("debtors", caller="marketing").status_code, 403)
        self.assertEqual(self.delegate("cash_in", caller="sales").status_code, 403)
        self.assertEqual(self.delegate("staff", caller="finance").status_code, 403)  # operatsiyalar — faqat direktor
        self.assertEqual(self.delegate("staff", caller="director").status_code, 200)
        self.assertEqual(self.delegate("yoq_agent").status_code, 404)

    def test_director_invokes_named_specialists(self):
        r = self.c.post("/ai/enterprise/director/coordinate", headers=self.h,
                        json={"command": "Kam qolgan tovarlar va qarzdor mijozlarni tekshir"})
        self.assertEqual(r.status_code, 200, r.text)
        invoked = r.json()["agents_invoked"]
        self.assertIn("low_stock", invoked)
        self.assertIn("debtors", invoked)

    def test_permission_checked_for_staff_agent(self):
        from app.services.ai_agents_catalog import BY_NAME, run
        with SessionLocal() as db:
            kassir = m.User(username="k50", full_name="k50", role="kassir", password_hash="x", is_active=True)
            db.add(kassir)
            db.commit()
            out = run(db, kassir, BY_NAME["staff"])
            self.assertEqual(out["tool"], "permission_denied")  # kassirga xodimlar ro'yxati yopiq

    # ---------------- buyruqsiz oyna ochilmaydi
    def test_no_navigation_without_command(self):
        with SessionLocal() as db:
            for q in ("Boshliq kim", "boshqa narsa", "sexda nima gap", "Ombor bo'limini tushuntir", "Moliya",
                      "Ombor bo'limi nima qiladi?", "Mijozlar bo'limiga tegishli savol"):
                with self.subTest(q=q):
                    self.assertFalse(NamunaAI(db).ask(q)["navigate"], q)

    def test_navigation_with_command(self):
        with SessionLocal() as db:
            for q, sec in (("Omborni och", "stock"), ("Kassaga o't", "pos"), ("Mahsulotlar bo'limiga o'tkaz", "products"),
                           ("Yetkazib berish oynasini och", "deliveries"), ("Qarzdorlar oynasini och", "debts"),
                           ("Omborga olib bor", "stock"), ("Bosh oynani och", "dashboard")):
                with self.subTest(q=q):
                    r = NamunaAI(db).ask(q)
                    self.assertEqual((r["navigate"], r["section"]), (True, sec), q)

    def test_section_word_only_suggests(self):
        with SessionLocal() as db:
            r = NamunaAI(db).ask("Moliya")
        self.assertEqual((r["navigate"], r["section"], r["tool"]), (False, "finance", "suggest_section"))
        self.assertIn("tugma", r["answer"])


if __name__ == "__main__":
    unittest.main()
