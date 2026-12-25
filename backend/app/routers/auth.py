import time
from fastapi import APIRouter, Depends, HTTPException, Request
from sqlalchemy import select
from sqlalchemy.orm import Session

from ..config import settings
from ..database import get_db
from ..deps import get_client_ip, get_current_user, log_audit
from ..models import LoginThrottle, Notification, User
from ..schemas import LoginIn, LoginOut, RefreshIn, UserOut
from ..security import (
    create_refresh_token,
    create_token,
    decode_token_claims,
    password_stamp,
    dummy_verify,
    verify_password,
)

router = APIRouter(prefix="/auth", tags=["auth"])

# Aldov (honeypot) parollar: hech qachon ishlamaydi. Ochiq qolgan eski parollar va fayllarda
# atayin qoldirilgan soxta parol bilan urinish bo'lsa, adminga ogohlantirish yuboriladi.
_DECOY_PASSWORDS = {"admin77777", "admin777", "master777", "admin12345", "admin123"}
_DECOY_ALERTED: dict[str, float] = {}


def _check_rate_limit(db: Session, key: str) -> None:
    now = int(time.time())
    row = db.get(LoginThrottle, key)
    if row is None:
        return
    if row.blocked_until > now:
        wait_sec = int(row.blocked_until - now) + 1
        raise HTTPException(
            429,
            f"Juda ko‘p noto‘g‘ri urinish! Xavfsizlik uchun {wait_sec} soniya kutib qayta urinib ko‘ring.",
        )
    if row.window_start and now - row.window_start >= 600:
        row.attempts = 0
        row.window_start = now
        row.blocked_until = 0
        db.commit()


def _record_failure(db: Session, key: str) -> None:
    now = int(time.time())
    row = db.get(LoginThrottle, key)
    if row is None:
        row = LoginThrottle(rate_key=key, attempts=1, window_start=now, blocked_until=0)
        db.add(row)
    else:
        if not row.window_start or now - row.window_start >= 600:
            row.attempts = 1
            row.window_start = now
            row.blocked_until = 0
        else:
            row.attempts += 1
        if row.attempts >= 8:
            row.blocked_until = now + 300
            row.attempts = 0
    db.commit()


def _clear_rate_limit(db: Session, key: str) -> None:
    row = db.get(LoginThrottle, key)
    if row is not None:
        db.delete(row)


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
        log_audit(
            db,
            action="login_decoy",
            target=username[:64],
            ip=client_ip,
            details="Aldov/eski parol bilan kirishga urinish",
        )
        db.commit()
    except Exception:
        db.rollback()


def _issue_tokens(user: User) -> LoginOut:
    ver = int(getattr(user, "token_version", 1) or 1)
    access = create_token(str(user.id), settings.secret_key, settings.token_minutes, token_version=ver)
    refresh = create_refresh_token(str(user.id), settings.secret_key, settings.refresh_minutes, token_version=ver,
                                   stamp=password_stamp(user.password_hash, settings.secret_key))
    return LoginOut(access_token=access, refresh_token=refresh, user=UserOut.model_validate(user))


@router.post("/login", response_model=LoginOut)
def login(data: LoginIn, request: Request, db: Session = Depends(get_db)):
    client_ip = get_client_ip(request)
    username_clean = data.username.strip()
    rate_key = f"{client_ip}:{username_clean.lower()}"[:160]
    _check_rate_limit(db, rate_key)
    try:
        user = db.scalar(select(User).where(User.username == username_clean))
        if user is None:
            dummy_verify()
            pw_ok = False
        else:
            pw_ok = verify_password(data.password, user.password_hash)

        if (
            user is None
            or not user.is_active
            or not getattr(user, "can_login", True)
            or getattr(user, "is_archived", False)
            or not pw_ok
        ):
            _record_failure(db, rate_key)
            if data.password.strip() in _DECOY_PASSWORDS:
                _alert_decoy(db, username_clean, client_ip)
            else:
                log_audit(
                    db,
                    action="login_failed",
                    target=username_clean[:64],
                    ip=client_ip,
                    commit=True,
                )
            raise HTTPException(401, "Login yoki parol noto'g'ri (yoki xodim arxivlangan/faol emas)")

        # Ekranda rol tanlash mosligi tekshiriladi
        if data.role and data.role != user.role:
            _record_failure(db, rate_key)
            log_audit(
                db,
                action="login_role_mismatch",
                actor=user,
                target=data.role,
                ip=client_ip,
                commit=True,
            )
            raise HTTPException(403, "Bu akkaunt tanlangan rol uchun emas")

        _clear_rate_limit(db, rate_key)
        log_audit(db, action="login_success", actor=user, target=user.username, ip=client_ip)
        db.commit()
        return _issue_tokens(user)
    except HTTPException:
        raise
    except Exception:
        db.rollback()
        raise HTTPException(500, "Kirish jarayonida ichki xatolik yuz berdi")


@router.post("/refresh", response_model=LoginOut)
def refresh_tokens(data: RefreshIn, request: Request, db: Session = Depends(get_db)):
    """Yaroqli refresh token orqali yangi access va refresh token berish."""
    unauth = HTTPException(401, "Sessiya muddati tugagan. Qayta kiring.")
    claims = decode_token_claims(data.refresh_token, settings.secret_key)
    if claims is None or claims.get("typ") != "refresh":
        raise unauth
    try:
        user_id = int(claims["sub"])
    except (KeyError, TypeError, ValueError):
        raise unauth
    user = db.get(User, user_id)
    if (
        user is None
        or not user.is_active
        or not getattr(user, "can_login", True)
        or getattr(user, "is_archived", False)
        or int(claims.get("ver", 1)) != int(getattr(user, "token_version", 1) or 1)
        # Eski kalitlarda iz yo'q; yangilarida parol izi mos kelishi kerak
        or ("pw" in claims and claims["pw"] != password_stamp(user.password_hash, settings.secret_key))
    ):
        raise unauth
    log_audit(db, action="token_refresh", actor=user, target=user.username, ip=get_client_ip(request), commit=True)
    return _issue_tokens(user)


@router.post("/logout")
def logout(request: Request, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    """Faqat shu qurilmadan chiqish: ilova o'z tokenlarini o'chiradi.
    Boshqa qurilmalar kirgan holicha qoladi. Xodimni hamma joydan chiqarish uchun
    admin uning parolini almashtiradi yoki bloklaydi (token_version oshadi)."""
    log_audit(db, action="logout", actor=user, target=user.username, ip=get_client_ip(request))
    db.commit()
    return {"status": "ok"}


@router.get("/me", response_model=UserOut)
def me(user: User = Depends(get_current_user)):
    return user
