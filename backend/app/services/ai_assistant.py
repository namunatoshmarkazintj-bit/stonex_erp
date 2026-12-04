"""AI yordamchi (Claude): kompaniya ma'lumotlari bo'yicha hisobot va tahlil.

Claude bazaga to'g'ridan-to'g'ri ulanmaydi. U faqat shu fayldagi O'QISH vositalarini
(tools) chaqira oladi — hech narsa yozmaydi, o'chirmaydi, o'zgartirmaydi.
"""
from __future__ import annotations

import json
import os
from datetime import date, datetime, time, timedelta
from decimal import Decimal
from typing import Any, Callable

from sqlalchemy import func, select
from sqlalchemy.orm import Session

from .. import models as m

MODEL = os.getenv("AI_MODEL", "claude-opus-5-5")
EFFORT = os.getenv("AI_EFFORT", "medium")  # low | medium | high
MAX_TOOL_ROUNDS = 12
MAX_ROWS = 200

SYSTEM_PROMPT = """Siz "NTM ERP" (Namuna Tosh Markazi) tizimining ichki tahlilchi yordamchisisiz.
Kompaniya tabiiy tosh, granit, marmar, kafel sotadi, tosh kesish/ishlab chiqarish va yetkazib berish bilan shug'ullanadi.

Qoidalar:
- Doim o'zbek tilida (lotin yozuvida) javob bering.
- Raqamlarni faqat vositalardan (tools) olingan ma'lumotlarga asoslang. Taxmin qilmang, raqam o'ylab topmang.
  Ma'lumot yetarli bo'lmasa, buni ochiq ayting.
- Pul summalari so'mda (UZS). Katta sonlarni bo'shliq bilan ajrating: 12 500 000 so'm.
- Hisobotlarni qisqa sarlavhalar, ro'yxatlar va kerak bo'lsa markdown jadval bilan bering.
- Oxirida 1-3 ta amaliy xulosa yoki tavsiya bering (masalan: qaysi mahsulot tugayapti, kim ko'p qarzdor).
- "Bu oy", "o'tgan hafta" kabi davrlarni bugungi sanaga nisbatan hisoblang.
- Siz faqat ma'lumotni o'qiy olasiz; savdo qilish, o'chirish yoki o'zgartirish so'ralsa, buni ERP ekranlarida qilish kerakligini ayting.
"""


# ───────────────────────── yordamchi funksiyalar ─────────────────────────

def _num(v: Any) -> float:
    if v is None:
        return 0.0
    return round(float(v), 2)


def _parse_date(s: str | None) -> date | None:
    if not s:
        return None
    try:
        return date.fromisoformat(s[:10])
    except ValueError:
        return None


def _range(col, date_from: str | None, date_to: str | None) -> list:
    conds = []
    df, dt = _parse_date(date_from), _parse_date(date_to)
    if df:
        conds.append(col >= datetime.combine(df, time.min))
    if dt:
        conds.append(col <= datetime.combine(dt, time.max))
    return conds


def _not_cancelled():
    return m.Sale.status != "cancelled"


def _is_service(p: m.Product) -> bool:
    return bool(p.category and p.category.lower() == "xizmat")


# ───────────────────────── vositalar (faqat o'qish) ─────────────────────────

