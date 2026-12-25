from fastapi import APIRouter, Depends, HTTPException, Request
from sqlalchemy import select
from sqlalchemy.orm import Session

from .. import roles
from ..database import get_db
from ..deps import get_client_ip, get_current_user, log_audit, require_roles
from ..models import User
from ..schemas import UserCreate, UserOut, UserShiftUpdate, UserUpdate
from ..security import hash_password

router = APIRouter(prefix="/users", tags=["users"])

_WEAK_PASSWORDS = {"123456", "1234567", "12345678", "password", "qwerty", "admin123", "admin12345", "admin777", "admin77777", "master777"}


def _validate_password_strength(pw: str) -> None:
    if len(pw) < 6:
        raise HTTPException(400, "Parol kamida 6 ta belgidan iborat bo'lishi shart")
    if pw.strip().lower() in _WEAK_PASSWORDS:
        raise HTTPException(400, "Bu juda oddiy yoki taqiqlangan parol. Kuchliroq parol tanlang.")


@router.get("", response_model=list[UserOut])
def list_users(role: str | None = None, db: Session = Depends(get_db),
               user: User = Depends(get_current_user)):
    if user.role not in (roles.MASTER, roles.ADMIN, roles.HEAD, roles.FOREMAN) and role != roles.WORKER:
        raise HTTPException(403, "Bu amal uchun ruxsat yo'q")
    q = select(User).where(User.is_archived.is_(False), User.role != roles.MASTER).order_by(User.id)
    if role:
        q = q.where(User.role == role)
    elif user.role not in (roles.MASTER, roles.ADMIN, roles.HEAD, roles.FOREMAN):
        q = q.where(User.role == roles.WORKER)
    return db.scalars(q).all()


@router.get("/archived", response_model=list[UserOut])
def list_archived_users(db: Session = Depends(get_db), _: User = Depends(require_roles(roles.ADMIN))):
    """Arxivlangan (o'chirilgan) xodimlar ro'yxati."""
    q = select(User).where(User.is_archived.is_(True), User.role != roles.MASTER).order_by(User.archived_at.desc(), User.id)
    return db.scalars(q).all()


@router.post("", response_model=UserOut, status_code=201)
def create_user(data: UserCreate, request: Request, db: Session = Depends(get_db),
                admin: User = Depends(require_roles(roles.ADMIN))):
    import uuid
    if data.role == roles.FOREMAN:
        existing = db.scalar(select(User).where(User.role == roles.FOREMAN, User.is_active == True))
        if existing:
            raise HTTPException(400, "Tizimda faqat 1 ta Ish boshqaruvchi akkaunti bo'lishi mumkin!")

    if data.can_login:
        if not data.username or len(data.username.strip()) < 3:
            raise HTTPException(400, "Dasturga kiruvchi xodim uchun login kiritilishi shart (kamida 3 belgi)")
        if not data.password:
            raise HTTPException(400, "Dasturga kiruvchi xodim uchun parol kiritilishi shart (kamida 6 belgi)")
        _validate_password_strength(data.password)
        if db.scalar(select(User).where(User.username == data.username.strip())):
            raise HTTPException(409, "Bu login band")
        username = data.username.strip()
        pwd_hash = hash_password(data.password)
    else:
        username = data.username.strip() if (data.username and data.username.strip()) else f"worker_{uuid.uuid4().hex[:8]}"
        pwd_hash = "NO_LOGIN"

    u = User(
        username=username,
        full_name=data.full_name,
        role=data.role,
        salary=data.salary,
        salary_type=data.salary_type,
        can_login=data.can_login,
        password_hash=pwd_hash,
    )
    db.add(u)
    db.flush()
    log_audit(db, action="user_create", actor=admin, target=f"{u.username} ({u.role})", ip=get_client_ip(request))
    db.commit()
    return u


