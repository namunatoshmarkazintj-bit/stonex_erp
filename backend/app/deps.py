"""Autentifikatsiya va ruxsatlar. Rol HAR SAFAR bazadan olinadi — tokenga ishonilmaydi."""
from fastapi import Depends, HTTPException, Request, status
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from sqlalchemy.orm import Session

from .config import settings
from .database import get_db
from .models import AuditLog, User
from .security import decode_token_claims

_bearer = HTTPBearer(auto_error=False)


def get_client_ip(request: Request | None) -> str:
    if request is None:
        return "unknown"
    xff = request.headers.get("x-forwarded-for")
    if xff:
        return xff.split(",")[0].strip()
    return request.client.host if request.client else "unknown"


def log_audit(
    db: Session,
    *,
    action: str,
    actor: User | None = None,
    actor_name: str | None = None,
    target: str | None = None,
    ip: str | None = None,
    details: str | None = None,
    commit: bool = False,
) -> None:
    """Muhim xavfsizlik va boshqaruv hodisalarini bazaga yozish."""
    try:
        db.add(
            AuditLog(
                actor_id=actor.id if actor else None,
                actor_name=(actor.full_name or actor.username) if actor else actor_name,
                action=action[:64],
                target=target[:128] if target else None,
                ip=ip[:64] if ip else None,
                details=details,
            )
        )
        if commit:
            db.commit()
    except Exception:
        if commit:
            db.rollback()


def get_current_user(
    creds: HTTPAuthorizationCredentials | None = Depends(_bearer),
    db: Session = Depends(get_db),
) -> User:
    unauth = HTTPException(status.HTTP_401_UNAUTHORIZED, "Kirish talab qilinadi")
    if creds is None:
        raise unauth
    claims = decode_token_claims(creds.credentials, settings.secret_key)
    if claims is None or claims.get("typ", "access") != "access":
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
    ):
        raise HTTPException(
            status.HTTP_401_UNAUTHORIZED,
            "Hisobingiz bloklangan, chiqilgan yoki sessiya eskirgan. Qayta kiring.",
        )
    return user


def require_roles(*allowed_roles: str):
    def checker(user: User = Depends(get_current_user)) -> User:
        if user.role != "master" and user.role not in allowed_roles:
            raise HTTPException(status.HTTP_403_FORBIDDEN, "Bu amal uchun ruxsat yo'q")
        return user

    return checker
