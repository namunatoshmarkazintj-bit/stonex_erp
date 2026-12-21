"""Phase 6 — Domain Intelligence Engines: Director, Smart Inventory, Financial Guardian, Customer, Pricing, Production & Marketing."""
from __future__ import annotations

from collections import defaultdict
from datetime import timedelta
from decimal import Decimal
from typing import Any

from sqlalchemy import func, select
from sqlalchemy.orm import Session

from .. import models as m
from .namuna_ai import due_date, som
from .sales import is_service_product


def _now():
    return m.get_server_now()


# ---------------------------------------------------------------- 1. SMART INVENTORY
def smart_inventory(db: Session) -> dict[str, Any]:
    now = _now()
    d30 = now - timedelta(days=30)
    products = db.scalars(
        select(m.Product).where(m.Product.is_active.is_(True), m.Product.deleted_at.is_(None))
    ).all()

    sold_30d = dict(
        db.execute(
            select(m.SaleItem.product_id, func.coalesce(func.sum(m.SaleItem.quantity), 0))
            .join(m.Sale, m.Sale.id == m.SaleItem.sale_id)
            .where(m.Sale.status == "completed", m.Sale.created_at >= d30)
            .group_by(m.SaleItem.product_id)
        ).all()
    )
    mv_sums = dict(
        db.execute(
            select(m.StockMovement.product_id, func.coalesce(func.sum(m.StockMovement.qty_delta), 0))
            .group_by(m.StockMovement.product_id)
        ).all()
    )

    forecasts = []
    discrepancies = []
    low_items = []
    for p in products:
        if is_service_product(p):
            continue
        stock = Decimal(p.stock or 0)
        limit = Decimal(p.min_stock) if p.min_stock is not None else Decimal(15)
        q30 = Decimal(sold_30d.get(p.id, 0) or 0)
        daily_vel = q30 / Decimal(30)
        days_left = int(stock / daily_vel) if daily_vel > 0 else None

        expected = Decimal(mv_sums.get(p.id, 0) or 0)
        if abs(expected - stock) > Decimal("0.01"):
            discrepancies.append({
                "product_id": p.id,
                "name": p.name,
                "recorded_stock": float(stock),
                "movement_sum": float(expected),
                "diff": float(stock - expected),
            })

        if stock <= limit:
            low_items.append({"product_id": p.id, "name": p.name, "stock": float(stock), "min_stock": float(limit), "sold_30d": float(q30)})

        forecasts.append({
            "product_id": p.id,
            "name": p.name,
            "stock": float(stock),
            "unit": p.unit,
            "sold_30d": float(q30),
            "daily_velocity": round(float(daily_vel), 2),
            "days_until_stockout": days_left,
            "needs_reorder": stock <= limit or (days_left is not None and days_left <= 14),
        })

    forecasts.sort(key=lambda x: (x["days_until_stockout"] is None, x["days_until_stockout"] or 9999))
    return {
        "total_products": len(forecasts),
        "low_stock_count": len(low_items),
        "discrepancy_count": len(discrepancies),
        "discrepancies": discrepancies,
        "low_items": low_items[:15],
        "forecasts": forecasts[:20],
        "summary": (
            f"Ombor tahlili: {len(forecasts)} ta mahsulot, {len(low_items)} ta kam qoldiq, "
            f"{len(discrepancies)} ta inventarizatsiya tafovuti aniqlandi."
        ),
    }


