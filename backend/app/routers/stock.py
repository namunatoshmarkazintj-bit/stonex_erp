from datetime import datetime
from decimal import Decimal

from fastapi import APIRouter, Body, Depends, HTTPException
from sqlalchemy import select
from sqlalchemy.orm import Session, selectinload

from .. import models as m
from .. import roles
from ..database import get_db
from ..deps import get_current_user, require_roles
from ..schemas import (AdjustIn, MovementOut, PurchaseIn, PurchasePaymentOut, PurchasePayIn,
                       PurchaseUpdateIn)
from ..services.sales import to_base_qty
from ..services.stock import add_movement, get_stock
from ..services.price_log import log_changes, snapshot
from ..units import q2, q3

router = APIRouter(prefix="/stock", tags=["stock"])
_admin = require_roles(roles.ADMIN)
_stock_access = require_roles(roles.ADMIN, roles.FOREMAN)


PAID_MARK = "[To‘landi:"  # eski usulda to'langan qarz belgisi (izohda)
_SUPPLIER_PREFIX = "Yetkazib beruvchi:"


def _legacy_payment(note: str | None) -> tuple[str, bool]:
    """To'lov ustunlari bo'lmagan eski xarid: to'lov turi izohdan aniqlanadi -> (turi, to'liq to'langanmi)."""
    text_ = note or ""
    if "Qarz" in text_ or "Nasiya" in text_:
        return "debt", PAID_MARK in text_
    if "Bank" in text_:
        return "bank", True
    if "karta" in text_.lower():
        return "card", True
    return "cash", True


def _legacy_supplier(note: str | None) -> str | None:
    for part in (note or "").split(" • "):
        if part.startswith(_SUPPLIER_PREFIX):
            return part[len(_SUPPLIER_PREFIX):].strip() or None
    return None


def _purchase_view(mv: m.StockMovement):
    """(tannarx, jami, to'lov turi, to'langan, qarz) — eski yozuvlar uchun izohdan hisoblanadi."""
    unit_cost = mv.unit_cost
    if unit_cost is None and mv.product is not None:
        unit_cost = mv.product.cost_price
    total = q2(abs(mv.qty_delta) * unit_cost) if unit_cost is not None else None
    method, paid = mv.payment_method, mv.paid_amount
    if method is None:
        method, full = _legacy_payment(mv.note)
        paid = total if full else Decimal(0)
    if paid is None:
        paid = Decimal(0) if method == "debt" else total
    debt = max(total - paid, Decimal(0)) if (total is not None and paid is not None) else None
    return unit_cost, total, method, paid, debt


def _materialize(mv: m.StockMovement) -> None:
    """Eski xaridning to'lov ma'lumotini ustunlarga ko'chiradi (tahrirlash/to'lashdan oldin)."""
    if mv.payment_method is not None:
        return
    unit_cost, total, method, paid, _ = _purchase_view(mv)
    mv.unit_cost = q2(unit_cost) if unit_cost is not None else Decimal(0)
    mv.payment_method = method
    mv.paid_amount = q2(paid) if paid is not None else Decimal(0)
    if mv.supplier is None:
        mv.supplier = _legacy_supplier(mv.note)
    # Izohda faqat erkin matn qoladi
    rest = [p for p in (mv.note or "").split(" • ")
            if p and not p.startswith(_SUPPLIER_PREFIX) and not p.startswith("To‘lov:")]
    cleaned = " • ".join(rest).split(" " + PAID_MARK)[0].strip()
    mv.note = cleaned or None


def _mv_to_out(mv: m.StockMovement) -> MovementOut:
    out = MovementOut(
        id=mv.id,
        product_id=mv.product_id,
        product_name=mv.product.name if mv.product else None,
        qty_delta=mv.qty_delta,
        kind=mv.kind,
        ref_type=mv.ref_type,
        ref_id=mv.ref_id,
        note=mv.note,
        created_by_name=mv.user.full_name if mv.user else None,
        created_at=mv.created_at,
    )
    if mv.kind == m.MV_PURCHASE:
        unit_cost, total, method, paid, debt = _purchase_view(mv)
        out.unit_cost = unit_cost
        out.total_cost = total
        out.payment_method = method
        out.paid_amount = paid
        out.debt = debt
        out.supplier = mv.supplier if mv.supplier is not None else _legacy_supplier(mv.note)
        out.due_date = mv.due_date
        out.payments = [
            PurchasePaymentOut(id=p.id, amount=p.amount, method=p.method,
                               created_by_name=p.user.full_name if p.user else None,
                               created_at=p.created_at)
            for p in mv.payments
        ]
    return out


