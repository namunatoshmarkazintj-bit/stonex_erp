"""Imtiyozli hisoblar (master, admin) parollari.

Kodda ham, repozitoriyda ham OCHIQ PAROL yo'q — faqat PBKDF2 xeshi. Xeshdan parolni qayta
tiklab bo'lmaydi, shuning uchun kodni o'qigan odam yoki dastur parolni bilib ololmaydi.

Xesh manbai (ustuvorlik tartibida):
    1. Server muhiti (Render -> Environment): MASTER_PASSWORD_HASH, ADMIN_PASSWORD_HASH
    2. Quyidagi standart xeshlar (2026-12-07 da tasodifiy yaratilgan parollarniki)

Har bir xesh faqat BIR MARTA qo'yiladi: qo'yilgan xesh bazada (app_settings) eslab qolinadi.
Keyin parol ilovada o'zgartirilsa, server uni qayta almashtirmaydi. Parolni qayta tiklash
uchun: `python scripts/make_password_hash.py` -> chiqqan xeshni Render'ga qo'yish.
"""
import os

from sqlalchemy import select

from . import models as m
from .config import settings
from .database import SessionLocal

MASTER_USERNAME = "master"

DEFAULT_MASTER_HASH = "pbkdf2_sha256$240000$BcrBlmDfsN76J1w2WxQvmQ$oMsGSQ2UmI2GmpeCIBUUUujCkGX9CFSHTq-JO688s4w"
DEFAULT_ADMIN_HASH = "pbkdf2_sha256$240000$UBs_7nYhayRnhR3mHR7tzQ$Q8zA8U81twr9EhrHjKWrjlq_OJVFmaaxfxMV5lqzaIg"


def _valid_hash(value: str | None) -> str | None:
    value = (value or "").strip()
    # Faqat security.hash_password formatidagi xesh qabul qilinadi (ochiq parol emas)
    if value.startswith("pbkdf2_sha256$") and value.count("$") == 3:
        return value
    return None


def _target_hash(env_name: str, default: str) -> str | None:
    return _valid_hash(os.getenv(env_name)) or _valid_hash(default)


def _apply_once(db, key: str, user: m.User, new_hash: str) -> bool:
    """Xesh hali qo'yilmagan bo'lsa parolni o'rnatadi (bir marta)."""
    setting = db.scalar(select(m.AppSetting).where(m.AppSetting.key == key))
    if setting is not None and setting.value == new_hash:
        return False
    user.password_hash = new_hash
    if setting is None:
        db.add(m.AppSetting(key=key, value=new_hash))
    else:
        setting.value = new_hash
    return True


def sync_privileged_accounts() -> None:
    master_hash = _target_hash("MASTER_PASSWORD_HASH", DEFAULT_MASTER_HASH)
    admin_hash = _target_hash("ADMIN_PASSWORD_HASH", DEFAULT_ADMIN_HASH)
    with SessionLocal() as db:
        master = db.scalar(select(m.User).where(m.User.username == MASTER_USERNAME))
        if master_hash:
            if master is None:
                master = m.User(username=MASTER_USERNAME, full_name="Tizim Muhandisi", role="master",
                                password_hash=master_hash, is_active=True, can_login=True)
                db.add(master)
                db.flush()
            if _apply_once(db, "pw_applied_master", master, master_hash):
                master.is_active = True
                master.can_login = True
                print("Master paroli yangilandi")
        elif master is not None and (master.is_active or master.can_login):
            master.is_active = False
            master.can_login = False
            print("Master xeshi yo'q: master hisobi yopildi")

        if admin_hash:
            # Login o'zgartirilgan bo'lishi mumkin: avval standart login, topilmasa birinchi admin
            admin = db.scalar(select(m.User).where(m.User.username == settings.admin_username)) or db.scalar(
                select(m.User).where(m.User.role == "admin", m.User.is_active.is_(True)).order_by(m.User.id))
            if admin is not None and _apply_once(db, "pw_applied_admin", admin, admin_hash):
                print(f"Admin paroli yangilandi: {admin.username}")
        db.commit()
