import shutil
import uuid
from decimal import Decimal
from pathlib import Path

from fastapi import APIRouter, Depends, File, HTTPException, Request, UploadFile
from sqlalchemy import func, or_, select
from sqlalchemy.orm import Session

from .. import models as m
from .. import roles
from ..config import settings
from ..database import get_db
from ..deps import get_client_ip, log_audit, require_roles
from ..schemas import CustomerBlockIn, CustomerIn, CustomerOut
from ..security import create_file_signature

router = APIRouter(prefix="/customers", tags=["customers"])
_sellers = require_roles(roles.ADMIN, roles.HEAD, roles.CASHIER)

UPLOAD_DIR = Path(__file__).resolve().parent.parent.parent / "uploads" / "customers"
UPLOAD_DIR.mkdir(parents=True, exist_ok=True)


def _sales_stats(db: Session, customer_id: int | None = None) -> dict[int, tuple[int, Decimal, Decimal]]:
    """Mijoz bo'yicha (savdolar soni, jami xarid, to'langan) — bitta so'rovda."""
    stmt = (
        select(
            m.Sale.customer_id,
            func.count(m.Sale.id),
            func.coalesce(func.sum(m.Sale.total), 0),
            func.coalesce(func.sum(m.Sale.paid), 0),
        )
        .where(m.Sale.customer_id.is_not(None), m.Sale.status != "cancelled")
        .group_by(m.Sale.customer_id)
    )
    if customer_id is not None:
        stmt = stmt.where(m.Sale.customer_id == customer_id)
    return {cid: (count, spent, paid) for cid, count, spent, paid in db.execute(stmt)}


def _sanitize_photo_url(raw: str | None) -> str | None:
    if not raw or not raw.strip():
        return None
    val = raw.strip()
    if ".." in val or "\\" in val:
        raise HTTPException(400, "Rasm manzili noto'g'ri")
    if val.startswith("/uploads/customers/"):
        return val.split("?", 1)[0]
    if val.startswith(("http://", "https://", "data:image/")):
        return val
    raise HTTPException(400, "Qo'llab-quvvatlanmaydigan rasm manzili")


def _sign_customer_photo(photo_url: str | None) -> str | None:
    if not photo_url or not photo_url.startswith("/uploads/customers/"):
        return photo_url
    clean = photo_url.split("?", 1)[0]
    exp, sig = create_file_signature(clean, settings.secret_key, minutes=720)
    return f"{clean}?exp={exp}&sig={sig}"


def _to_out(c: m.Customer, stats: tuple[int, Decimal, Decimal] | None = None) -> CustomerOut:
    count, spent, paid = stats or (0, Decimal(0), Decimal(0))
    return CustomerOut(
        id=c.id,
        name=c.name,
        phone=c.phone,
        passport=c.passport,
        photo_url=_sign_customer_photo(c.photo_url),
        created_at=c.created_at,
        total_spent=spent,
        total_debt=spent - paid,
        sales_count=count,
        is_blocked=bool(getattr(c, "is_blocked", False)),
        blocked_reason=c.blocked_reason,
        blocked_at=c.blocked_at,
        blocked_by_name=c.blocked_by_name,
    )


@router.get("", response_model=list[CustomerOut])
def list_customers(
    q: str | None = None,
    db: Session = Depends(get_db),
    _: m.User = Depends(_sellers),
):
    query = select(m.Customer)
    if q and q.strip():
        term = f"%{q.strip().lower()}%"
        query = query.where(
            or_(
                func.lower(m.Customer.name).like(term),
                func.lower(m.Customer.phone).like(term),
                func.lower(m.Customer.passport).like(term),
            )
        )
    customers = db.scalars(query.order_by(m.Customer.name)).all()

    stats = _sales_stats(db)
    return [_to_out(c, stats.get(c.id)) for c in customers]


@router.get("/{id}", response_model=CustomerOut)
def get_customer(id: int, db: Session = Depends(get_db), _: m.User = Depends(_sellers)):
    c = db.get(m.Customer, id)
    if not c:
        raise HTTPException(404, "Mijoz topilmadi")
    return _to_out(c, _sales_stats(db, id).get(id))


