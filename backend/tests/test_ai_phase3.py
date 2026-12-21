"""Phase 3 testlari: ERP Control, Function Calling, Voice Assistant & Visual AI (>= 50 holat)."""
from __future__ import annotations

import io
import os
import sys
import unittest
from decimal import Decimal
from pathlib import Path
from unittest.mock import patch

from fastapi.testclient import TestClient
from PIL import Image
from sqlalchemy import create_engine, select
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

BACKEND = Path(__file__).resolve().parent.parent
if str(BACKEND) not in sys.path:
    sys.path.insert(0, str(BACKEND))

from app import models as m  # noqa: E402
from app import roles  # noqa: E402
from app.security import hash_password  # noqa: E402
from app.database import Base, get_db  # noqa: E402
from app.main import app  # noqa: E402
from app.services import ai_voice  # noqa: E402
from app.services.stock import add_movement  # noqa: E402


def _make_png(color=(240, 240, 240), size=(64, 64)) -> bytes:
    buf = io.BytesIO()
    Image.new("RGB", size, color).save(buf, format="PNG")
    return buf.getvalue()


class Phase3Tests(unittest.TestCase):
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
            username="admin_p3",
            full_name="Admin Phase3",
            role=roles.ADMIN,
            password_hash=hash_password("pass123"),
            is_active=True,
        )
        cls.seller = m.User(
            username="seller_p3",
            full_name="Sotuvchi Phase3",
            role=roles.CASHIER,
            password_hash=hash_password("pass123"),
            is_active=True,
        )
        db.add_all([cls.admin, cls.seller])
        db.flush()

        cls.cust = m.Customer(name="Ali Ganiyev", phone="+998901234567")
        db.add(cls.cust)

        cls.p1 = m.Product(
            name="Krea 044 Oq Marmar 60x60",
            category="Kafel",
            sku="KR044",
            unit="m2",
            tile_length=Decimal("60"),
            tile_width=Decimal("60"),
            box_pieces=4,
            box_m2=Decimal("1.44"),
            price=Decimal("120000"),
            cost_price=Decimal("90000"),
            color="oq",
            sort="1-sort",
            is_active=True,
        )
        cls.p2 = m.Product(
            name="Anora Qora Granit 120x60",
            category="Kafel",
            sku="AN120",
            unit="m2",
            tile_length=Decimal("120"),
            tile_width=Decimal("60"),
            box_pieces=2,
            box_m2=Decimal("1.44"),
            price=Decimal("185000"),
            cost_price=Decimal("140000"),
            color="qora",
            sort="1-sort",
            is_active=True,
        )
        db.add_all([cls.p1, cls.p2])
        db.flush()

        add_movement(db, product_id=cls.p1.id, qty_delta=Decimal("50"), kind=m.MV_OPENING,
                     note="Boshlangich", user_id=cls.admin.id)
        add_movement(db, product_id=cls.p2.id, qty_delta=Decimal("20"), kind=m.MV_OPENING,
                     note="Boshlangich", user_id=cls.admin.id)

        db.add(m.StudioProductMeta(
            product_id=cls.p1.id,
            front_image_url="/uploads/studio/f1.png",
            back_image_url="/uploads/studio/b1.png",
            side_image_url="/uploads/studio/s1.png",
            material_type="Keramogranit",
        ))

        sale = m.Sale(
            customer_id=cls.cust.id,
            cashier_id=cls.admin.id,
            total=Decimal("18500000"),
            total_cost=Decimal("14000000"),
            paid=Decimal("15000000"),
            status="completed",
        )
        db.add(sale)
        db.flush()
        db.add(m.SaleItem(
            sale_id=sale.id,
            product_id=cls.p2.id,
            product_name=cls.p2.name,
            quantity=Decimal("100"),
            unit_price=Decimal("185000"),
            unit_cost=Decimal("140000"),
            line_total=Decimal("18500000"),
        ))
        db.add(m.Payment(sale_id=sale.id, amount=Decimal("15000000"), method="cash"))
        db.commit()
        db.close()

        cls.admin_token = cls._login("admin_p3", "pass123")
        cls.seller_token = cls._login("seller_p3", "pass123")

    @classmethod
    def tearDownClass(cls):
        app.dependency_overrides.clear()

    @classmethod
    def _login(cls, username: str, password: str) -> str:
        r = cls.client.post("/auth/login", json={"username": username, "password": password})
        assert r.status_code == 200, r.text
        return r.json()["access_token"]

    def _hdr(self, admin: bool = True) -> dict[str, str]:
        tok = self.admin_token if admin else self.seller_token
        return {"Authorization": f"Bearer {tok}"}

    # ------------------------------------------------------------ 1. TEXT & FUNCTION CALLING (18 holat)
    def test_01_text_commands_and_navigation(self):
        cases = [
            ("Omborda qancha Krea 044 qoldi?", None),
            ("Ali Ganiyevning qarzini tekshir", None),
            ("Bugungi savdolarni ko'rsat", None),
            ("Bugungi tushumni hisobla", None),
            ("Eng ko'p sotilgan mahsulotlarni chiqar", None),
            ("Mijozlar qarzdorligi haqida hisobot", None),
            ("Omborni och", "stock"),
            ("Mijozlar bo'limiga o't", "customers"),
            ("Moliyaviy hisobotni och", "finance"),
            ("Savdolar sahifasini och", "sales"),
            ("Mahsulotlar bo'limini och", "products"),
            ("To'lov tarixini ko'rsat", None),
            ("60x60 kafel qancha qoldi?", None),
            ("Umumiy hisobot tayyorla", None),
            ("Qaysi tovar kam qoldi?", None),
        ]
        for q, expected_sec in cases:
            with self.subTest(q=q):
                r = self.client.post("/ai/ask", json={"question": q}, headers=self._hdr())
                self.assertEqual(r.status_code, 200, r.text)
                body = r.json()
                self.assertTrue(body["answer"])
                if expected_sec:
                    self.assertEqual(body["section"], expected_sec)
                    self.assertTrue(body["navigate"])

    def test_02_add_product_with_confirmation(self):
        # 16: Reja tuziladi, bazaga hali yozilmaydi
        r = self.client.post(
            "/ai/ask",
            json={"question": "Yangi mahsulot qo'sh: Krea 999, narxi 145000, o'lchami 60x60, qoldiq 12"},
            headers=self._hdr(),
        )
        self.assertEqual(r.status_code, 200, r.text)
        body = r.json()
        self.assertIsNotNone(body["action"])
        self.assertEqual(body["action"]["tool"], "add_product")
        self.assertEqual(body["action"]["status"], "pending")

        # 17: Tasdiqlangandan keyin bazaga tushadi
        act_id = body["action"]["id"]
        c = self.client.post(f"/ai/actions/{act_id}/confirm", headers=self._hdr())
        self.assertEqual(c.status_code, 200, c.text)
        self.assertEqual(c.json()["status"], "executed")

        db = self.Session()
        prod = db.scalar(select(m.Product).where(m.Product.name == "Krea 999"))
        db.close()
        self.assertIsNotNone(prod)
        self.assertEqual(prod.price, Decimal("145000"))

    def test_03_update_product_with_confirmation(self):
        # 18: Mahsulot narxini yangilash (tasdiqdan keyin)
        r = self.client.post(
            "/ai/ask",
            json={"question": "Krea 044 Oq Marmar narxini 132000 ga o'zgartir"},
            headers=self._hdr(),
        )
        self.assertEqual(r.status_code, 200, r.text)
        act = r.json()["action"]
        self.assertIsNotNone(act)
        self.assertEqual(act["tool"], "update_product")
        c = self.client.post(f"/ai/actions/{act['id']}/confirm", headers=self._hdr())
        self.assertEqual(c.status_code, 200, c.text)
        self.assertEqual(c.json()["status"], "executed")

    # ------------------------------------------------------------ 2. VOICE ASSISTANT (16 holat)
    def test_04_voice_tts_formatting(self):
        samples = [
            ("Bugungi tushum 18 500 000 so'm", "18 million 500 ming so‘m"),
            ("Qarz 1 250 000 so‘m", "1 million 250 ming so‘m"),
            ("Narxi 500 000 so'm", "500 ming so‘m"),
            ("Maydon 12 m²", "12 kvadrat metr"),
            ("O'lcham 60×60", "60 ga 60"),
            ("**Jami**: 2 000 000 so'm", "2 million so‘m"),
        ]
        for src, expected_sub in samples:
            with self.subTest(src=src):
                out = ai_voice.format_uzbek_voice_text(src)
                self.assertIn(expected_sub, out)

    def test_05_voice_endpoint_commands_and_context(self):
        voice_cmds = [
            ("Bugungi tushumni ayt", None),
            ("Omborni och", "stock"),
            ("Mijozlar bo'limiga o't", "customers"),
            ("Moliyaviy hisobotni och", "finance"),
            ("Ali Ganiyevning qarzi qancha", None),
            ("Omborda 60x60 kafel qancha qoldi", None),
            ("Eng foydali mahsulotlar", None),
        ]
        for cmd, sec in voice_cmds:
            with self.subTest(cmd=cmd):
                r = self.client.post(
                    "/ai/voice",
                    data={"transcript": cmd, "conversation_id": "voice-ctx-1"},
                    headers=self._hdr(),
                )
                self.assertEqual(r.status_code, 200, r.text)
                body = r.json()
                self.assertEqual(body["transcript"], cmd)
                self.assertTrue(body["voice_text"])
                if sec:
                    self.assertEqual(body["section"], sec)
                    self.assertTrue(body["navigate"])

    def test_06_voice_audio_without_key_and_with_mock_stt(self):
        # 33: API key yo'q bo'lsa soxta natija qaytarmaydi
        with patch.dict(os.environ, {"GEMINI_API_KEY": "", "GOOGLE_API_KEY": ""}):
            r = self.client.post(
                "/ai/voice",
                files={"file": ("test.wav", b"RIFF0000WAVEfmt ", "audio/wav")},
                headers=self._hdr(),
            )
            self.assertEqual(r.status_code, 200, r.text)
            self.assertFalse(r.json()["api_configured"])
            self.assertTrue(r.json()["clarify"])
            self.assertIn("GEMINI_API_KEY", r.json()["answer"])

        # 34: Mock STT muvaffaqiyatli bo'lganda
        with patch("app.services.ai_voice.transcribe_uzbek_audio", return_value=("Bugungi tushumni ayt", None)):
            r = self.client.post(
                "/ai/voice",
                files={"file": ("uzbek.wav", b"RIFF1234", "audio/wav")},
                headers=self._hdr(),
            )
            self.assertEqual(r.status_code, 200, r.text)
            self.assertEqual(r.json()["transcript"], "Bugungi tushumni ayt")
            self.assertTrue(r.json()["voice_text"])

    def test_07_voice_permission_denied_for_seller(self):
        r = self.client.post(
            "/ai/voice",
            data={"transcript": "Bugungi tushumni ayt"},
            headers=self._hdr(admin=False),
        )
        self.assertEqual(r.status_code, 403)

    # ------------------------------------------------------------ 3. VISUAL AI & MULTIMODAL (20 holat)
    def test_08_vision_doc_types_and_product_matching(self):
        white_png = _make_png((242, 242, 242))
        black_png = _make_png((25, 25, 25))
        doc_cases = [
            ("krea_044_60x60.png", white_png, "Shu mahsulot omborda bormi?", "product", "Krea 044"),
            ("anora_120x60.jpg", black_png, "Bu qora granit omborda bormi?", "product", "Anora Qora Granit"),
            ("chek_123.png", white_png, "Chekni tahlil qil", "receipt", None),
            ("faktura_45.png", white_png, "Hisob-faktura hujjati", "invoice", None),
            ("tolov_kvitansiya.png", white_png, "To'lov hujjati", "payment", None),
            ("ombor_kirim.png", white_png, "Ombor hujjati", "warehouse", None),
            ("yorliq_KR044.png", white_png, "Mahsulot yorlig'i", "label", "Krea 044"),
            ("unknown_tile.webp", white_png, "60x60 oq kafel bormi?", "product", "Krea 044"),
            ("sku_AN120.png", black_png, "AN120 kodli tovar qoldig'i", "product", "Anora Qora Granit"),
            ("marmar_view.png", white_png, "Krea 044 ko'rinishlarini solishtir", "product", "Krea 044"),
        ]
        for fname, data, q, expected_doc, expected_match in doc_cases:
            with self.subTest(fname=fname, q=q):
                r = self.client.post(
                    "/ai/vision",
                    files={"file": (fname, data, "image/png")},
                    data={"question": q},
                    headers=self._hdr(),
                )
                self.assertEqual(r.status_code, 200, r.text)
                body = r.json()
                self.assertEqual(body["doc_type"], expected_doc)
                self.assertTrue(body["answer"])
                if expected_match:
                    names = [m_["name"] for m_ in body["matches"]]
                    self.assertTrue(any(expected_match in n for n in names), f"{expected_match} not in {names}")

    def test_09_vision_views_and_stock_multimodal(self):
        # 46: Studio 3 ta ko'rinishi (FRONT/BACK/SIDE) ko'rsatilishi
        r = self.client.post(
            "/ai/vision",
            files={"file": ("KR044_front.png", _make_png((245, 245, 245)), "image/png")},
            data={"question": "Shu mahsulot omborda bormi?"},
            headers=self._hdr(),
        )
        self.assertEqual(r.status_code, 200, r.text)
        body = r.json()
        self.assertEqual(body["matches"][0]["sku"], "KR044")
        self.assertEqual(body["matches"][0]["views"], ["FRONT", "BACK", "SIDE"])
        self.assertIn("50", body["answer"])

    def test_10_vision_mock_gemini_ocr_and_confirmation_plan(self):
        # 47: Gemini OCR aniqlagan yangi mahsulotni saqlashdan oldin tasdiq so'raydi
        mocked_gemini = {
            "doc_type": "label",
            "summary": "Yorliqdan yangi mahsulot aniqlandi: Onyx Gold 80x80",
            "ocr_text": "ONYX GOLD 80x80 210000",
            "detected_product_name": "Onyx Gold 80x80",
            "detected_sku": "OG80",
            "detected_size": "80x80",
            "detected_color": "oltin",
            "total_amount": "210000",
            "confidence": 0.92,
            "answer": "Narxi 210 000 so'm",
        }
        with patch.dict(os.environ, {"GEMINI_API_KEY": "test-key"}), \
             patch("app.services.ai_vision._call_gemini_vision", return_value=mocked_gemini):
            r = self.client.post(
                "/ai/vision",
                files={"file": ("label.png", _make_png((200, 170, 80)), "image/png")},
                data={"question": "Buni yangi mahsulot sifatida bazaga saqla"},
                headers=self._hdr(),
            )
            self.assertEqual(r.status_code, 200, r.text)
            body = r.json()
            self.assertEqual(body["doc_type"], "label")
            self.assertEqual(body["ocr_text"], "ONYX GOLD 80x80 210000")
            self.assertIsNotNone(body["action"])
            self.assertEqual(body["action"]["tool"], "add_product")
            self.assertEqual(body["action"]["status"], "pending")

    def test_11_vision_validation_and_permissions(self):
        # 48: Bo'sh fayl 400
        r = self.client.post(
            "/ai/vision",
            files={"file": ("empty.png", b"", "image/png")},
            headers=self._hdr(),
        )
        self.assertEqual(r.status_code, 400)

        # 49: Sotuvchiga 403
        r2 = self.client.post(
            "/ai/vision",
            files={"file": ("tile.png", _make_png(), "image/png")},
            headers=self._hdr(admin=False),
        )
        self.assertEqual(r2.status_code, 403)

        # 50: Log yozilganini tekshirish
        logs = self.client.get("/ai/log?limit=10", headers=self._hdr())
        self.assertEqual(logs.status_code, 200)
        self.assertGreaterEqual(len(logs.json()), 5)


if __name__ == "__main__":
    unittest.main()