# ---------------------------------------------------------------- 2. FINANCIAL GUARDIAN
def financial_guardian(db: Session) -> dict[str, Any]:
    sales = db.scalars(select(m.Sale).where(m.Sale.status != "cancelled").order_by(m.Sale.id.desc()).limit(500)).all()
    items_by_sale: dict[int, Decimal] = defaultdict(Decimal)
    neg_margin: list[dict[str, Any]] = []
    for it in db.scalars(select(m.SaleItem)).all():
        items_by_sale[it.sale_id] += Decimal(it.line_total or 0)
        if Decimal(it.unit_price or 0) < Decimal(it.unit_cost or 0):
            neg_margin.append({
                "sale_id": it.sale_id,
                "product_name": it.product_name,
                "unit_price": float(it.unit_price),
                "unit_cost": float(it.unit_cost),
            })

    pay_by_sale: dict[int, Decimal] = defaultdict(Decimal)
    pay_list = db.scalars(select(m.Payment).order_by(m.Payment.id.desc()).limit(500)).all()
    for p in pay_list:
        pay_by_sale[p.sale_id] += Decimal(p.amount or 0)

    calc_mismatches = []
    for s in sales:
        expected_total = items_by_sale.get(s.id, Decimal(0))
        if expected_total > 0 and abs(Decimal(s.total or 0) - expected_total) > Decimal("1"):
            calc_mismatches.append({
                "sale_id": s.id,
                "type": "sale_total_mismatch",
                "recorded": float(s.total or 0),
                "expected": float(expected_total),
            })
        expected_paid = pay_by_sale.get(s.id, Decimal(0))
        if abs(Decimal(s.paid or 0) - expected_paid) > Decimal("1"):
            calc_mismatches.append({
                "sale_id": s.id,
                "type": "sale_paid_mismatch",
                "recorded": float(s.paid or 0),
                "expected": float(expected_paid),
            })

    # Takroriy operatsiyalar (bir xil mijoz + bir xil summa + 5 daqiqa ichida)
    duplicates = []
    seen_sales: list[m.Sale] = []
    for s in sales:
        for prev in seen_sales:
            if (s.customer_id == prev.customer_id
                    and Decimal(s.total or 0) == Decimal(prev.total or 0)
                    and s.created_at and prev.created_at
                    and abs((prev.created_at - s.created_at).total_seconds()) <= 300):
                duplicates.append({
                    "sale_ids": [s.id, prev.id],
                    "customer_id": s.customer_id,
                    "amount": float(s.total or 0),
                    "reason": "5 daqiqa ichida bir xil summa va mijoz",
                })
                break
        seen_sales.append(s)

    suspicious = []
    if neg_margin:
        suspicious.append({"type": "below_cost_sale", "count": len(neg_margin), "samples": neg_margin[:5]})

    total_anomalies = len(calc_mismatches) + len(duplicates) + len(neg_margin)
    return {
        "status": "attention_needed" if total_anomalies > 0 else "clean",
        "anomalies_count": total_anomalies,
        "calculation_mismatches": calc_mismatches[:20],
        "duplicate_operations": duplicates[:15],
        "below_cost_sales": neg_margin[:15],
        "suspicious_patterns": suspicious,
        "summary": (
            f"Moliyaviy nazorat: {len(calc_mismatches)} ta hisob-kitob tafovuti, "
            f"{len(duplicates)} ta takroriy operatsiya, {len(neg_margin)} ta tannarxdan past sotuv."
        ),
    }


# ---------------------------------------------------------------- 3. CUSTOMER INTELLIGENCE
def customer_intelligence(db: Session) -> dict[str, Any]:
    now = _now()
    today = now.date()
    customers = db.scalars(select(m.Customer)).all()
    sales = db.scalars(select(m.Sale).where(m.Sale.status != "cancelled")).all()

    by_cust: dict[int, list[m.Sale]] = defaultdict(list)
    for s in sales:
        if s.customer_id:
            by_cust[s.customer_id].append(s)

    profiles = []
    segments = defaultdict(int)
    for c in customers:
        cs = by_cust.get(c.id, [])
        orders_cnt = len(cs)
        total_spent = sum((Decimal(s.total or 0) for s in cs), Decimal(0))
        total_debt = sum((max(Decimal(s.total or 0) - Decimal(s.paid or 0), Decimal(0)) for s in cs), Decimal(0))
        overdue = sum(1 for s in cs if Decimal(s.total or 0) > Decimal(s.paid or 0) and due_date(s.note) and due_date(s.note) < today)

        if overdue > 0 or (total_spent > 0 and total_debt / total_spent > Decimal("0.5")):
            segment = "Xavfli (Qarzdor)"
        elif orders_cnt >= 3 and total_spent >= Decimal("5000000"):
            segment = "VIP"
        elif orders_cnt >= 2:
            segment = "Doimiy"
        else:
            segment = "Yangi"
        segments[segment] += 1

        repeat_prob = min(95, 25 + orders_cnt * 18 - overdue * 20)
        debt_risk = min(100, (overdue * 35) + (int((total_debt / total_spent) * 50) if total_spent > 0 else 0))

        profiles.append({
            "customer_id": c.id,
            "name": c.name,
            "phone": c.phone,
            "orders_count": orders_cnt,
            "total_spent": float(total_spent),
            "total_debt": float(total_debt),
            "overdue_count": overdue,
            "segment": segment,
            "repeat_purchase_prob_pct": max(5, repeat_prob),
            "debt_risk_score": max(0, debt_risk),
        })

    profiles.sort(key=lambda x: x["total_spent"], reverse=True)
    return {
        "total_customers": len(profiles),
        "segments": dict(segments),
        "customers": profiles[:30],
        "summary": f"Mijozlar tahlili: {len(profiles)} ta mijoz ({', '.join(f'{k}: {v}' for k, v in segments.items())}).",
    }