@router.patch("/{user_id}", response_model=UserOut)
def update_user(user_id: int, data: UserUpdate, request: Request, db: Session = Depends(get_db),
                admin: User = Depends(require_roles(roles.ADMIN))):
    u = db.get(User, user_id)
    if u is None:
        raise HTTPException(404, "Foydalanuvchi topilmadi")
    if u.id == admin.id and (data.is_active is False or (data.role and data.role != roles.ADMIN)):
        raise HTTPException(400, "O'zingizni o'chira yoki rolingizni pasaytira olmaysiz")
    revoke_session = False
    if data.full_name is not None:
        u.full_name = data.full_name
    if data.username is not None and data.username.strip() and data.username.strip() != u.username:
        new_username = data.username.strip()
        if len(new_username) < 3:
            raise HTTPException(400, "Login kamida 3 ta belgidan iborat bo'lishi kerak")
        if new_username.lower() == "master" and u.role != roles.MASTER:
            raise HTTPException(400, "Bu login tizim uchun band qilingan")
        if db.scalar(select(User).where(User.username == new_username, User.id != u.id)):
            raise HTTPException(409, "Bu login boshqa xodimda band")
        u.username = new_username
    if data.role is not None:
        if data.role == roles.FOREMAN and u.role != roles.FOREMAN:
            existing = db.scalar(select(User).where(User.role == roles.FOREMAN, User.is_active == True, User.id != u.id))
            if existing:
                raise HTTPException(400, "Tizimda faqat 1 ta Ish boshqaruvchi akkaunti bo'lishi mumkin!")
        if data.role != u.role:
            revoke_session = True
        u.role = data.role
    if data.can_login is not None:
        if data.can_login is False and u.can_login:
            revoke_session = True
        u.can_login = data.can_login
    if data.salary is not None:
        u.salary = data.salary
    if data.salary_type is not None:
        u.salary_type = data.salary_type
    if data.is_active is not None:
        if data.is_active is False and u.is_active:
            revoke_session = True
        u.is_active = data.is_active
    if data.is_on_shift is not None:
        u.is_on_shift = data.is_on_shift
    if data.password:
        _validate_password_strength(data.password)
        u.password_hash = hash_password(data.password)
        revoke_session = True
    if revoke_session:
        u.token_version = int(getattr(u, "token_version", 1) or 1) + 1
    log_audit(
        db,
        action="user_update",
        actor=admin,
        target=u.username,
        ip=get_client_ip(request),
        details="session_revoked" if revoke_session else None,
    )
    db.commit()
    return u


@router.patch("/{user_id}/shift", response_model=UserOut)
def toggle_user_shift(
    user_id: int,
    data: UserShiftUpdate | None = None,
    on_shift: bool | None = None,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    u = db.get(User, user_id)
    if u is None:
        raise HTTPException(404, "Foydalanuvchi topilmadi")
    if current_user.role != roles.ADMIN and current_user.id != user_id:
        raise HTTPException(403, "O'zingizdan boshqa xodim smenasini o'zgartira olmaysiz")

    val = on_shift
    if data is not None and data.is_on_shift is not None:
        val = data.is_on_shift
    if val is None:
        val = not u.is_on_shift

    u.is_on_shift = val
    db.commit()
    db.refresh(u)
    return u


@router.delete("/{user_id}")
def delete_user(
    user_id: int,
    request: Request,
    db: Session = Depends(get_db),
    admin: User = Depends(require_roles(roles.ADMIN)),
):
    """Xodimni arxivga o'tkazish (dasturga kirishi taqiqlanadi, kim va qachon o'chirgani saqlanadi)."""
    if user_id == admin.id:
        raise HTTPException(400, "O'zingizni o'chira olmaysiz")
    u = db.get(User, user_id)
    if u is None:
        raise HTTPException(404, "Foydalanuvchi topilmadi")

    from ..models import get_server_now
    u.is_archived = True
    u.is_active = False
    u.can_login = False
    u.is_on_shift = False
    u.token_version = int(getattr(u, "token_version", 1) or 1) + 1
    u.archived_at = get_server_now()
    u.archived_by_name = admin.full_name or admin.username
    log_audit(db, action="user_archive", actor=admin, target=u.username, ip=get_client_ip(request))
    db.commit()
    return {"status": "ok", "message": f"{u.full_name} ({u.username}) arxivga o'tkazildi"}


@router.post("/{user_id}/restore", response_model=UserOut)
def restore_user(
    user_id: int,
    request: Request,
    db: Session = Depends(get_db),
    admin: User = Depends(require_roles(roles.ADMIN)),
):
    """Arxivlangan xodimni qayta tiklash."""
    u = db.get(User, user_id)
    if u is None:
        raise HTTPException(404, "Foydalanuvchi topilmadi")
    u.is_archived = False
    u.is_active = True
    u.can_login = True
    u.archived_at = None
    u.archived_by_name = None
    log_audit(db, action="user_restore", actor=admin, target=u.username, ip=get_client_ip(request))
    db.commit()
    return u


@router.delete("/{user_id}/permanent")
def permanently_delete_user(
    user_id: int,
    request: Request,
    db: Session = Depends(get_db),
    admin: User = Depends(require_roles(roles.ADMIN)),
):
    """Foydalanuvchini bazadan butunlay o'chirish."""
    if user_id == admin.id:
        raise HTTPException(400, "O'zingizni o'chira olmaysiz")
    u = db.get(User, user_id)
    if u is None:
        raise HTTPException(404, "Foydalanuvchi topilmadi")

    from ..models import Attendance, StockMovement, Delivery
    target_name = u.username
    db.query(Attendance).filter(Attendance.user_id == user_id).delete(synchronize_session=False)
    db.query(StockMovement).filter(StockMovement.created_by == user_id).update({StockMovement.created_by: None}, synchronize_session=False)
    db.query(Delivery).filter(Delivery.driver_id == user_id).update({Delivery.driver_id: None}, synchronize_session=False)

    db.delete(u)
    log_audit(db, action="user_delete_permanent", actor=admin, target=target_name, ip=get_client_ip(request))
    db.commit()
    return {"status": "ok", "message": f"{u.full_name} butunlay o'chirildi"}