def finance_summary(db: Session, date_from: str | None, date_to: str | None) -> dict:
    """Moliya ekranidagi xulosa bilan bir xil hisob."""
    rng = lambda col: _range(col, date_from, date_to)  # noqa: E731
    s = lambda col, *c: _num(db.scalar(select(func.coalesce(func.sum(col), 0)).where(*c)))  # noqa: E731

    revenue = s(m.Sale.total, _not_cancelled(), *rng(m.Sale.created_at))
    cogs = s(m.Sale.total_cost, _not_cancelled(), *rng(m.Sale.created_at))
    cash = s(m.Payment.amount, *rng(m.Payment.created_at))
    expenses = s(m.Expense.amount, m.Expense.type == "expense", *rng(m.Expense.created_at))
    other_income = s(m.Expense.amount, m.Expense.type == "income", *rng(m.Expense.created_at))
    receivables = s(m.Sale.total - m.Sale.paid, _not_cancelled())
    sales_count = db.scalar(
        select(func.count(m.Sale.id)).where(_not_cancelled(), *rng(m.Sale.created_at))
    ) or 0

    from .stock import stock_map
    stocks = stock_map(db)
    stock_value = stock_cost = 0.0
    for p in db.scalars(select(m.Product).where(m.Product.is_active.is_(True))):
        if _is_service(p):
            continue
        qty = float(stocks.get(p.id, 0) or 0)
        if qty > 0:
            stock_value += float(p.price or 0) * qty
            stock_cost += float(p.cost_price or 0) * qty

    gross = revenue - cogs
    return {
        "davr": {"dan": date_from, "gacha": date_to},
        "savdolar_soni": sales_count,
        "tushum_savdo_summasi": revenue,
        "kassaga_tushgan_pul": cash,
        "tannarx": cogs,
        "yalpi_foyda": round(gross, 2),
        "xarajatlar": expenses,
        "boshqa_kirimlar": other_income,
        "sof_foyda": round(gross - expenses, 2),
        "mijozlar_umumiy_qarzi_hozir": receivables,
        "ombor_qiymati_sotuv_narxida": round(stock_value, 2),
        "ombor_qiymati_tannarxda": round(stock_cost, 2),
    }


def sales_trend(db: Session, date_from: str | None, date_to: str | None, group_by: str) -> dict:
    rows = db.execute(
        select(m.Sale.created_at, m.Sale.total, m.Sale.total_cost, m.Sale.paid)
        .where(_not_cancelled(), *_range(m.Sale.created_at, date_from, date_to))
    ).all()
    buckets: dict[str, dict] = {}
    for created, total, cost, paid in rows:
        key = created.strftime("%Y-%m") if group_by == "month" else created.strftime("%Y-%m-%d")
        b = buckets.setdefault(key, {"davr": key, "savdolar_soni": 0, "tushum": 0.0, "foyda": 0.0, "tolangan": 0.0})
        b["savdolar_soni"] += 1
        b["tushum"] += _num(total)
        b["foyda"] += _num(total) - _num(cost)
        b["tolangan"] += _num(paid)
    out = sorted(buckets.values(), key=lambda x: x["davr"])
    for b in out:
        for k in ("tushum", "foyda", "tolangan"):
            b[k] = round(b[k], 2)
    return {"guruhlash": group_by, "qatorlar": out[-MAX_ROWS:]}


def top_products(db: Session, date_from: str | None, date_to: str | None, order_by: str, limit: int) -> dict:
    revenue = func.sum(m.SaleItem.line_total)
    qty = func.sum(m.SaleItem.quantity)
    profit = func.sum(m.SaleItem.line_total - m.SaleItem.unit_cost * m.SaleItem.quantity)
    order_col = {"quantity": qty, "profit": profit}.get(order_by, revenue)
    stmt = (
        select(m.SaleItem.product_id, m.Product.name, m.Product.sku, m.Product.category, m.Product.unit,
               qty, revenue, profit)
        .join(m.Sale, m.Sale.id == m.SaleItem.sale_id)
        .join(m.Product, m.Product.id == m.SaleItem.product_id)
        .where(_not_cancelled(), *_range(m.Sale.created_at, date_from, date_to))
        .group_by(m.SaleItem.product_id, m.Product.name, m.Product.sku, m.Product.category, m.Product.unit)
        .order_by(order_col.desc())
        .limit(max(1, min(limit, 100)))
    )
    return {
        "tartib": order_by,
        "mahsulotlar": [
            {"nomi": n, "kodi": sku, "kategoriya": cat, "birlik": unit,
             "sotilgan_miqdor": _num(q), "tushum": _num(r), "foyda": _num(pr)}
            for _, n, sku, cat, unit, q, r, pr in db.execute(stmt).all()
        ],
    }