@router.post("", response_model=CustomerOut, status_code=201)
def create_customer(data: CustomerIn, db: Session = Depends(get_db), _: m.User = Depends(_sellers)):
    c = m.Customer(
        name=data.name.strip(),
        phone=data.phone.strip() if data.phone else None,
        passport=data.passport.strip() if data.passport else None,
        photo_url=_sanitize_photo_url(data.photo_url),
    )
    db.add(c)
    db.commit()
    db.refresh(c)
    return _to_out(c)


@router.put("/{id}", response_model=CustomerOut)
def update_customer(id: int, data: CustomerIn, db: Session = Depends(get_db), _: m.User = Depends(_sellers)):
    c = db.get(m.Customer, id)
    if not c:
        raise HTTPException(404, "Mijoz topilmadi")
    c.name = data.name.strip()
    c.phone = data.phone.strip() if data.phone else None
    c.passport = data.passport.strip() if data.passport else None
    if data.photo_url is not None:
        c.photo_url = _sanitize_photo_url(data.photo_url)
    db.commit()
    db.refresh(c)
    return _to_out(c, _sales_stats(db, id).get(id))


_admins = require_roles(roles.ADMIN)


@router.post("/{id}/block", response_model=CustomerOut)
def block_customer(
    id: int,
    data: CustomerBlockIn,
    request: Request,
    db: Session = Depends(get_db),
    user: m.User = Depends(_admins),
):
    """Mijozni bloklash: unga savdo va buyurtma qilib bo'lmaydi (faqat admin)."""
    c = db.get(m.Customer, id)
    if not c:
        raise HTTPException(404, "Mijoz topilmadi")
    c.is_blocked = True
    c.blocked_reason = (data.reason or "").strip() or None
    c.blocked_at = m.get_server_now()
    c.blocked_by_name = user.full_name or user.username
    log_audit(db, action="customer_block", actor=user, target=c.name[:128],
              ip=get_client_ip(request), details=c.blocked_reason)
    db.commit()
    db.refresh(c)
    return _to_out(c, _sales_stats(db, id).get(id))


@router.post("/{id}/unblock", response_model=CustomerOut)
def unblock_customer(
    id: int,
    request: Request,
    db: Session = Depends(get_db),
    user: m.User = Depends(_admins),
):
    """Mijozni blokdan chiqarish (faqat admin)."""
    c = db.get(m.Customer, id)
    if not c:
        raise HTTPException(404, "Mijoz topilmadi")
    c.is_blocked = False
    c.blocked_reason = None
    c.blocked_at = None
    c.blocked_by_name = None
    log_audit(db, action="customer_unblock", actor=user, target=c.name[:128], ip=get_client_ip(request))
    db.commit()
    db.refresh(c)
    return _to_out(c, _sales_stats(db, id).get(id))


@router.post("/upload-image")
def upload_customer_image(file: UploadFile = File(...), _: m.User = Depends(_sellers)):
    data = file.file.read(5 * 1024 * 1024 + 1)
    if len(data) > 5 * 1024 * 1024:
        raise HTTPException(413, "Rasm hajmi 5 MB dan oshmasligi kerak")
    is_jpg = data.startswith(b"\xff\xd8\xff")
    is_png = data.startswith(b"\x89PNG\r\n\x1a\n")
    is_webp = len(data) >= 12 and data[:4] == b"RIFF" and data[8:12] == b"WEBP"
    if not (is_jpg or is_png or is_webp):
        raise HTTPException(400, "Faqat haqiqiy JPG, PNG yoki WEBP rasm fayllari ruxsat etiladi!")
    ext = Path(file.filename or "").suffix.lower()
    if ext not in [".jpg", ".jpeg", ".png", ".webp"]:
        ext = ".jpg"
    filename = f"cust_{uuid.uuid4().hex}{ext}"
    dest_path = UPLOAD_DIR / filename
    with dest_path.open("wb") as buffer:
        buffer.write(data)
    rel_url = f"/uploads/customers/{filename}"
    return {"image_url": _sign_customer_photo(rel_url)}


@router.delete("/{id}", status_code=204)
def delete_customer(id: int, db: Session = Depends(get_db), _: m.User = Depends(require_roles(roles.ADMIN))):
    c = db.get(m.Customer, id)
    if not c:
        raise HTTPException(404, "Mijoz topilmadi")
    if c.sales:
        raise HTTPException(400, "Xaridlari mavjud mijozni o'chirib bo'lmaydi")
    db.delete(c)
    db.commit()
