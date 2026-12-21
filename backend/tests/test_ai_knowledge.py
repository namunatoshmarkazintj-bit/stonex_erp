"""AI bilimlar bazasi: koddan to'liq yig'iladi, saqlanadi, AI undan javob beradi, faqat adminga ochiq."""
import json
import os
import tempfile
import unittest
from pathlib import Path

os.environ.setdefault("DATABASE_URL", "sqlite:///" + os.path.join(tempfile.mkdtemp(), "knowledge.db"))
os.environ.setdefault("ADMIN_PASSWORD", "admin-test-123")

from fastapi.routing import APIRoute  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402

from app import models as m  # noqa: E402
from app import roles  # noqa: E402
from app.ai_knowledge import builder  # noqa: E402
from app.ai_knowledge.modules import MODULES  # noqa: E402
from app.database import Base, SessionLocal, engine  # noqa: E402
from app.main import app  # noqa: E402
from app.security import hash_password  # noqa: E402
from app.services.namuna_ai import NamunaAI  # noqa: E402


class KnowledgeBuildTest(unittest.TestCase):
    def test_every_router_endpoint_is_described(self):
        data = builder.build()
        from app.routers import __path__ as routers_path  # noqa: F401
        routed = set()
        for mod in builder._router_modules().values():
            routed |= {(" ".join(sorted(r.methods)), r.path) for r in mod.router.routes if isinstance(r, APIRoute)}
        got = {(a["method"].replace("/", " "), a["path"]) for a in data["api"]}
        self.assertEqual(routed, got)
        self.assertEqual(data["stats"]["tables"], len(Base.metadata.tables))
        self.assertEqual({r["code"] for r in data["roles"]}, set(roles.ALL_ROLES))

    def test_access_levels_match_code(self):
        api = {(a["method"], a["path"]): a["access"] for a in builder.collect_api()}
        self.assertEqual(api[("POST", "/auth/login")]["level"], "public")
        self.assertEqual(api[("GET", "/auth/me")]["level"], "login")
        self.assertEqual(api[("POST", "/ai/ask")]["roles"], ["admin"])
        self.assertEqual(api[("POST", "/sales/{sale_id}/restore")]["roles"], ["admin", "master"])
        self.assertIn("kassir", api[("GET", "/finance/summary")]["roles"])

    def test_modules_reference_real_tables_and_routers(self):
        tables = set(Base.metadata.tables)
        routers = set(builder._router_modules())
        for mod in MODULES:
            self.assertTrue(set(mod["tables"]) <= tables, mod["key"])
            self.assertTrue(set(mod["routers"]) <= routers, mod["key"])

    def test_saved_file_is_current(self):
        """Repodagi tayyor fayl koddan qayta qurilgani bilan bir xil (eskirmagan)."""
        saved = json.loads(builder.KNOWLEDGE_FILE.read_text(encoding="utf-8"))
        fresh = builder.build()
        for key in ("api", "tables", "roles", "modules", "known_issues"):
            self.assertEqual(saved[key], fresh[key], f"{key} eskirgan: scripts/build_ai_knowledge.py ni ishga tushiring")


class KnowledgeApiTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if engine.dialect.name != "sqlite":
            raise unittest.SkipTest("Faqat vaqtinchalik SQLite bazada")
        Base.metadata.create_all(engine)
        with SessionLocal() as db:
            for name, role in (("kadmin", "admin"), ("kkassir", "kassir")):
                db.add(m.User(username=name, full_name=name, role=role, password_hash=hash_password("p"),
                              is_active=True))
            db.commit()
        cls.c = TestClient(app)

    def h(self, name):
        t = self.c.post("/auth/login", json={"username": name, "password": "p"}).json()["access_token"]
        return {"Authorization": f"Bearer {t}"}

    def test_endpoints_admin_only(self):
        r = self.c.get("/ai/knowledge", headers=self.h("kadmin"))
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.json()["stats"]["modules"], len(MODULES))
        self.assertNotIn("api", r.json())
        real = builder.KNOWLEDGE_FILE
        builder.KNOWLEDGE_FILE = Path(tempfile.mkdtemp()) / "k.json"  # repodagi faylga tegmaslik
        try:
            self.assertEqual(self.c.post("/ai/knowledge/refresh", headers=self.h("kadmin")).status_code, 200)
            self.assertTrue(builder.KNOWLEDGE_FILE.exists())
        finally:
            builder.KNOWLEDGE_FILE = real
        for method, path in (("get", "/ai/knowledge"), ("post", "/ai/knowledge/refresh")):
            self.assertEqual(getattr(self.c, method)(path, headers=self.h("kkassir")).status_code, 403)

    def ask(self, q):
        with SessionLocal() as db:
            return NamunaAI(db).ask(q)

    def test_ai_answers_program_questions(self):
        res = self.ask("dasturda qanday bo'limlar bor")
        self.assertEqual(len(res["rows"]), len(MODULES))
        res = self.ask("Ombor bo'limi nima qiladi?")
        self.assertTrue(res["answer"].startswith("Ombor"))
        self.assertEqual(res["section"], "stock")
        res = self.ask("kassir nimalar qila oladi")
        labels = [r["label"] for r in res["rows"]]
        self.assertIn("Savdo (POS / kassa)", labels)
        self.assertNotIn("Ishlab chiqarish (sex)", labels)
        # Oddiy ma'lumot savollari avvalgidek ishlaydi
        self.assertEqual(self.ask("omborni och")["section"], "stock")
        self.assertTrue(self.ask("omborda nima bor")["answer"].startswith("Omborda"))


if __name__ == "__main__":
    unittest.main()