def stock_status(db: Session, only_low: bool, category: str | None, search: str | None, limit: int) -> dict:
    from .stock import stock_map
    stocks = stock_map(db)
    stmt = select(m.Product).where(m.Product.is_active.is_(True))
    if category:
        stmt = stmt.where(func.lower(m.Product.category) == category.lower())
    if search:
        like = f"%{search.lower()}%"
        stmt = stmt.where(func.lower(m.Product.name).like(like) | func.lower(m.Product.sku).like(like))
    items = []
    low_count = 0
    for p in db.scalars(stmt.order_by(m.Product.name)):
        if _is_service(p):
            continue
        qty = float(stocks.get(p.id, 0) or 0)
        min_stock = float(p.min_stock) if p.min_stock is not None else 15.0
        is_low = qty <= min_stock
        low_count += is_low
        if only_low and not is_low:
            continue
        items.append({
            "nomi": p.name, "kodi": p.sku, "kategoriya": p.category, "birlik": p.unit,
            "qoldiq": round(qty, 3), "band_qilingan": _num(p.reserved_qty), "minimal_chegara": min_stock,
            "kam_qolgan": is_low, "sotuv_narxi": _num(p.price), "tannarx": _num(p.cost_price),
        })
    items.sort(key=lambda x: x["qoldiq"])
    return {"jami_mahsulot": len(items), "kam_qolganlar_soni": low_count,
            "mahsulotlar": items[: max(1, min(limit, MAX_ROWS))]}


def customer_debts(db: Session, limit: int) -> dict:
    debt = func.sum(m.Sale.total - m.Sale.paid)
    stmt = (
        select(m.Customer.name, m.Customer.phone, debt, func.count(m.Sale.id), func.max(m.Sale.created_at))
        .join(m.Sale, m.Sale.customer_id == m.Customer.id)
        .where(_not_cancelled())
        .group_by(m.Customer.id, m.Customer.name, m.Customer.phone)
        .having(debt > 0)
        .order_by(debt.desc())
        .limit(max(1, min(limit, 100)))
    )
    rows = db.execute(stmt).all()
    anon = _num(db.scalar(
        select(func.coalesce(func.sum(m.Sale.total - m.Sale.paid), 0))
        .where(_not_cancelled(), m.Sale.customer_id.is_(None))
    ))
    return {
        "qarzdorlar": [
            {"mijoz": n, "telefon": ph, "qarz": _num(d), "savdolar_soni": c,
             "oxirgi_savdo": last.strftime("%Y-%m-%d") if last else None}
            for n, ph, d, c, last in rows
        ],
        "mijozsiz_savdolar_qarzi": anon,
    }


def top_customers(db: Session, date_from: str | None, date_to: str | None, limit: int) -> dict:
    total = func.sum(m.Sale.total)
    stmt = (
        select(m.Customer.name, total, func.count(m.Sale.id), func.sum(m.Sale.paid))
        .join(m.Sale, m.Sale.customer_id == m.Customer.id)
        .where(_not_cancelled(), *_range(m.Sale.created_at, date_from, date_to))
        .group_by(m.Customer.id, m.Customer.name)
        .order_by(total.desc())
        .limit(max(1, min(limit, 100)))
    )
    return {"mijozlar": [
        {"mijoz": n, "xarid_summasi": _num(t), "savdolar_soni": c, "tolagan": _num(p)}
        for n, t, c, p in db.execute(stmt).all()
    ]}


def expenses_breakdown(db: Session, date_from: str | None, date_to: str | None) -> dict:
    stmt = (
        select(m.Expense.type, m.Expense.category, func.sum(m.Expense.amount), func.count(m.Expense.id))
        .where(*_range(m.Expense.created_at, date_from, date_to))
        .group_by(m.Expense.type, m.Expense.category)
        .order_by(func.sum(m.Expense.amount).desc())
    )
    return {"qatorlar": [
        {"turi": "xarajat" if t == "expense" else "kirim", "kategoriya": c, "summa": _num(s), "soni": n}
        for t, c, s, n in db.execute(stmt).all()
    ]}


def sales_by_cashier(db: Session, date_from: str | None, date_to: str | None) -> dict:
    stmt = (
        select(m.User.full_name, m.User.role, func.count(m.Sale.id), func.sum(m.Sale.total))
        .join(m.Sale, m.Sale.cashier_id == m.User.id)
        .where(_not_cancelled(), *_range(m.Sale.created_at, date_from, date_to))
        .group_by(m.User.id, m.User.full_name, m.User.role)
        .order_by(func.sum(m.Sale.total).desc())
    )
    return {"xodimlar": [
        {"xodim": n, "rol": r, "savdolar_soni": c, "tushum": _num(t)} for n, r, c, t in db.execute(stmt).all()
    ]}


