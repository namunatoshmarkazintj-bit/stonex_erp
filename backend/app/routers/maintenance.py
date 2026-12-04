"""Bir martalik ma'lumot tuzatishlari (faqat admin)."""
from decimal import Decimal

from fastapi import APIRouter, Depends
from sqlalchemy import select
from sqlalchemy.orm import Session, selectinload

from .. import models as m
from .. import roles
from ..database import get_db
from ..deps import require_roles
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