@router.get("/audit")
def stock_audit(db: Session = Depends(get_db),
                _: m.User = Depends(require_roles(roles.ADMIN, roles.HEAD, roles.FOREMAN))):
    """Kirim-chiqim tekshiruvi (faqat o'qiydi): mahsulot qoldig'i harakatlarga, cheklar omborga mosmi,
    shubhali xaridlar, egasiz harakatlar, manfiy qoldiq."""
    from ..services.stock_audit import audit
    return audit(db)


@router.get("/movements", response_model=list[MovementOut])
def movements(product_id: int | None = None, limit: int = 500, kind: str | None = None,
              db: Session = Depends(get_db), _: m.User = Depends(get_current_user)):
    """Ombor harakatlari (eng yangisi birinchi). kind=purchase — faqat xaridlar: ular savdo harakatlari
    orasida «oxirgi N ta» chegarasidan chiqib, Xaridlar oynasidan yo'qolib qolmasin."""
    stmt = (
        select(m.StockMovement)
        .options(selectinload(m.StockMovement.product), selectinload(m.StockMovement.user),
                 selectinload(m.StockMovement.payments).selectinload(m.PurchasePayment.user))
        .order_by(m.StockMovement.id.desc())
        .limit(min(limit, 5000 if kind else 1000))
    )
    if kind:
        stmt = stmt.where(m.StockMovement.kind == kind)
    if product_id:
        stmt = stmt.where(m.StockMovement.product_id == product_id)
    return [_mv_to_out(mv) for mv in db.scalars(stmt).all()]


@router.post("/purchase", response_model=MovementOut, status_code=201)
def purchase(data: PurchaseIn, db: Session = Depends(get_db), admin: m.User = Depends(_stock_access)):
    """Xarid kirimi. Tannarx — o'rtacha tortilgan (weighted average) usulida yangilanadi."""
    p = db.get(m.Product, data.product_id, with_for_update=True)
    if p is None or not p.is_active:
        raise HTTPException(404, "Mahsulot topilmadi")
    qty = to_base_qty(p, data.quantity, data.unit)
    old_stock = max(get_stock(db, p.id), Decimal(0))
    new_stock = old_stock + qty
    unit_cost = q2(data.unit_cost)
    total = q2(qty * unit_cost)
    paid = None
    if data.payment_method is not None:
        if data.paid_amount is not None:
            paid = q2(data.paid_amount)
        else:
            paid = Decimal(0) if data.payment_method == "debt" else total
        if paid > total:
            raise HTTPException(400, "To'langan summa xarid summasidan katta bo'lmasligi kerak")
    _before = snapshot(p)
    p.cost_price = q2((old_stock * p.cost_price + qty * data.unit_cost) / new_stock)
    log_changes(db, p, _before, admin, "purchase")
    mv = add_movement(db, product_id=p.id, qty_delta=qty, kind=m.MV_PURCHASE, note=data.note,
                      user_id=admin.id)
    mv.unit_cost = unit_cost
    mv.supplier = (data.supplier or "").strip() or None
    mv.payment_method = data.payment_method
    mv.paid_amount = paid
    mv.due_date = data.due_date if data.payment_method == "debt" else None
    db.add(m.Notification(
        title="Omborga tovar kirimi",
        message=f"{p.name}: +{qty} {p.unit} qabul qilindi ({admin.full_name or admin.username})",
        kind="system",
        is_read=False,
    ))
    db.commit()
    db.refresh(mv)
    return _mv_to_out(mv)


@router.post("/adjust", response_model=MovementOut, status_code=201)
def adjust(data: AdjustIn, db: Session = Depends(get_db), admin: m.User = Depends(_stock_access)):
    p = db.get(m.Product, data.product_id, with_for_update=True)
    if p is None:
        raise HTTPException(404, "Mahsulot topilmadi")
    if data.delta == 0:
        raise HTTPException(400, "O'zgarish 0 bo'lmasligi kerak")
    if get_stock(db, p.id) + data.delta < 0:
        raise HTTPException(400, "Qoldiq manfiy bo'lib qoladi")
    mv = add_movement(db, product_id=p.id, qty_delta=data.delta, kind=m.MV_ADJUST,
                      note=data.note, user_id=admin.id)
    sign = "+" if data.delta > 0 else ""
    db.add(m.Notification(
        title="Ombor qoldig‘i tuzatildi",
        message=f"{p.name}: {sign}{data.delta} {p.unit} ({admin.full_name or admin.username})",
        kind="warning",
        is_read=False,
    ))
    db.commit()
    db.refresh(mv)
    return _mv_to_out(mv)