def deliveries_status(db: Session, date_from: str | None, date_to: str | None) -> dict:
    stmt = (
        select(m.Delivery.status, func.count(m.Delivery.id), func.sum(m.Delivery.delivery_fee))
        .where(m.Delivery.is_deleted.is_(False), *_range(m.Delivery.created_at, date_from, date_to))
        .group_by(m.Delivery.status)
    )
    by_driver = (
        select(m.Delivery.driver_name, func.count(m.Delivery.id))
        .where(m.Delivery.is_deleted.is_(False), *_range(m.Delivery.created_at, date_from, date_to))
        .group_by(m.Delivery.driver_name)
        .order_by(func.count(m.Delivery.id).desc())
    )
    return {
        "holatlar": [{"holat": s, "soni": c, "yetkazish_haqi": _num(f)} for s, c, f in db.execute(stmt).all()],
        "haydovchilar": [{"haydovchi": n, "soni": c} for n, c in db.execute(by_driver).all()],
    }


def production_status(db: Session, date_from: str | None, date_to: str | None) -> dict:
    stmt = (
        select(m.ProductionTask.status, m.User.full_name, func.count(m.ProductionTask.id),
               func.sum(m.ProductionTask.planned_qty), func.sum(m.ProductionTask.produced_qty),
               func.sum(m.ProductionTask.waste_qty))
        .join(m.User, m.User.id == m.ProductionTask.assigned_to)
        .where(*_range(m.ProductionTask.created_at, date_from, date_to))
        .group_by(m.ProductionTask.status, m.User.full_name)
    )
    return {"vazifalar": [
        {"holat": s, "ishchi": w, "soni": c, "rejada": _num(pl), "ishlab_chiqarilgan": _num(pr), "chiqindi": _num(ws)}
        for s, w, c, pl, pr, ws in db.execute(stmt).all()
    ]}


def attendance_summary(db: Session, date_from: str | None, date_to: str | None) -> dict:
    conds = []
    if _parse_date(date_from):
        conds.append(m.Attendance.date >= date_from[:10])
    if _parse_date(date_to):
        conds.append(m.Attendance.date <= date_to[:10])
    stmt = (
        select(m.User.full_name, m.User.role, m.Attendance.status, func.count(m.Attendance.id),
               func.sum(m.Attendance.worked_hours))
        .join(m.User, m.User.id == m.Attendance.user_id)
        .where(*conds)
        .group_by(m.User.full_name, m.User.role, m.Attendance.status)
    )
    staff = db.execute(
        select(m.User.role, func.count(m.User.id))
        .where(m.User.is_archived.is_(False), m.User.role != "master")
        .group_by(m.User.role)
    ).all()
    return {
        "xodimlar_soni_rol_boyicha": {r: c for r, c in staff},
        "davomat": [
            {"xodim": n, "rol": r, "holat": s, "kunlar": c, "ishlangan_soat": _num(h)}
            for n, r, s, c, h in db.execute(stmt).all()
        ],
    }


_KIND_UZ = {
    m.MV_OPENING: "boshlang'ich kirim", m.MV_PURCHASE: "xarid (kirim)", m.MV_SALE: "sotuv",
    m.MV_PRODUCTION: "ishlab chiqarish", m.MV_RAW: "xomashyo sarfi", m.MV_WASTE: "chiqindi",
    m.MV_RETURN: "qaytarish", m.MV_ADJUST: "tuzatish",
}


