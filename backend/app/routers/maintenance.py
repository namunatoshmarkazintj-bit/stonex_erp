"""Bir martalik ma'lumot tuzatishlari (faqat admin)."""
from decimal import Decimal

from fastapi import APIRouter, Depends, HTTPException, Request
from pydantic import BaseModel
from sqlalchemy import delete, func, select
from sqlalchemy.orm import Session, selectinload

from .. import models as m
from .. import roles
from ..database import get_db
from ..deps import get_client_ip, log_audit, require_roles
from ..units import q2

router = APIRouter(prefix="/maintenance", tags=["maintenance"])
_admin = require_roles(roles.ADMIN)


@router.post("/recalc-return-costs")
def recalc_return_costs(apply: bool = False, db: Session = Depends(get_db), _: m.User = Depends(_admin)):
    """Qaytarilgan savdolarning tannarxini qolgan tovarlar bo'yicha qayta hisoblaydi.

    Eski xato: qaytarishda savdo summasi kamaygan, tannarx esa kamaymagan.
    To'g'ri tannarx = har bir qatorda (qolgan miqdor x sotilgan paytdagi tannarx).
    Faqat tannarxi ortiqcha bo'lgan savdolar o'zgaradi; qayta ishga tushirish xavfsiz.
    apply=false bo'lsa faqat ro'yxatni ko'rsatadi, hech narsa yozmaydi.
    """
    sales = db.scalars(
        select(m.Sale)
        .options(selectinload(m.Sale.items))
        .where(m.Sale.status.in_(("returned", "partially_returned")))
        .order_by(m.Sale.id)
    ).all()
    changes = []
    for s in sales:
        expected = sum((q2(it.quantity * (it.unit_cost or Decimal(0))) for it in s.items), Decimal(0))
        old = s.total_cost or Decimal(0)
        if old - expected > Decimal("0.01"):
            changes.append({
                "sale_id": s.id,
                "sana": s.created_at.strftime("%Y-%m-%d") if s.created_at else None,
                "holat": s.status,
                "eski_tannarx": str(old),
                "yangi_tannarx": str(expected),
                "farq": str(old - expected),
            })
            if apply:
                s.total_cost = expected
    if apply:
        db.commit()
    return {
        "applied": apply,
        "tekshirildi": len(sales),
        "tuzatiladi" if not apply else "tuzatildi": len(changes),
        "jami_farq": str(sum((Decimal(c["farq"]) for c in changes), Decimal(0))),
        "savdolar": changes,
    }


# ---------- To'liq tozalash: mahsulotlardan boshqa barcha savdo/moliya ma'lumotlari ----------
RESET_CONFIRM = "HAMMASINI O'CHIRISH"

# Bolalar jadvallari oldin (tashqi kalitlar buzilmasligi uchun)
_RESET_MODELS = [
    m.DeliveryItem, m.Delivery, m.DebtReminder, m.Payment, m.SaleItem, m.SaleSyncKey,
    m.PurchasePayment, m.StockMovement, m.ProductPriceLog, m.StudioDesign, m.AiMessageDraft,
    m.Sale, m.Customer, m.Expense, m.ProductionTask, m.Notification, m.AttendanceScan, m.Attendance,
]


class ResetIn(BaseModel):
    confirm: str | None = None


@router.post("/reset-all-data")
def reset_all_data(
    data: ResetIn,
    request: Request,
    db: Session = Depends(get_db),
    user: m.User = Depends(_admin),
):
    """Cheklar, to'lovlar, nasiyalar, chiqimlar, xaridlar, mijozlar, davomat, bildirishnomalarni
    o'chiradi; mahsulotlar, xodimlar, sozlamalar va audit jurnali qoladi. Sotilgan mahsulotlar
    omborga qaytadi: qoldiq = hozirgi qoldiq - (savdo + qaytarish harakatlari), u yangi
    boshlang'ich qoldiq bo'lib yoziladi. confirm berilmasa faqat nima o'chishini ko'rsatadi."""
    counts = {mdl.__tablename__: db.scalar(select(func.count()).select_from(mdl)) or 0 for mdl in _RESET_MODELS}
    sold = dict(db.execute(
        select(m.StockMovement.product_id, func.coalesce(func.sum(m.StockMovement.qty_delta), 0))
        .where(m.StockMovement.kind.in_([m.MV_SALE, m.MV_RETURN]))
        .group_by(m.StockMovement.product_id)
    ).all())
    products = db.scalars(select(m.Product)).all()
    new_stock = {p.id: q2(Decimal(p.stock or 0) - Decimal(sold.get(p.id, 0) or 0)) for p in products}
    changed = sum(1 for p in products if new_stock[p.id] != q2(Decimal(p.stock or 0)))
    if data.confirm != RESET_CONFIRM:
        return {"dry_run": True, "confirm_text": RESET_CONFIRM, "will_delete": counts,
                "products_kept": len(products), "stock_returned_products": changed}

    for mdl in _RESET_MODELS:
        db.execute(delete(mdl))
    for p in products:
        p.stock = new_stock[p.id]
        p.reserved_qty = Decimal(0)
        if new_stock[p.id] != 0:
            db.add(m.StockMovement(product_id=p.id, qty_delta=new_stock[p.id], kind=m.MV_OPENING,
                                   note="Tozalashdan keyingi boshlang'ich qoldiq", created_by=user.id))
    log_audit(db, action="reset_all_data", actor=user, ip=get_client_ip(request),
              details=f"o'chirildi: {counts}")
    db.commit()
    return {"dry_run": False, "deleted": counts, "products_kept": len(products),
            "stock_returned_products": changed}
