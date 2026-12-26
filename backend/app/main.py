from contextlib import asynccontextmanager
from pathlib import Path

from fastapi import FastAPI, HTTPException, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse
from starlette.middleware.gzip import GZipMiddleware
from fastapi.staticfiles import StaticFiles

from .config import settings
from . import brand
from .database import Base, SessionLocal, engine, ensure_migrations
from .models import User
from .security import decode_token_claims, verify_file_signature
from .routers import (
    ai,
    ai_phase6,
    public,
    attendance,
    audit,
    auth,
    backup,
    customers,
    deliveries,
    finance,
    maintenance,
    notifications,
    production,
    products,
    sales,
    stock,
    studio,
    users,
    settings as settings_router,
)

uploads_dir = Path(__file__).resolve().parent.parent / "uploads"
(uploads_dir / "products").mkdir(parents=True, exist_ok=True)
(uploads_dir / "customers").mkdir(parents=True, exist_ok=True)


@asynccontextmanager
async def lifespan(_: FastAPI):
    # Jadvallarni yaratish va yangi ustunlarni migratsiya qilish
    try:
        Base.metadata.create_all(engine)
    except Exception as e:
        print(f"create_all xabari: {e}")
    try:
        ensure_migrations()
    except Exception as e:
        print(f"Migratsiya xabari: {e}")

    # Faqat baza bo'sh bo'lsa boshlang'ich seed qilinadi (har safar qayta yuklab serverni qotirmaydi)
    try:
        from .models import User
        from .security import hash_password
        from .database import SessionLocal
        from sqlalchemy import select, func
        with engine.connect() as conn:
            user_count = conn.scalar(select(func.count(User.id)))
            if not user_count:
                from .seed import main as seed_db
                seed_db()

        # Master/admin parollari faqat muhitdagi xeshdan olinadi (kodda parol yo'q)
        from .account_secrets import sync_privileged_accounts
        sync_privileged_accounts()

        # Oldin bekor qilingan / qaytarilgan cheklarning qaytarilgan puli moliyada bir marta yoziladi
        try:
            from .services.refunds import backfill_refunds
            with SessionLocal() as _db:
                n = backfill_refunds(_db)
                if n:
                    print(f"Qaytarilgan pul yozuvlari qo'shildi: {n} ta chek")
        except Exception as e:
            print(f"Qaytarilgan pul yozuvlari xabari: {e}")
    except Exception as e:
        print(f"Boshlang'ich seed xabari: {e}")
    yield


app = FastAPI(
    title=brand.API_TITLE,
    version="0.1.0",
    lifespan=lifespan,
    docs_url=None,
    redoc_url=None,
    openapi_url=None,
)
app.add_middleware(GZipMiddleware, minimum_size=500)
app.add_middleware(
    CORSMiddleware,
    allow_origins=settings.cors_origins,
    allow_methods=["GET", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"],
    allow_headers=["Authorization", "Content-Type", "Accept", "Origin"],
)


@app.middleware("http")
async def security_headers_middleware(request: Request, call_next):
    response = await call_next(request)
    response.headers["X-Content-Type-Options"] = "nosniff"
    response.headers["X-Frame-Options"] = "DENY"
    response.headers["Referrer-Policy"] = "no-referrer"
    response.headers["Strict-Transport-Security"] = "max-age=31536000; includeSubDomains"
    response.headers["Permissions-Policy"] = "camera=(), microphone=(), geolocation=()"
    response.headers["X-Permitted-Cross-Domain-Policies"] = "none"
    if not request.url.path.startswith("/uploads/products"):
        response.headers.setdefault("Cache-Control", "no-store")
    return response


@app.get("/uploads/customers/{filename:path}")
def get_protected_customer_upload(
    filename: str,
    request: Request,
    exp: int | None = None,
    sig: str | None = None,
):
    """Mijoz / pasport rasmlari faqat avtorizatsiya yoki imzolangan URL orqali beriladi."""
    if ".." in filename or filename.startswith("/") or "\\" in filename:
        raise HTTPException(400, "Noto'g'ri fayl yo'li")
    rel_url = f"/uploads/customers/{filename}"
    authorized = False
    if exp is not None and sig:
        authorized = verify_file_signature(rel_url, exp, sig, settings.secret_key)
    if not authorized:
        auth_hdr = request.headers.get("authorization") or ""
        if auth_hdr.lower().startswith("bearer "):
            token = auth_hdr.split(" ", 1)[1].strip()
            claims = decode_token_claims(token, settings.secret_key)
            if claims and claims.get("typ", "access") == "access":
                try:
                    with SessionLocal() as db:
                        u = db.get(User, int(claims["sub"]))
                        if (
                            u is not None
                            and u.is_active
                            and getattr(u, "can_login", True)
                            and not getattr(u, "is_archived", False)
                            and int(claims.get("ver", 1)) == int(getattr(u, "token_version", 1) or 1)
                        ):
                            authorized = True
                except Exception:
                    authorized = False
    if not authorized:
        raise HTTPException(401, "Kirish talab qilinadi")
    customers_root = (uploads_dir / "customers").resolve()
    target = (customers_root / filename).resolve()
    if not target.is_relative_to(customers_root) or not target.is_file():
        raise HTTPException(404, "Fayl topilmadi")
    return FileResponse(target, headers={"Cache-Control": "private, no-store"})


app.mount("/uploads/products", StaticFiles(directory=str(uploads_dir / "products")), name="uploads_products")

for r in (ai, ai_phase6, public, auth, users, products, stock, customers, sales, production, finance, notifications, attendance, deliveries, settings_router, backup, maintenance, studio, audit):
    app.include_router(r.router)


@app.get("/")
def root():
    return {
        "title": brand.API_TITLE,
        "status": "online",
        "ping": "/ping",
        "version": "4.0.1-purchases",
    }


@app.get("/health")
def health():
    # Ochiq endpoint faqat server uyg'oqligini qaytaradi (ichki RAM/disk/OS ma'lumotlari berilmaydi)
    return {"status": "ok"}


@app.get("/ping")
def ping():
    return {"status": "awake"}


@app.get("/setup-db")
def setup_db():
    try:
        from .models import User
        from sqlalchemy import select, func
        Base.metadata.create_all(engine)
        with engine.connect() as conn:
            user_count = conn.scalar(select(func.count(User.id)))
            if user_count and user_count > 0:
                return {
                    "status": "already_initialized",
                    "message": "Baza allaqachon sozlangan! Mavjud ma'lumotlar xavfsizligi uchun qayta seed qilinmadi.",
                }
        from .seed import main as seed_db
        seed_db()
        return {
            "status": "success",
            "message": "Baza va boshlang'ich foydalanuvchilar muvaffaqiyatli tayyorlandi!",
        }
    except Exception:
        return {
            "status": "error",
            "message": "Bazani sozlashda xatolik yuz berdi.",
        }