def find_products(db: Session, search: str, category: str | None, sort: str | None) -> dict:
    like = f"%{search.lower()}%"
    stmt = select(m.Product).where(
        func.lower(m.Product.name).like(like) | func.lower(m.Product.sku).like(like)
        | func.lower(m.Product.qr_code).like(like)
    )
    if category:
        stmt = stmt.where(func.lower(m.Product.category).like(f"%{category.lower()}%"))
    if sort:
        stmt = stmt.where(m.Product.sort == sort)
    rows = db.scalars(stmt.order_by(m.Product.name).limit(50)).all()
    return {"mahsulotlar": [
        {"id": p.id, "nomi": p.name, "kodi": p.sku, "kategoriya": p.category, "sort": p.sort,
         "birlik": p.unit, "qoldiq": _num(p.stock), "narx": _num(p.price), "faol": p.is_active}
        for p in rows
    ]}


def product_history(db: Session, product_id: int, date_from: str | None, date_to: str | None) -> dict:
    p = db.get(m.Product, product_id)
    if p is None:
        return {"xato": f"ID={product_id} mahsulot topilmadi. Avval find_products bilan qidiring."}
    mv_rows = db.execute(
        select(m.StockMovement, m.User.full_name)
        .outerjoin(m.User, m.User.id == m.StockMovement.created_by)
        .where(m.StockMovement.product_id == product_id,
               *_range(m.StockMovement.created_at, date_from, date_to))
        .order_by(m.StockMovement.created_at, m.StockMovement.id)
        .limit(500)
    ).all()
    totals: dict[str, float] = {}
    movements = []
    for mv, who in mv_rows:
        kind = _KIND_UZ.get(mv.kind, mv.kind)
        totals[kind] = round(totals.get(kind, 0.0) + float(mv.qty_delta), 3)
        movements.append({
            "sana": mv.created_at.strftime("%Y-%m-%d %H:%M"), "turi": kind, "miqdor": float(mv.qty_delta),
            "hujjat": f"{mv.ref_type} #{mv.ref_id}" if mv.ref_type else None, "kim": who, "izoh": mv.note,
        })
    sales = db.execute(
        select(m.Sale.id, m.Sale.created_at, m.Customer.name, m.SaleItem.quantity, m.SaleItem.unit_price,
               m.SaleItem.line_total, m.Sale.status)
        .join(m.Sale, m.Sale.id == m.SaleItem.sale_id)
        .outerjoin(m.Customer, m.Customer.id == m.Sale.customer_id)
        .where(m.SaleItem.product_id == product_id, *_range(m.Sale.created_at, date_from, date_to))
        .order_by(m.Sale.created_at)
        .limit(300)
    ).all()
    return {
        "mahsulot": {"id": p.id, "nomi": p.name, "kodi": p.sku, "kategoriya": p.category, "sort": p.sort,
                     "birlik": p.unit, "hozirgi_qoldiq": _num(p.stock), "band": _num(p.reserved_qty),
                     "narx": _num(p.price), "tannarx": _num(p.cost_price)},
        "harakatlar_jami_turlar_boyicha": totals,
        "harakatlar": movements,
        "savdolar": [
            {"savdo": sid, "sana": c.strftime("%Y-%m-%d %H:%M"), "mijoz": cust, "miqdor": _num(q),
             "narx": _num(up), "summa": _num(lt), "holat": st}
            for sid, c, cust, q, up, lt, st in sales
        ],
    }


# ───────────────────────── vositalar ta'rifi ─────────────────────────

_DATE = {"type": ["string", "null"], "description": "Sana YYYY-MM-DD. null = cheklovsiz."}


def _tool(name: str, description: str, props: dict) -> dict:
    return {
        "name": name,
        "description": description,
        "strict": True,
        "input_schema": {
            "type": "object",
            "properties": props,
            "required": list(props.keys()),
            "additionalProperties": False,
        },
    }


