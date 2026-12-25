"""Sozlamalar. Barchasi muhit o'zgaruvchilaridan yoki .env faylidan olinadi."""
import hashlib
import os
import secrets
from pathlib import Path

# .env fayli mavjud bo'lsa, avtomatik yuklash
env_file = Path(__file__).resolve().parent.parent / ".env"
if env_file.exists():
    with open(env_file, "r", encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if line and not line.startswith("#") and "=" in line:
                k, v = line.split("=", 1)
                os.environ.setdefault(k.strip(), v.strip())



class Settings:
    _raw_db: str = (os.getenv("DATABASE_URL") or "").strip().strip('"').strip("'")
    if not _raw_db:
        _raw_db = "mysql+pymysql://root:password@localhost:3306/stone_erp?charset=utf8mb4"

    if _raw_db.startswith("postgres://"):
        _raw_db = _raw_db.replace("postgres://", "postgresql+psycopg2://", 1)
    elif _raw_db.startswith("postgresql://") and "+psycopg2" not in _raw_db:
        _raw_db = _raw_db.replace("postgresql://", "postgresql+psycopg2://", 1)
    elif _raw_db.startswith("mysql://"):
        _raw_db = _raw_db.replace("mysql://", "mysql+pymysql://", 1)

    # Aiven va boshqa bulutli MySQL uchun ssl-mode parametrini tozalash (PyMySQL connect_args orqali oladi)
    _raw_db = _raw_db.replace("?ssl-mode=REQUIRED", "").replace("&ssl-mode=REQUIRED", "")
    _raw_db = _raw_db.replace("?ssl-mode=required", "").replace("&ssl-mode=required", "")

    database_url: str = _raw_db
    secret_key: str = os.getenv("SECRET_KEY", "dev-only-change-me")
    token_minutes: int = int(os.getenv("TOKEN_MINUTES", "60"))
    refresh_minutes: int = int(os.getenv("REFRESH_MINUTES", "43200"))  # 30 kun
    admin_username: str = os.getenv("ADMIN_USERNAME", "admin")
    # Faqat bo'sh bazani boshlang'ich to'ldirishda ishlatiladi; berilmasa tasodifiy parol
    admin_password: str = os.getenv("ADMIN_PASSWORD") or secrets.token_urlsafe(24)
    # Gemini: AI Reklama Studio va Visual AI (kalit bo'lmasa demo rejim)
    gemini_api_key: str = (os.getenv("GEMINI_API_KEY") or "").strip()
    gemini_image_model: str = (os.getenv("GEMINI_IMAGE_MODEL") or "gemini-2.5-flash-image").strip()
    cors_origins: list[str] = [
        o.strip() for o in os.getenv("CORS_ORIGINS", "*").split(",") if o.strip()
    ]


settings = Settings()

_is_prod = bool(os.getenv("RENDER") or os.getenv("ENVIRONMENT", "").lower() in ("prod", "production"))
_raw_secret = os.getenv("SECRET_KEY", "").strip()
if _is_prod and (not _raw_secret or _raw_secret == "dev-only-change-me"):
    # Render Dashboard'da SECRET_KEY qo'lda kiritilmagan bo'lsa, hech qachon ochiq "dev-only-change-me"
    # kaliti ishlatilmaydi — DB/servis identifikatoridan kuchli 64 belgili kalit hosil qilinadi.
    _seed_material = "|".join([
        os.getenv("DATABASE_URL", ""),
        os.getenv("RENDER_SERVICE_ID", ""),
        os.getenv("RENDER_EXTERNAL_HOSTNAME", ""),
        os.getenv("ADMIN_PASSWORD_HASH", os.getenv("ADMIN_PASSWORD", "")),
    ])
    if _seed_material.strip("|"):
        settings.secret_key = hashlib.sha256(f"StoneX_Prod_Fallback:{_seed_material}".encode()).hexdigest()
    else:
        settings.secret_key = secrets.token_urlsafe(48)
    print("⚠️ XAVFSIZLIK: Render muhitida alohida SECRET_KEY o'rnatish tavsiya etiladi (vaqtinchalik kuchli fallback qo'llandi).")
elif _is_prod and len(settings.secret_key) < 24:
    print("⚠️ XAVFSIZLIK: Render muhitidagi SECRET_KEY kamida 24 belgi bo'lishi tavsiya etiladi.")
if (
    settings.secret_key == "dev-only-change-me"
    and not settings.database_url.startswith("sqlite")
):
    print("OGOHLANTIRISH: Production muhitida SECRET_KEY o'rnatilmagan!")
