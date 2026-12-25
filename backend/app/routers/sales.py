from fastapi import APIRouter, Body, Depends, HTTPException
from pydantic import BaseModel, Field
from sqlalchemy import func, select
from sqlalchemy.orm import Session, selectinload

from .. import models as m
from .. import roles
from ..database import get_db
from ..deps import require_roles
from ..schemas import PaymentIn, SaleIn, SaleOut, SaleReturnIn, SaleFulfillIn
from ..services import sales as svc

router = APIRouter(prefix="/sales", tags=["sales"])
_sellers = require_roles(roles.ADMIN, roles.HEAD, roles.CASHIER, roles.DRIVER, roles.FOREMAN)


def to_out(s: m.Sale, reminders: tuple[int, object] | None = None) -> SaleOut:
    cashier_name = s.cashier.full_name if (hasattr(s, 'cashier') and s.cashier) else f"Kassir #{s.cashier_id}"
    method = s.payments[0].method if (hasattr(s, 'payments') and s.payments) else "cash"
    return SaleOut(
        id=s.id,
        customer=s.customer,
        cashier_id=s.cashier_id,
        cashier_name=cashier_name,
        total=s.total,
        paid=s.paid,
        debt=s.debt,
        currency_rate=getattr(s, 'currency_rate', None),
        paid_uzs=getattr(s, 'paid_uzs', None),
        paid_usd=getattr(s, 'paid_usd', None),
        status=getattr(s, 'status', 'completed') or 'completed',
        note=getattr(s, 'note', None),
        received_by_name=getattr(s, 'received_by_name', None),
        received_by_phone=getattr(s, 'received_by_phone', None),
        delivery_type=getattr(s, 'delivery_type', None),
        receiver_doc_or_car=getattr(s, 'receiver_doc_or_car', None),
        fulfilled_by_name=getattr(s, 'fulfilled_by_name', None),
        fulfilled_at=getattr(s, 'fulfilled_at', None),
        created_at=s.created_at,
        items=s.items,
        payment_method=method,
        reminder_count=reminders[0] if reminders else 0,
        last_reminder_at=reminders[1] if reminders else None,
    )


def _reminder_stats(db: Session, sale_ids: list[int]) -> dict[int, tuple[int, object]]:
    """{chek: (yuborilgan eslatmalar soni, oxirgisi)} — faqat status=sent (ketmay qolganlari hisoblanmaydi)."""
    if not sale_ids:
        return {}
    rows = db.execute(
        select(m.DebtReminder.sale_id, func.count(m.DebtReminder.id), func.max(m.DebtReminder.created_at))
        .where(m.DebtReminder.sale_id.in_(sale_ids), m.DebtReminder.status == "sent")
        .group_by(m.DebtReminder.sale_id)).all()
    return {sid: (n, last) for sid, n, last in rows}


class ReminderIn(BaseModel):
    sale_ids: list[int] = Field(min_length=1, max_length=200)
    sent: bool = True  # False — SMS ketmay qoldi: yoziladi, lekin hisoblanmaydi
    channel: str = Field(default="sms", pattern="^(sms|copy)$")


@router.post("", response_model=SaleOut, status_code=201)
def create(data: SaleIn, db: Session = Depends(get_db), user: m.User = Depends(_sellers)):
    return to_out(svc.create_sale(db, user, data))


@router.get("", response_model=list[SaleOut])
def list_sales(limit: int = 200, status: str | None = None, customer_id: int | None = None, db: Session = Depends(get_db), user: m.User = Depends(_sellers)):
    stmt = (
        select(m.Sale)
        .options(
            selectinload(m.Sale.items),
            selectinload(m.Sale.customer),
            selectinload(m.Sale.cashier),
            selectinload(m.Sale.payments),
        )
        .order_by(m.Sale.id.desc())
        .limit(min(limit, 500))
    )
    if status is not None:
        stmt = stmt.where(m.Sale.status == status)
    if customer_id is not None:
        stmt = stmt.where(m.Sale.customer_id == customer_id)
    # Kassir ham hamma cheklarni ko'radi (admin va boshqa xodimlarnikini ham), aks holda
    # ro'yxatda raqamlar «yo'qolgandek» ko'rinadi; har chekda sotuvchi nomi yoziladi
    return [to_out(s) for s in db.scalars(stmt).all()]


@router.get("/debts", response_model=list[SaleOut])
def debts(db: Session = Depends(get_db), _: m.User = Depends(_sellers)):
    stmt = (
        select(m.Sale)
        .options(
            selectinload(m.Sale.items),
            selectinload(m.Sale.customer),
            selectinload(m.Sale.cashier),
            selectinload(m.Sale.payments),
        )
        .where(m.Sale.paid < m.Sale.total, m.Sale.status != "cancelled")
        .order_by(m.Sale.id)
    )
    sales = db.scalars(stmt).all()
    stats = _reminder_stats(db, [s.id for s in sales])
    return [to_out(s, stats.get(s.id)) for s in sales]