def _remove_movements(db: Session, mvs) -> None:
    """Harakatlarni o'chiradi va products.stock ni moslaydi. Qoldiq manfiy bo'lsa hech narsa o'chirilmaydi."""
    totals: dict[int, Decimal] = {}
    # O'chirilayotgan xaridlar qiymati: o'rtacha tannarx xaridgacha bo'lgan holatga qaytariladi
    values: dict[int, Decimal] = {}
    for mv in mvs:
        totals[mv.product_id] = totals.get(mv.product_id, Decimal(0)) + mv.qty_delta
        if mv.kind == m.MV_PURCHASE and mv.unit_cost is not None:
            values[mv.product_id] = values.get(mv.product_id, Decimal(0)) + mv.qty_delta * mv.unit_cost
    short = []
    for pid, total in sorted(totals.items()):
        # Qulf olingandan keyingi eng so'nggi qoldiqni o'qiymiz
        p = db.get(m.Product, pid, with_for_update=True, populate_existing=True)
        if p is None:
            continue
        old_stock = p.stock or Decimal(0)
        new_stock = old_stock - total
        if new_stock < 0 and total > 0:
            short.append(f"{p.name} (qoldiq {p.stock}, kirim {total})")
        else:
            if pid in values and new_stock > 0:
                value = old_stock * (p.cost_price or Decimal(0)) - values[pid]
                if value >= 0:
                    p.cost_price = q2(value / new_stock)
            p.stock = new_stock
    if short:
        db.rollback()
        raise HTTPException(
            400, "O'chirib bo'lmaydi, tovarning bir qismi ishlatilgan: " + ", ".join(short[:5]))
    for mv in mvs:
        db.delete(mv)


@router.post("/clean-purchases")
def clean_all_purchases(
    db: Session = Depends(get_db),
    admin: m.User = Depends(_stock_access),
):
    """Barcha xarid (purchase) yozuvlarini o'chirish; kirim qilingan miqdor qoldiqdan ayiriladi."""
    mvs = db.scalars(select(m.StockMovement).options(selectinload(m.StockMovement.product))
                     .where(m.StockMovement.kind == m.MV_PURCHASE)).all()
    summary = _purchase_summary(mvs)
    _remove_movements(db, mvs)
    # Iz qoladi: kim, qachon, qaysi xaridlarni o'chirgani
    db.add(m.Notification(
        title="Barcha xaridlar o‘chirildi",
        message=f"{admin.full_name or admin.username} barcha {len(mvs)} ta xarid yozuvini o‘chirdi. {summary}",
        kind="warning",
    ))
    db.commit()
    return {
        "status": "ok",
        "message": f"{len(mvs)} ta xarid yozuvi muvaffaqiyatli tozalandi.",
        "deleted_count": len(mvs),
    }


_PAY_LABELS = {"cash": "naqd", "bank": "bank", "card": "karta"}


def _get_purchase(db: Session, movement_id: int) -> m.StockMovement:
    mv = db.get(m.StockMovement, movement_id, with_for_update=True)
    if mv is None or mv.kind != m.MV_PURCHASE:
        raise HTTPException(404, "Xarid topilmadi")
    return mv


@router.post("/movements/{movement_id}/pay", response_model=MovementOut)
def pay_purchase_debt(
    movement_id: int,
    data: PurchasePayIn | None = Body(default=None),
    db: Session = Depends(get_db),
    admin: m.User = Depends(_stock_access),
):
    """Xarid qarzini to'lash (qisman ham). Summa berilmasa qolgan qarz to'liq to'lanadi.
    Qoldiq va tannarx o'zgarmaydi."""
    mv = _get_purchase(db, movement_id)
    _materialize(mv)
    _, _, _, paid, debt = _purchase_view(mv)
    if not debt or debt <= 0:
        raise HTTPException(400, "Bu xaridda to'lanmagan qarz yo'q")
    method = data.method if data else "cash"
    amount = q2(data.amount) if (data and data.amount is not None) else debt
    if amount > debt:
        raise HTTPException(400, f"To'lov qarzdan katta bo'lmasligi kerak (qarz: {debt})")
    mv.paid_amount = q2((paid or Decimal(0)) + amount)
    db.add(m.PurchasePayment(movement_id=mv.id, amount=amount, method=method, created_by=admin.id))
    who = admin.full_name or admin.username
    left = debt - amount
    product_name = mv.product.name if mv.product else f"#{mv.product_id}"
    db.add(m.Notification(
        title="Xarid qarzi to‘landi" if left <= 0 else "Xarid qarzi qisman to‘landi",
        message=f"{product_name}: {amount} so'm ({_PAY_LABELS.get(method, method)}) to‘landi"
                + (f", qoldi {left} so'm" if left > 0 else "") + f" ({who})",
        kind="system",
        is_read=False,
    ))
    db.commit()
    db.refresh(mv)
    return _mv_to_out(mv)