# ---------------------------------------------------------------- 4. SMART PRICING
def smart_pricing(db: Session) -> dict[str, Any]:
    now = _now()
    d30 = now - timedelta(days=30)
    products = db.scalars(
        select(m.Product).where(m.Product.is_active.is_(True), m.Product.deleted_at.is_(None))
    ).all()
    sold_30d = dict(
        db.execute(
            select(m.SaleItem.product_id, func.coalesce(func.sum(m.SaleItem.quantity), 0))
            .join(m.Sale, m.Sale.id == m.SaleItem.sale_id)
            .where(m.Sale.status == "completed", m.Sale.created_at >= d30)
            .group_by(m.SaleItem.product_id)
        ).all()
    )

    items = []
    for p in products:
        if is_service_product(p):
            continue
        price = Decimal(p.price or 0)
        cost = Decimal(p.cost_price or 0)
        margin = price - cost
        margin_pct = round(float(margin / price * 100), 1) if price > 0 else 0.0
        q30 = float(sold_30d.get(p.id, 0) or 0)
        rec = "Narx maqbul"
        if price > 0 and margin_pct < 12:
            rec = "+5%..+10% oshirish tavsiya etiladi (marja past)"
        elif q30 == 0 and margin_pct > 25:
            rec = "-5% chegirma bilan savdoni tezlashtirish mumkin"

        items.append({
            "product_id": p.id,
            "name": p.name,
            "cost_price": float(cost),
            "price": float(price),
            "margin": float(margin),
            "margin_pct": margin_pct,
            "sold_30d": q30,
            "recommendation": rec,
            "scenarios": [
                {"change": "-5%", "new_price": float((price * Decimal("0.95")).quantize(Decimal("1"))),
                 "new_margin": float((price * Decimal("0.95") - cost).quantize(Decimal("1")))},
                {"change": "+5%", "new_price": float((price * Decimal("1.05")).quantize(Decimal("1"))),
                 "new_margin": float((price * Decimal("1.05") - cost).quantize(Decimal("1")))},
                {"change": "+10%", "new_price": float((price * Decimal("1.10")).quantize(Decimal("1"))),
                 "new_margin": float((price * Decimal("1.10") - cost).quantize(Decimal("1")))},
            ],
        })

    items.sort(key=lambda x: x["margin_pct"])
    return {
        "products_analyzed": len(items),
        "items": items[:25],
        "summary": f"Narx va marja tahlili: {len(items)} ta mahsulot uchun narx ssenariylari hisoblandi.",
    }


