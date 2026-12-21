"""PHASE 2: Database Intelligence, Predictive Analytics, Automated Reports & Visual Charts (42 ta test holati)."""
import os
import tempfile
import unittest
from datetime import datetime, timedelta
from decimal import Decimal

os.environ.setdefault("SECRET_KEY", "test-secret-phase2")

from fastapi.testclient import TestClient  # noqa: E402
from sqlalchemy import create_engine  # noqa: E402
from sqlalchemy.orm import sessionmaker  # noqa: E402

from app import models as m  # noqa: E402
from app import roles  # noqa: E402
from app.database import Base, get_db  # noqa: E402
from app.main import app  # noqa: E402
from app.security import create_token, hash_password  # noqa: E402


class Phase2BusinessIntelligenceTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.NamedTemporaryFile(suffix=".db", delete=False)
        cls.tmp.close()
        cls.engine = create_engine(f"sqlite:///{cls.tmp.name}", connect_args={"check_same_thread": False})
        cls.Session = sessionmaker(bind=cls.engine, autoflush=False, expire_on_commit=False)
        Base.metadata.create_all(cls.engine)

        def override_db():
            db = cls.Session()
            try:
                yield db
            finally:
                db.close()

        app.dependency_overrides[get_db] = override_db
        cls.tc = TestClient(app)

        with cls.Session() as db:
            admin = m.User(username="p2_admin", full_name="Admin", role=roles.ADMIN,
                           can_login=True, password_hash=hash_password("Adm123!"), is_active=True)
            cashier = m.User(username="p2_cashier", full_name="Kassir", role=roles.CASHIER,
                             can_login=True, password_hash=hash_password("Cas123!"), is_active=True)
            worker = m.User(username="p2_worker", full_name="Usta", role=roles.WORKER,
                            can_login=False, password_hash="NO_LOGIN", is_active=True)
            db.add_all([admin, cashier, worker])
            db.flush()

            cls.admin_h = {"Authorization": f"Bearer {create_token(str(admin.id), os.environ['SECRET_KEY'], 60)}"}
            cls.cashier_h = {"Authorization": f"Bearer {create_token(str(cashier.id), os.environ['SECRET_KEY'], 60)}"}

            p1 = m.Product(name="Krea 044", category="Kerama granit", unit="m2", sort="1",
                           tile_length=Decimal("60"), tile_width=Decimal("60"), box_m2=Decimal("1.44"),
                           price=Decimal("200000"), cost_price=Decimal("120000"), min_stock=Decimal("20"), stock=Decimal("44"), is_active=True)
            p2 = m.Product(name="Oq Marmar", category="Marmar", unit="m2", sort="1",
                           tile_length=Decimal("120"), tile_width=Decimal("60"),
                           price=Decimal("400000"), cost_price=Decimal("250000"), min_stock=Decimal("15"), stock=Decimal("12"), is_active=True)
            p3 = m.Product(name="Kley Premium", category="Qo‘shimcha", unit="dona",
                           price=Decimal("50000"), cost_price=Decimal("30000"), min_stock=Decimal("10"), stock=Decimal("50"), is_active=True)
            db.add_all([p1, p2, p3])
            db.flush()

            # Ombor kirim
            db.add_all([
                m.StockMovement(product_id=p1.id, qty_delta=Decimal("100"), kind="purchase", created_by=admin.id),
                m.StockMovement(product_id=p2.id, qty_delta=Decimal("12"), kind="purchase", created_by=admin.id),  # kam qolgan (<15)
                m.StockMovement(product_id=p3.id, qty_delta=Decimal("50"), kind="purchase", created_by=admin.id),
            ])

            c1 = m.Customer(name="Ali Valiyev", phone="+998901112233")
            c2 = m.Customer(name="Sarvar Karimov", phone="+998904445566")
            db.add_all([c1, c2])
            db.flush()

            # 2 oylik tarixiy savdo (prognoz va mavsumiylik uchun)
            now = datetime.now()
            sale_dates = [
                now - timedelta(days=45),
                now - timedelta(days=38),
                now - timedelta(days=25),
                now - timedelta(days=18),
                now - timedelta(days=10),
                now - timedelta(days=3),
                now,
            ]
            for idx, dt in enumerate(sale_dates):
                qty_p1 = Decimal("5") + Decimal(idx)
                tot = qty_p1 * Decimal("200000")
                cost = qty_p1 * Decimal("120000")
                paid = tot if idx < 5 else tot - Decimal("300000")
                cust_id = c1.id if idx % 2 == 0 else c2.id
                s = m.Sale(
                    customer_id=cust_id, cashier_id=admin.id,
                    total=tot, total_cost=cost, paid=paid, status="completed", created_at=dt,
                )
                db.add(s)
                db.flush()
                db.add(m.SaleItem(
                    sale_id=s.id, product_id=p1.id, product_name=p1.name,
                    quantity=qty_p1, unit_price=Decimal("200000"), unit_cost=Decimal("120000"), line_total=tot,
                ))
                db.add(m.StockMovement(
                    product_id=p1.id, qty_delta=-qty_p1, kind="sale", ref_id=s.id, created_by=admin.id, created_at=dt,
                ))
                if paid > 0:
                    db.add(m.Payment(
                        sale_id=s.id, amount=paid,
                        method="naqd" if idx % 2 == 0 else "karta",
                        received_by=admin.id, created_at=dt,
                    ))

            db.add(m.Expense(type="expense", category="ijara", amount=Decimal("500000"),
                             payment_method="naqd", note="Ijara", created_by=admin.id, created_at=now))
            db.add(m.ProductionTask(product_id=p2.id, assigned_to=worker.id,
                                    planned_qty=Decimal("20"), produced_qty=Decimal("10"), status="open"))
            db.commit()

    @classmethod
    def tearDownClass(cls):
        app.dependency_overrides.clear()
        cls.engine.dispose()
        try:
            os.unlink(cls.tmp.name)
        except OSError:
            pass

    def _ask(self, q: str) -> dict:
        r = self.tc.post("/ai/ask", headers=self.admin_h, json={"question": q})
        self.assertEqual(r.status_code, 200, r.text)
        return r.json()

    def test_01_40_plus_phase2_queries_and_consistency(self):
        cases = [
            # Financial intelligence (1-6)
            ("Bugungi savdo qancha?", lambda r: "so‘m" in r["answer"]),
            ("Bugungi tushum qancha?", lambda r: "so‘m" in r["answer"]),
            ("Shu oydagi foyda qancha?", lambda r: "foyda" in r["answer"].lower()),
            ("Xarajatlar qancha?", lambda r: "500 000" in r["answer"]),
            ("Umumiy qarzdorlik qancha?", lambda r: "600 000" in r["answer"]),
            ("Haftalik savdo qancha?", lambda r: r["understood"] is True),
            # Sales & Customer habits (7-12)
            ("Eng ko‘p sotilgan mahsulot qaysi?", lambda r: "Krea 044" in str(r["rows"])),
            ("Eng kam sotilgan mahsulotlar qaysilar?", lambda r: r["understood"] is True and len(r["rows"]) >= 1),
            ("Qaysi mahsulotlar foydaliroq?", lambda r: "Krea 044" in r["answer"] or "Krea 044" in str(r["rows"])),
            ("Mijozlarning xarid qilish odatlari qanday?", lambda r: r["tool"] == "customer_habits"),
            ("Takroriy xarid qilgan mijozlar kimlar?", lambda r: r["tool"] == "customer_habits" and "takroriy" in r["answer"].lower()),
            ("Oxirgi mijozlar ro‘yxatini ko‘rsat", lambda r: "Ali Valiyev" in str(r["rows"])),
            # Warehouse intelligence (13-17)
            ("Qaysi mahsulot kam qoldi?", lambda r: "Oq Marmar" in str(r["rows"])),
            ("Ombordagi umumiy mahsulot qiymati qancha?", lambda r: "so‘m" in r["answer"]),
            ("Sotilmagan mahsulotlar bormi?", lambda r: "Oq Marmar" in str(r["rows"]) or "Kley" in str(r["rows"])),
            ("1-sort mahsulotlar qoldig‘i", lambda r: "Krea 044" in str(r["rows"])),
            ("60x60 kafel qancha qoldi?", lambda r: "Krea 044" in str(r["rows"])),
            # Predictive AI (18-24)
            ("Kelgusi oy savdo prognozi qancha?", lambda r: r["tool"] == "forecast_sales" and "taxmin" in r["answer"].lower() and "ishonchlilik" in r["answer"].lower()),
            ("Qaysi mahsulotlarga talab oshadi prognoz qil", lambda r: r["tool"] == "forecast_demand" and "taxmin" in r["answer"].lower()),
            ("Ombor uchun kerakli zaxira prognozi", lambda r: r["tool"] == "forecast_stock"),
            ("Mavsumiy talab tahlili", lambda r: r["tool"] == "seasonal_demand" and "ishonchlilik" in r["answer"].lower()),
            ("Pul oqimi prognozi", lambda r: r["tool"] == "forecast_cashflow" and "600 000" in r["answer"]),
            ("Kelgusi savdo bashorati", lambda r: r["tool"] == "forecast_sales" and r["chart"] is not None),
            ("Keyingi oy talab prognozi", lambda r: r["tool"] == "forecast_demand"),
            # 8 Automated reports (25-32)
            ("Kunlik hisobot", lambda r: "so‘m" in r["answer"]),
            ("Haftalik hisobot", lambda r: r["understood"] is True),
            ("Oylik hisobot", lambda r: r["understood"] is True),
            ("Ombor hisoboti", lambda r: r["understood"] is True),
            ("Savdo hisoboti", lambda r: r["understood"] is True),
            ("Moliyaviy hisobot", lambda r: r["understood"] is True),
            ("Qarzdorlik hisoboti", lambda r: "600 000" in r["answer"]),
            ("Ishlab chiqarish hisoboti", lambda r: r["understood"] is True),
            # 5 Visual Analytics charts (33-38)
            ("Savdo dinamikasi grafigini ko‘rsat", lambda r: r["tool"] == "chart_sales_dynamics" and r["chart"] is not None),
            ("Daromad va xarajatlar diagrammasi", lambda r: r["tool"] == "chart_income_expense" and r["chart"]["series"][0]["value"] > 0),
            ("Mahsulotlar reytingi grafigi", lambda r: r["tool"] == "chart_product_ranking" and len(r["chart"]["series"]) >= 1),
            ("Ombor qoldiqlari diagrammasi", lambda r: r["tool"] == "chart_warehouse_stock" and len(r["chart"]["series"]) >= 1),
            ("Qarzdorlik dinamikasi grafigi", lambda r: r["tool"] == "chart_debt_dynamics" and r["chart"] is not None),
            ("Oylik savdo dinamikasi chart", lambda r: r["chart"] is not None),
            # Navigation & Security (39-40)
            ("Moliya bo‘limini och", lambda r: r["navigate"] is True and r["section"] == "finance"),
            ("Ombor oynasiga o‘t", lambda r: r["navigate"] is True and r["section"] == "stock"),
        ]
        self.assertGreaterEqual(len(cases), 40)
        for idx, (q, check) in enumerate(cases, 1):
            res = self._ask(q)
            self.assertTrue(check(res), f"Case #{idx} failed for '{q}': {res}")

    def test_02_matches_erp_finance_summary(self):
        fin = self.tc.get("/finance/summary", headers=self.admin_h).json()
        ai_qarz = self._ask("Umumiy qarzdorlik qancha?")
        expected_debt = f"{int(round(Decimal(str(fin['receivables'])))):,}".replace(",", " ")
        self.assertIn(expected_debt, ai_qarz["answer"])

    def test_03_predictive_refuses_when_insufficient_data(self):
        from app.services import ai_predictive
        tmp2 = tempfile.NamedTemporaryFile(suffix=".db", delete=False)
        tmp2.close()
        eng2 = create_engine(f"sqlite:///{tmp2.name}", connect_args={"check_same_thread": False})
        Sess2 = sessionmaker(bind=eng2, autoflush=False, expire_on_commit=False)
        Base.metadata.create_all(eng2)
        with Sess2() as db2:
            r1 = ai_predictive.forecast_sales(db2)
            r2 = ai_predictive.seasonal_demand_analysis(db2)
            r3 = ai_predictive.forecast_cashflow(db2)
            self.assertTrue(r1["refused"])
            self.assertTrue(r2["refused"])
            self.assertTrue(r3["refused"])
        eng2.dispose()
        try:
            os.unlink(tmp2.name)
        except OSError:
            pass

    def test_04_cashier_forbidden(self):
        r = self.tc.post("/ai/ask", headers=self.cashier_h, json={"question": "Kelgusi oy savdo prognozi"})
        self.assertEqual(r.status_code, 403)


if __name__ == "__main__":
    unittest.main()