@router.put("/movements/{movement_id}", response_model=MovementOut)
def update_purchase(
    movement_id: int,
    data: PurchaseUpdateIn,
    db: Session = Depends(get_db),
    admin: m.User = Depends(_stock_access),
):
    """Xaridni tahrirlash. Miqdor/narx o'zgarsa qoldiq va o'rtacha tannarx qayta hisoblanadi."""
    mv = _get_purchase(db, movement_id)
    _materialize(mv)
    fields = data.model_fields_set
    p = db.get(m.Product, mv.product_id, with_for_update=True, populate_existing=True)
    if p is None:
        raise HTTPException(404, "Mahsulot topilmadi")

    old_qty = mv.qty_delta
    old_cost = mv.unit_cost or Decimal(0)
    new_qty = q3(data.quantity) if ("quantity" in fields and data.quantity is not None) else old_qty
    new_cost = q2(data.unit_cost) if ("unit_cost" in fields and data.unit_cost is not None) else old_cost
    if new_qty != old_qty or new_cost != old_cost:
        cur = p.stock if p.stock is not None else get_stock(db, p.id)
        new_stock = cur + (new_qty - old_qty)
        if new_stock < 0:
            raise HTTPException(
                400, f"Miqdorni kamaytirib bo'lmaydi: tovarning bir qismi ishlatilgan (qoldiq {cur} {p.unit})")
        if new_stock > 0:
            value = cur * (p.cost_price or Decimal(0)) - old_qty * old_cost + new_qty * new_cost
            if value >= 0:
                _before = snapshot(p)
                p.cost_price = q2(value / new_stock)
                log_changes(db, p, _before, admin, "purchase_edit")
        p.stock = new_stock
        mv.qty_delta = new_qty
        mv.unit_cost = new_cost

    if "supplier" in fields:
        mv.supplier = (data.supplier or "").strip() or None
    if "note" in fields:
        mv.note = (data.note or "").strip() or None
    if "payment_method" in fields and data.payment_method:
        mv.payment_method = data.payment_method

    total = q2(abs(mv.qty_delta) * (mv.unit_cost or Decimal(0)))
    if mv.payment_method != "debt":
        mv.paid_amount = total
        mv.due_date = None
    else:
        if "paid_amount" in fields and data.paid_amount is not None:
            mv.paid_amount = q2(data.paid_amount)
        if "due_date" in fields:
            mv.due_date = data.due_date
        if (mv.paid_amount or Decimal(0)) > total:
            raise HTTPException(400, f"To'langan summa xarid summasidan ({total}) katta bo'lmasligi kerak")
    db.commit()
    db.refresh(mv)
    return _mv_to_out(mv)


@router.delete("/movements/{movement_id}", status_code=204)
def delete_movement(
    movement_id: int,
    db: Session = Depends(get_db),
    admin: m.User = Depends(_stock_access),
):
    """Bitta ombor harakatini (masalan, noto'g'ri kiritilgan xaridni) o'chirish."""
    mv = db.get(m.StockMovement, movement_id)
    if mv is None:
        raise HTTPException(404, "Harakat topilmadi")
    if mv.ref_type == "sale" or mv.kind in (m.MV_SALE, m.MV_RETURN):
        # Chek harakati chekdan alohida o'chsa, ombor chek bilan mos kelmay qoladi
        raise HTTPException(400, "Chekka tegishli harakatni o'chirib bo'lmaydi: chekni bekor qiling yoki qaytarish qiling")
    title = "Xarid o‘chirildi" if mv.kind == m.MV_PURCHASE else "Ombor harakati o‘chirildi"
    summary = _purchase_summary([mv])
    _remove_movements(db, [mv])
    db.add(m.Notification(
        title=title,
        message=f"{admin.full_name or admin.username} o‘chirdi: {summary}",
        kind="warning",
    ))
    db.commit()
    return None


def _purchase_summary(mvs) -> str:
    """«Krea 044 — 100 m2 (25.12.2026); ...» — bildirishnoma uchun qisqa ro'yxat."""
    parts = []
    for mv in mvs[:10]:
        name = mv.product.name if mv.product else f"#{mv.product_id}"
        unit = mv.product.unit if mv.product else ""
        when = mv.created_at.strftime("%d.%m.%Y") if mv.created_at else ""
        sup = f", {mv.supplier}" if getattr(mv, "supplier", None) else ""
        parts.append(f"{name} — {mv.qty_delta.normalize():f} {unit} ({when}{sup})")
    more = f" va yana {len(mvs) - 10} ta" if len(mvs) > 10 else ""
    return "; ".join(parts) + more + "." if parts else "yozuv yo‘q."