# ---------------------------------------------------------------- 5. PRODUCTION INTELLIGENCE
def production_intelligence(db: Session) -> dict[str, Any]:
    tasks = db.scalars(select(m.ProductionTask).order_by(m.ProductionTask.id.desc()).limit(200)).all()
    open_cnt = sum(1 for t in tasks if t.status == "open")
    pending_cnt = sum(1 for t in tasks if t.status == "pending_approval")
    done_cnt = sum(1 for t in tasks if t.status == "done")
    total_planned = sum((Decimal(t.planned_qty or 0) for t in tasks), Decimal(0))
    total_produced = sum((Decimal(t.produced_qty or 0) for t in tasks), Decimal(0))
    total_waste = sum((Decimal(t.waste_qty or 0) for t in tasks), Decimal(0))
    yield_pct = round(float(total_produced / (total_produced + total_waste) * 100), 1) if (total_produced + total_waste) > 0 else 100.0

    # Qaysi mahsulotlarni ishlab chiqarish kerak (kam qoldiq)
    inv = smart_inventory(db)
    plan_recommendations = [
        {
            "product_id": x["product_id"],
            "name": x["name"],
            "current_stock": x["stock"],
            "recommended_qty": max(20.0, round(x["sold_30d"] * 0.5, 1)),
        }
        for x in inv["low_items"][:10]
    ]

    return {
        "total_tasks": len(tasks),
        "open": open_cnt,
        "pending_approval": pending_cnt,
        "done": done_cnt,
        "total_planned": float(total_planned),
        "total_produced": float(total_produced),
        "total_waste": float(total_waste),
        "yield_pct": yield_pct,
        "recommended_plan": plan_recommendations,
        "summary": (
            f"Ishlab chiqarish: {len(tasks)} ta topshiriq ({open_cnt} ochiq, {done_cnt} yakunlangan), "
            f"samaradorlik {yield_pct}%, chiqindi {float(total_waste)}."
        ),
    }


# ---------------------------------------------------------------- 6. MARKETING INTELLIGENCE
def marketing_summary(db: Session) -> dict[str, Any]:
    metas = db.scalars(select(m.StudioProductMeta)).all()
    designs = db.scalars(select(m.StudioDesign)).all()
    finished = db.scalars(select(m.StudioFinishedProduct)).all()
    full_3views = sum(1 for x in metas if x.front_image_url and x.back_image_url and x.side_image_url)
    return {
        "catalog_with_meta": len(metas),
        "full_3view_products": full_3views,
        "finished_products": len(finished),
        "ai_designs_count": len(designs),
        "summary": (
            f"Marketing / Reklama Studio: {full_3views} ta mahsulot 3 tomonlama rasmga ega, "
            f"{len(designs)} ta AI interyer dizayni va {len(finished)} ta tayyor mahsulot mavjud."
        ),
    }


# ---------------------------------------------------------------- 7. AI DIRECTOR BRIEF
def director_brief(db: Session, period: str = "daily") -> dict[str, Any]:
    now = _now()
    days = 1 if period == "daily" else (7 if period == "weekly" else 30)
    since = now - timedelta(days=days)

    sales = db.scalars(select(m.Sale).where(m.Sale.status == "completed", m.Sale.created_at >= since)).all()
    revenue = sum((Decimal(s.total or 0) for s in sales), Decimal(0))
    cost = sum((Decimal(s.total_cost or 0) for s in sales), Decimal(0))
    paid = sum((Decimal(s.paid or 0) for s in sales), Decimal(0))
    expenses = db.scalar(
        select(func.coalesce(func.sum(m.Expense.amount), 0)).where(m.Expense.type == "expense", m.Expense.created_at >= since)
    ) or Decimal(0)
    net_profit = revenue - cost - Decimal(expenses)

    inv = smart_inventory(db)
    fin = financial_guardian(db)
    cust = customer_intelligence(db)
    prod = production_intelligence(db)

    problems = []
    if inv["low_stock_count"] > 0:
        problems.append(f"{inv['low_stock_count']} ta mahsulot qoldig‘i kamaygan")
    if inv["discrepancy_count"] > 0:
        problems.append(f"{inv['discrepancy_count']} ta ombor tafovuti mavjud")
    if fin["anomalies_count"] > 0:
        problems.append(f"{fin['anomalies_count']} ta moliyaviy anomaliya aniqlandi")

    return {
        "period": period,
        "days": days,
        "metrics": {
            "sales_count": len(sales),
            "revenue": float(revenue),
            "paid": float(paid),
            "expenses": float(expenses),
            "net_profit": float(net_profit),
        },
        "problems": problems,
        "recommendations": [
            inv["summary"],
            fin["summary"],
            cust["summary"],
            prod["summary"],
        ],
        "summary": (
            f"AI Direktor ({period}): {len(sales)} ta savdo, tushum {som(revenue)}, "
            f"sof foyda {som(net_profit)}, {len(problems)} ta muammo aniqlandi."
        ),
    }