@router.post("/reminders")
def record_reminders(data: ReminderIn, db: Session = Depends(get_db), user: m.User = Depends(_sellers)):
    """Qarz eslatmasi yuborildi (yoki ketmay qoldi). Mijozning bir nechta chekiga birdan yozish mumkin."""
    ids = sorted(set(data.sale_ids))
    found = set(db.scalars(select(m.Sale.id).where(m.Sale.id.in_(ids))).all())
    missing = [i for i in ids if i not in found]
    if missing:
        raise HTTPException(404, f"Chek topilmadi: {missing[:5]}")
    for sid in ids:
        db.add(m.DebtReminder(sale_id=sid, channel=data.channel, status="sent" if data.sent else "failed",
                              created_by=user.id))
    db.commit()
    stats = _reminder_stats(db, ids)
    return [{"sale_id": i, "reminder_count": stats.get(i, (0, None))[0],
             "last_reminder_at": stats.get(i, (0, None))[1]} for i in ids]


@router.get("/inspect-recent-sales")
def inspect_recent_sales(
    db: Session = Depends(get_db),
    _: m.User = Depends(require_roles(roles.ADMIN, roles.MASTER)),
):
    """Oxirgi savdolarni, ularning mahsulotlarini va ombor harakatlarini ko'rish."""
    from sqlalchemy import text
    try:
        sales_rows = db.execute(text("""
            SELECT id, created_at, status, total, paid
            FROM sales
            ORDER BY id DESC
            LIMIT 15;
        """)).mappings().all()

        items_rows = db.execute(text("""
            SELECT si.id, si.sale_id, si.product_id, si.product_name, si.quantity, si.line_total
            FROM sale_items si
            ORDER BY si.id DESC
            LIMIT 30;
        """)).mappings().all()

        movements = db.execute(text("""
            SELECT sm.id, sm.product_id, sm.qty_delta, sm.kind, sm.ref_type, sm.ref_id, sm.created_at
            FROM stock_movements sm
            ORDER BY sm.id DESC
            LIMIT 25;
        """)).mappings().all()

        return {
            "status": "ok",
            "sales": [dict(r) for r in sales_rows],
            "items": [dict(r) for r in items_rows],
            "movements": [dict(r) for r in movements],
        }
    except Exception:
        raise HTTPException(500, "Savdolarni tekshirishda ichki xatolik yuz berdi")


@router.get("/{sale_id}", response_model=SaleOut)
def get_sale(sale_id: int, db: Session = Depends(get_db), user: m.User = Depends(_sellers)):
    stmt = (
        select(m.Sale)
        .options(
            selectinload(m.Sale.items),
            selectinload(m.Sale.customer),
            selectinload(m.Sale.cashier),
            selectinload(m.Sale.payments),
        )
        .where(m.Sale.id == sale_id)
    )
    s = db.scalar(stmt)
    if s is None or (user.role != roles.ADMIN and s.cashier_id != user.id):
        raise HTTPException(404, "Savdo topilmadi")
    return to_out(s)


@router.post("/{sale_id}/payments", response_model=SaleOut)
def pay(sale_id: int, data: PaymentIn, db: Session = Depends(get_db),
        user: m.User = Depends(_sellers)):
    return to_out(svc.add_payment(db, user, sale_id, data.amount, data.method))



@router.post("/{sale_id}/fulfill", response_model=SaleOut)
def fulfill(sale_id: int, data: SaleFulfillIn | None = None, db: Session = Depends(get_db), user: m.User = Depends(_sellers)):
    return to_out(svc.fulfill_order(db, user, sale_id, data))


class SaleCancelIn(BaseModel):
    reason: str = Field(default="", max_length=200)


@router.post("/{sale_id}/cancel", response_model=SaleOut)
def cancel(sale_id: int, data: SaleCancelIn | None = Body(default=None), db: Session = Depends(get_db),
           user: m.User = Depends(require_roles(roles.ADMIN, roles.CASHIER))):
    """Chek yoki buyurtmani bekor qilish. Sabab (izoh) majburiy."""
    reason = (data.reason if data else "").strip()
    if len(reason) < 3:
        raise HTTPException(400, "Bekor qilish sababini yozing (kamida 3 ta belgi)")
    return to_out(svc.cancel_order(db, user, sale_id, reason=reason))


@router.post("/{sale_id}/restore", response_model=SaleOut)
def restore(sale_id: int, db: Session = Depends(get_db), user: m.User = Depends(require_roles(roles.ADMIN))):
    """Xato bekor qilingan chek yoki buyurtmani tiklash (faqat admin)."""
    return to_out(svc.restore_cancelled(db, user, sale_id))


@router.post("/{sale_id}/return", response_model=SaleOut)
def return_sale(sale_id: int, data: SaleReturnIn, db: Session = Depends(get_db),
                user: m.User = Depends(require_roles(roles.ADMIN, roles.CASHIER))):
    return to_out(svc.process_return(db, user, sale_id, data.items, data.reason, force=data.force))
