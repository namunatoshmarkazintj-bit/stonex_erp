import time
from collections import defaultdict
from fastapi import APIRouter, Depends, HTTPException, Request
from sqlalchemy import select
from sqlalchemy.orm import Session

from ..config import settings
from ..database import get_db
from ..deps import get_current_user
from ..models import Notification, User
from ..schemas import LoginIn, LoginOut, RefreshIn, UserOut
from ..security import (
    create_refresh_token,
    create_token,
    decode_refresh_token,
    password_stamp,
    verify_password,
)

router = APIRouter(prefix="/auth", tags=["auth"])

# Brute-force himoyasi: 10 daqiqada 8 ta noto'g'ri urinishdan keyin 5 daqiqa bloklash
_FAILED_ATTEMPTS: dict[str, list[float]] = defaultdict(list)
_BLOCKED_UNTIL: dict[str, float] = {}


def _check_rate_limit(key: str) -> None:
    now = time.time()
    until = _BLOCKED_UNTIL.get(key, 0.0)
    if until > now:
        wait_sec = int(until - now) + 1
        raise HTTPException(
            429,
            f"Juda ko‘p noto‘g‘ri urinish! Xavfsizlik uchun {wait_sec} soniya kutib qayta urinib ko‘ring.",
        )
    attempts = [t for t in _FAILED_ATTEMPTS[key] if now - t < 600]
    _FAILED_ATTEMPTS[key] = attempts


# Aldov (honeypot) parollar: hech qachon ishlamaydi. Ochiq qolgan eski parollar va fayllarda
# atayin qoldirilgan soxta parol bilan urinish bo'lsa, adminga ogohlantirish yuboriladi.
_DECOY_PASSWORDS = {"admin77777", "admin777", "master777", "admin12345", "admin123"}
_DECOY_ALERTED: dict[str, float] = {}


def _alert_decoy(db: Session, username: str, client_ip: str) -> None:
    now = time.time()
    if now - _DECOY_ALERTED.get(client_ip, 0.0) < 600:
        return
    _DECOY_ALERTED[client_ip] = now
    try:
        db.add(Notification(
            title="⚠ Shubhali kirish urinishi",
            message=f"Kimdir eski yoki soxta parol bilan '{username[:40]}' hisobiga kirishga urindi (IP: {client_ip}).",
            kind="warning",
            is_read=False,
        ))
        db.commit()
    except Exception:
        db.rollback()


def _record_failure(key: str) -> None:
    now = time.time()
    attempts = [t for t in _FAILED_ATTEMPTS[key] if now - t < 600]
    attempts.append(now)
    _FAILED_ATTEMPTS[key] = attempts
    if len(attempts) >= 8:
        _BLOCKED_UNTIL[key] = now + 300
        _FAILED_ATTEMPTS[key] = []


@router.post("/login", response_model=LoginOut)
def login(data: LoginIn, request: Request, db: Session = Depends(get_db)):
    client_ip = request.client.host if request.client else "unknown"
    rate_key = f"{client_ip}:{data.username.strip().lower()}"
    _check_rate_limit(rate_key)
    try:
        user = db.scalar(select(User).where(User.username == data.username.strip()))
        if (
            user is None
            or not user.is_active
            or not getattr(user, 'can_login', True)
            or getattr(user, 'is_archived', False)
            or not verify_password(data.password, user.password_hash)
        ):
            _record_failure(rate_key)
            if data.password.strip() in _DECOY_PASSWORDS:
                _alert_decoy(db, data.username.strip(), client_ip)
            raise HTTPException(401, "Login yoki parol noto'g'ri (yoki xodim arxivlangan/faol emas)")
        # Ekranda rol tanlash mosligi tekshiriladi
        if data.role and data.role != user.role:
            _record_failure(rate_key)
            raise HTTPException(403, "Bu akkaunt tanlangan rol uchun emas")
        _FAILED_ATTEMPTS.pop(rate_key, None)
        _BLOCKED_UNTIL.pop(rate_key, None)
        return _issue_tokens(user)
    except HTTPException:
        raise
    except Exception:
        raise HTTPException(500, "Kirish jarayonida ichki xatolik yuz berdi")


def _issue_tokens(user: User) -> LoginOut:
    sub = str(user.id)
    return LoginOut(
        access_token=create_token(sub, settings.secret_key, settings.token_minutes),
        refresh_token=create_refresh_token(sub, settings.secret_key, settings.refresh_minutes,
                                           password_stamp(user.password_hash, settings.secret_key)),
        user=UserOut.model_validate(user),
    )


@router.post("/refresh", response_model=LoginOut)
def refresh_tokens(data: RefreshIn, db: Session = Depends(get_db)):
    """Ilova login so'ramasdan sessiyani uzaytiradi. Bloklangan xodim yoki parol
    almashtirilgan bo'lsa ishlamaydi — u holda qayta login kerak."""
    unauth = HTTPException(401, "Sessiya muddati tugagan. Qayta kiring.")
    claims = decode_refresh_token(data.refresh_token, settings.secret_key)
    if claims is None:
        raise unauth
    try:
        user = db.get(User, int(claims["sub"]))
    except (KeyError, TypeError, ValueError):
        raise unauth
    if (
        user is None
        or not user.is_active
        or not getattr(user, "can_login", True)
        or getattr(user, "is_archived", False)
        or claims.get("pw") != password_stamp(user.password_hash, settings.secret_key)
    ):
        raise unauth
    return _issue_tokens(user)


@router.get("/me", response_model=UserOut)
def me(user: User = Depends(get_current_user)):
    return user
