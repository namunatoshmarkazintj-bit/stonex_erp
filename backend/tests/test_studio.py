"""AI Reklama Studio integratsiya testlari."""
import contextlib
import os
import tempfile
from decimal import Decimal

from fastapi.testclient import TestClient

os.environ.setdefault("SECRET_KEY", "test-secret-key-studio")

from app.database import Base, get_db  # noqa: E402
from app.main import app  # noqa: E402
from app import brand  # noqa: E402

brand.STUDIO_ENABLED = True  # studiya testlari ikkala brendda ham ishlaydi
from app import models as m  # noqa: E402
from app import roles  # noqa: E402
from app.security import create_token, hash_password  # noqa: E402
from sqlalchemy import create_engine  # noqa: E402
from sqlalchemy.orm import sessionmaker  # noqa: E402


@contextlib.contextmanager
def make_client():
    tmp = tempfile.NamedTemporaryFile(suffix=".db", delete=False)
    tmp.close()
    engine = create_engine(
        f"sqlite:///{tmp.name}",
        connect_args={"check_same_thread": False},
    )
    TestingSession = sessionmaker(bind=engine, autoflush=False, expire_on_commit=False)
    Base.metadata.create_all(engine)

    def override_db():
        db = TestingSession()
        try:
            yield db
        finally:
            db.close()

    app.dependency_overrides[get_db] = override_db

    with TestingSession() as db:
        admin = m.User(
            username="studio_admin",
            full_name="Studio Admin",
            role=roles.ADMIN,
            can_login=True,
            password_hash=hash_password("Admin123!"),
            is_active=True,
        )
        db.add(admin)
        prod = m.Product(
            name="Oq Marmar Royal",
            category="Marmar",
            sku="MRM-001",
            unit="m2",
            price=Decimal("250000"),
            cost_price=Decimal("180000"),
            stock=Decimal("100"),
            is_active=True,
        )
        db.add(prod)
        cust = m.Customer(name="Azizbek Test", phone="+998901234567")
        db.add(cust)
        db.commit()
        token = create_token(str(admin.id), os.environ["SECRET_KEY"], 60)
        prod_id = prod.id
        cust_id = cust.id

    with TestClient(app) as tc:
        yield tc, token, prod_id, cust_id

    app.dependency_overrides.clear()
    engine.dispose()
    try:
        os.unlink(tmp.name)
    except OSError:
        pass


def test_studio_full_workflow():
    with make_client() as (tc, token, prod_id, cust_id):
        _run_workflow_assertions(tc, token, prod_id, cust_id)


def _run_workflow_assertions(tc, token, prod_id, cust_id):
    headers = {"Authorization": f"Bearer {token}"}

    # 1. Dashboard
    r = tc.get("/studio/dashboard", headers=headers)
    assert r.status_code == 200
    assert r.json()["catalog_count"] >= 1

    # 2. Upload valid PNG & reject invalid file
    bad = tc.post(
        "/studio/upload-image?folder=rooms",
        headers=headers,
        files={"file": ("bad.txt", b"not-an-image", "text/plain")},
    )
    assert bad.status_code == 400

    png_bytes = b"\x89PNG\r\n\x1a\n" + b"\x00" * 32
    up = tc.post(
        "/studio/upload-image?folder=rooms",
        headers=headers,
        files={"file": ("room.png", png_bytes, "image/png")},
    )
    assert up.status_code == 200
    room_url = up.json()["image_url"]
    assert room_url.startswith("/uploads/studio/rooms/")

    # 3. 3-view catalog update
    cat_up = tc.put(
        f"/studio/catalog/{prod_id}",
        headers=headers,
        json={
            "material_type": "Tabiiy Marmar",
            "short_description": "Oq rangli premium marmar",
            "front_image_url": room_url,
            "back_image_url": room_url,
            "side_image_url": room_url,
            "extra_images": [],
        },
    )
    assert cat_up.status_code == 200
    assert cat_up.json()["front_image_url"] == room_url

    # 4. Finished products CRUD
    fp = tc.post(
        "/studio/finished",
        headers=headers,
        json={
            "name": "Marmar Zinapoya",
            "category": "Zinapoyalar",
            "material_used": "Oq Marmar",
            "images": [room_url],
            "price": 450000,
            "pricing_method": "metr",
        },
    )
    assert fp.status_code == 201
    fp_id = fp.json()["id"]
    assert len(tc.get("/studio/finished", headers=headers).json()) == 1
    assert tc.delete(f"/studio/finished/{fp_id}", headers=headers).status_code == 200

    # 5. AI Design generation (Demo mode when GEMINI_API_KEY unset)
    os.environ.pop("GEMINI_API_KEY", None)
    gen = tc.post(
        "/studio/designs/generate",
        headers=headers,
        json={
            "title": "Mehmonxona dizayni",
            "room_type": "Mehmonxona",
            "original_image_url": room_url,
            "placements": [
                {
                    "product_id": prod_id,
                    "zone": "Polga",
                    "area_m2": 20,
                    "quantity": 20,
                    "extra_service_cost": 100000,
                }
            ],
            "customer_id": cust_id,
        },
    )
    assert gen.status_code == 201
    d = gen.json()
    assert d["ai_status"] == "demo"
    assert d["result_image_url"] is None
    assert float(d["estimated_total"]) == 5100000.0
    assert "Mehmonxona" in (d["prompt_used"] or "")

    # 6. Create Sale from Design
    sale_res = tc.post(
        f"/studio/designs/{d['id']}/create-sale",
        headers=headers,
        json={"paid": 1000000, "payment_method": "naqd"},
    )
    assert sale_res.status_code == 200
    assert sale_res.json()["sale_id"] is not None
    assert sale_res.json()["order_status"] == "ordered"


if __name__ == "__main__":
    test_studio_full_workflow()
    print("STUDIO_BACKEND_TEST_PASSED")
