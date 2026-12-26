"""Mijozga qaytarilgan pul: chek bekor qilinganda yoki mahsulot qaytarilganda kassadan chiqim.

Qaytarilgan pul moliyada `expenses` jadvaliga type="refund" bilan yoziladi. U foydani kamaytirmaydi
(savdo summasi allaqachon kamaygan), faqat kassaga tushgan pulni kamaytiradi va jurnalda ko'rinadi.
"""
import re
from datetime import datetime
from decimal import Decimal

from sqlalchemy import func, select
from sqlalchemy.orm import Session

from .. import models as m

REFUND_TYPE = "refund"
REFUND_CATEGORY = "Mijozga qaytarilgan pul"


def _marker(kind: str, sale_id: int) -> str:
    return f"[refund:{kind}:{sale_id}]"


def _method(db: Session, sale: m.Sale) -> str:
    pm = db.scalar(select(m.Payment.method).where(m.Payment.sale_id == sale.id).order_by(m.Payment.id))
    method = (pm or getattr(sale, "payment_method", None) or "cash").lower()
    return {"naqd": "cash", "karta": "card", "transfer": "bank"}.get(method, method)[:16]


def record_refund(db: Session, sale: m.Sale, amount: Decimal, kind: str, user: m.User | None,
                  text: str, when: datetime | None = None) -> m.Expense | None:
    amount = Decimal(str(amount or 0)).quantize(Decimal("0.01"))
    if amount <= 0:
        return None
    e = m.Expense(
        type=REFUND_TYPE,
        category=REFUND_CATEGORY,
        amount=amount,
        payment_method=_method(db, sale),
        note=f"{text} {_marker(kind, sale.id)}",
        created_by=user.id if user else None,
    )
    if when is not None:
        e.created_at = when
    db.add(e)
    return e


def returned_cash(db: Session, sale_id: int) -> Decimal:
    """Chekdan tovar qaytarilganda (bekor qilish emas) mijozga berilgan pul."""
    total = db.scalar(select(func.coalesce(func.sum(m.Expense.amount), 0)).where(
        m.Expense.type == REFUND_TYPE, m.Expense.note.like(f"%{_marker('return', sale_id)}%")))
    return Decimal(str(total or 0))


def remove_cancel_refunds(db: Session, sale_id: int) -> None:
    """Bekor qilish tiklanganda o'sha bekor qilishdagi qaytarilgan pul yozuvi o'chiriladi."""
    for kind in ("cancel", "backfill"):
        for e in db.scalars(select(m.Expense).where(
                m.Expense.type == REFUND_TYPE, m.Expense.note.like(f"%{_marker(kind, sale_id)}%"))).all():
            db.delete(e)


def _event_date(sale: m.Sale) -> datetime:
    found = re.findall(r"\((\d{2}\.\d{2}\.\d{4})\)", sale.note or "")
    if found:
        try:
            d = datetime.strptime(found[-1], "%d.%m.%Y")
            if sale.created_at and d.date() == sale.created_at.date():
                return sale.created_at
            return d.replace(hour=12)
        except ValueError:
            pass
    return sale.created_at or datetime.now()


def backfill_refunds(db: Session) -> int:
    """Oldin bekor qilingan / qaytarilgan cheklar uchun qaytarilgan pulni bir marta yozib qo'yadi."""
    sales = db.scalars(select(m.Sale).where(
        m.Sale.status.in_(("cancelled", "returned", "partially_returned")))).all()
    created = 0
    for sale in sales:
        exists = db.scalar(select(func.count(m.Expense.id)).where(
            m.Expense.type == REFUND_TYPE, m.Expense.note.like(f"%:{sale.id}]%")))
        if exists:
            continue
        paid_in = db.scalar(select(func.coalesce(func.sum(m.Payment.amount), 0))
                            .where(m.Payment.sale_id == sale.id)) or Decimal(0)
        # Eski bekor qilingan buyurtmalarda avans "paid" da qolib ketgan, pul esa mijozga qaytarilgan
        old_order = sale.status == "cancelled" and (sale.paid or 0) > 0
        kept = Decimal(0) if old_order else Decimal(str(sale.paid or 0))
        diff = Decimal(str(paid_in)) - kept
        if diff < Decimal("0.5"):
            continue
        label = "bekor qilingan" if sale.status == "cancelled" else "qaytarilgan"
        record_refund(db, sale, diff, "backfill", None,
                      f"Chek #{sale.id} ({label}) bo'yicha mijozga qaytarilgan pul",
                      when=_event_date(sale))
        if old_order:
            sale.paid = Decimal(0)
        created += 1
    if created:
        db.commit()
    return created