TOOLS = [
    _tool("finance_summary",
          "Davr uchun umumiy moliyaviy xulosa: tushum, kassaga tushgan pul, tannarx, yalpi va sof foyda, "
          "xarajatlar, mijozlarning umumiy qarzi, ombor qiymati.",
          {"date_from": _DATE, "date_to": _DATE}),
    _tool("sales_trend",
          "Savdo dinamikasi: kunlik yoki oylik savdolar soni, tushum, foyda, to'langan summa.",
          {"date_from": _DATE, "date_to": _DATE,
           "group_by": {"type": "string", "enum": ["day", "month"]}}),
    _tool("top_products",
          "Davr bo'yicha eng ko'p sotilgan mahsulotlar (tushum, miqdor yoki foyda bo'yicha tartiblangan).",
          {"date_from": _DATE, "date_to": _DATE,
           "order_by": {"type": "string", "enum": ["revenue", "quantity", "profit"]},
           "limit": {"type": "integer", "description": "1-100"}}),
    _tool("stock_status",
          "Ombordagi qoldiqlar. only_low=true bo'lsa faqat minimal chegaradan kam qolganlarni qaytaradi.",
          {"only_low": {"type": "boolean"},
           "category": {"type": ["string", "null"], "description": "Masalan: Granit, Marmar, Kafel. null = hammasi"},
           "search": {"type": ["string", "null"], "description": "Mahsulot nomi yoki kodi bo'yicha qidiruv"},
           "limit": {"type": "integer", "description": "1-200"}}),
    _tool("customer_debts",
          "Hozirgi qarzdor mijozlar ro'yxati (nasiya), qarz summasi bo'yicha kamayish tartibida.",
          {"limit": {"type": "integer", "description": "1-100"}}),
    _tool("top_customers",
          "Davr bo'yicha eng ko'p xarid qilgan mijozlar.",
          {"date_from": _DATE, "date_to": _DATE, "limit": {"type": "integer", "description": "1-100"}}),
    _tool("expenses_breakdown",
          "Davr bo'yicha xarajat va qo'shimcha kirimlar kategoriyalar kesimida.",
          {"date_from": _DATE, "date_to": _DATE}),
    _tool("sales_by_cashier",
          "Davr bo'yicha har bir kassir/xodim qilgan savdolar soni va tushumi.",
          {"date_from": _DATE, "date_to": _DATE}),
    _tool("deliveries_status",
          "Yetkazib berishlar: holatlar bo'yicha soni, yetkazish haqi, haydovchilar kesimi.",
          {"date_from": _DATE, "date_to": _DATE}),
    _tool("production_status",
          "Ishlab chiqarish (tosh kesish) vazifalari: holat va ishchi bo'yicha reja, natija, chiqindi.",
          {"date_from": _DATE, "date_to": _DATE}),
    _tool("attendance_summary",
          "Xodimlar soni (rol bo'yicha) va davr bo'yicha davomat statistikasi.",
          {"date_from": _DATE, "date_to": _DATE}),
    _tool("find_products",
          "Mahsulotni nomi, kodi (SKU) yoki QR bo'yicha qidirish. Mahsulot ID sini topish uchun ishlating.",
          {"search": {"type": "string"},
           "category": {"type": ["string", "null"], "description": "Masalan: Kerama granit. null = hammasi"},
           "sort": {"type": ["string", "null"], "description": "Sort: 1, 1.5, 2, 3, oliy. null = hammasi"}}),
    _tool("product_history",
          "Bitta mahsulotning to'liq tarixi: boshlang'ich kirim, xaridlar, sotuvlar, qaytarishlar, tuzatishlar "
          "(kim va qachon kiritgan) hamda savdolar ro'yxati (mijoz, miqdor, summa).",
          {"product_id": {"type": "integer"}, "date_from": _DATE, "date_to": _DATE}),
]

_HANDLERS: dict[str, Callable[..., dict]] = {
    "finance_summary": finance_summary,
    "sales_trend": sales_trend,
    "top_products": top_products,
    "stock_status": stock_status,
    "customer_debts": customer_debts,
    "top_customers": top_customers,
    "expenses_breakdown": expenses_breakdown,
    "sales_by_cashier": sales_by_cashier,
    "deliveries_status": deliveries_status,
    "production_status": production_status,
    "attendance_summary": attendance_summary,
    "find_products": find_products,
    "product_history": product_history,
}


def run_tool(db: Session, name: str, args: dict) -> tuple[str, bool]:
    handler = _HANDLERS.get(name)
    if handler is None:
        return f"Noma'lum vosita: {name}", True
    try:
        result = handler(db, **args)
        return json.dumps(result, ensure_ascii=False, default=str), False
    except Exception as e:  # vosita xatosi Claude'ga qaytariladi, u boshqa yo'l tanlaydi
        db.rollback()
        return f"Vosita xatosi: {e}", True


# ───────────────────────── Claude bilan suhbat ─────────────────────────

class AIConfigError(RuntimeError):
    pass


_client = None


def _get_client():
    global _client
    if _client is None:
        if not os.getenv("ANTHROPIC_API_KEY"):
            raise AIConfigError(
                "AI yordamchi sozlanmagan: serverda ANTHROPIC_API_KEY yo'q. "
                "backend/.env fayliga kalitni qo'shing va serverni qayta ishga tushiring."
            )
        import anthropic
        _client = anthropic.Anthropic(timeout=180.0, max_retries=2)
    return _client


def chat(db: Session, history: list[dict], user_name: str) -> dict:
    """history: [{"role": "user"|"assistant", "content": "matn"}, ...] — oxirgisi user bo'lishi kerak."""
    import anthropic

    client = _get_client()
    today = m.get_server_now().date()
    context = (
        f"Bugungi sana: {today.isoformat()} ({['Dushanba','Seshanba','Chorshanba','Payshanba','Juma','Shanba','Yakshanba'][today.weekday()]}). "
        f"Joriy oy boshi: {today.replace(day=1).isoformat()}. "
        f"Savol beruvchi: {user_name}."
    )
    messages: list[dict] = [{"role": h["role"], "content": h["content"]} for h in history]
    # Kunlik o'zgaruvchan kontekst — keshlanadigan system prompt'dan keyin, oxirgi savolga qo'shiladi
    messages[-1] = {"role": "user", "content": f"[{context}]\n\n{messages[-1]['content']}"}

    used_tools: list[str] = []
    usage = {"input_tokens": 0, "output_tokens": 0}

    for _ in range(MAX_TOOL_ROUNDS):
        try:
            resp = client.beta.messages.create(
                model=MODEL,
                max_tokens=16000,
                system=[{"type": "text", "text": SYSTEM_PROMPT, "cache_control": {"type": "ephemeral"}}],
                tools=TOOLS,
                messages=messages,
                output_config={"effort": EFFORT},
                betas=["server-side-fallback-2026-07-01"],
                fallbacks="default",
            )
        except anthropic.AuthenticationError:
            raise AIConfigError("ANTHROPIC_API_KEY noto'g'ri yoki bekor qilingan.")
        except anthropic.RateLimitError:
            raise AIConfigError("AI so'rovlar limiti tugadi. Birozdan keyin qayta urinib ko'ring.")
        except anthropic.APIStatusError as e:
            raise AIConfigError(f"AI xizmati xatosi ({e.status_code}). Keyinroq urinib ko'ring.")
        except anthropic.APIConnectionError:
            raise AIConfigError("AI xizmatiga ulanib bo'lmadi. Server internetini tekshiring.")

        usage["input_tokens"] += resp.usage.input_tokens or 0
        usage["output_tokens"] += resp.usage.output_tokens or 0

        if resp.stop_reason == "refusal":
            return {"answer": "Kechirasiz, bu so'rovga javob bera olmayman.", "tools": used_tools, "usage": usage}

        messages.append({"role": "assistant", "content": resp.content})

        if resp.stop_reason == "pause_turn":
            continue

        tool_calls = [b for b in resp.content if b.type == "tool_use"]
        if resp.stop_reason != "tool_use" or not tool_calls:
            text = "\n".join(b.text for b in resp.content if b.type == "text").strip()
            if resp.stop_reason == "max_tokens":
                text += "\n\n_(Javob juda uzun bo'lgani uchun qisqartirildi.)_"
            return {"answer": text or "Javob olinmadi.", "tools": used_tools, "usage": usage}

        results = []
        for call in tool_calls:
            used_tools.append(call.name)
            args = call.input if isinstance(call.input, dict) else {}
            content, is_error = run_tool(db, call.name, args)
            results.append({"type": "tool_result", "tool_use_id": call.id, "content": content,
                            "is_error": is_error})
        messages.append({"role": "user", "content": results})

    return {"answer": "Tahlil juda ko'p bosqichli bo'lib ketdi. Savolni aniqroq qilib bering.",
            "tools": used_tools, "usage": usage}
