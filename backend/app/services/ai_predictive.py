"""Phase 2: Database Intelligence, Predictive Analytics, Automated Reports & Visual Charts."""
from __future__ import annotations

from collections import defaultdict
from datetime import date, datetime, time, timedelta
from decimal import Decimal

from sqlalchemy import select
from sqlalchemy.orm import Session

from .. import models as m
from .stock import stock_map

ZERO = Decimal(0)


def _som(v) -> str:
    return f"{int(round(Decimal(v or 0))):,}".replace(",", " ") + " so‘m"


def _qty(v, unit: str | None = None) -> str:
    s = f"{Decimal(v or 0):,.2f}".replace(",", " ").rstrip("0").rstrip(".")
    return f"{s} {unit}" if unit else s


def _row(label: str, value: str, note: str | None = None) -> dict:
    r = {"label": label, "value": value}
    if note:
        r["note"] = note
    return r


def _active_sales(db: Session, start: date | None = None, end: date | None = None) -> list[m.Sale]:
    stmt = select(m.Sale).where(m.Sale.status != "cancelled")
    if start is not None:
        stmt = stmt.where(m.Sale.created_at >= datetime.combine(start, time.min))
    if end is not None:
        stmt = stmt.where(m.Sale.created_at <= datetime.combine(end, time.max))
    return db.scalars(stmt.order_by(m.Sale.created_at)).all()


def _confidence_label(days_span: int, count: int) -> tuple[str, int]:
    """Ma'lumot hajmi va davriga qarab ishonchlilik darajasi."""
    if days_span >= 60 and count >= 30:
        return "Yuqori (80%)", 80
    if days_span >= 21 and count >= 12:
        return "O‘rta (65%)", 65
    return "Past (45%)", 45


# ---------------------------------------------------------------- 1. PREDICTIVE AI

def forecast_sales(db: Session, today: date | None = None) -> dict:
    """Kelgusi oy (30 kun) savdo hajmini tarixiy ma'lumotlar asosida prognozlash."""
    today = today or date.today()
    start = today - timedelta(days=89)
    sales = _active_sales(db, start, today)
    if not sales:
        return {
            "refused": True,
            "answer": "Prognoz berish rad etildi: savdo tarixi bo‘sh. Kamida 7 kunlik va 3 ta chekli tarixiy ma'lumot kerak.",
            "rows": [],
            "chart": None,
        }

    by_day: dict[date, Decimal] = defaultdict(lambda: ZERO)
    for s in sales:
        by_day[s.created_at.date()] += Decimal(s.total or 0)

    first_day = min(by_day.keys())
    span_days = (today - first_day).days + 1
    active_days = len(by_day)

    if span_days < 7 or len(sales) < 3:
        return {
            "refused": True,
            "answer": (
                f"Prognoz berish uchun ma'lumot yetarli emas: hozir faqat {span_days} kunlik "
                f"({len(sales)} ta chek) tarix bor. Aniqroq prognoz uchun kamida 7 kunlik "
                f"va 3 ta chekli ma'lumot talab qilinadi."
            ),
            "rows": [
                _row("Mavjud davr", f"{span_days} kun ({first_day.strftime('%d.%m.%Y')} – {today.strftime('%d.%m.%Y')})"),
                _row("Cheklar soni", f"{len(sales)} ta"),
            ],
            "chart": None,
        }

    total_rev = sum(by_day.values(), ZERO)
    avg_daily = total_rev / Decimal(span_days)

    # Oxirgi 14 kun va undan oldingi 14 kun trendi (agar yetarli bo'lsa)
    recent_14 = sum(
        (v for d, v in by_day.items() if d >= today - timedelta(days=13)),
        ZERO,
    ) / Decimal(min(span_days, 14))
    prev_14_days = [v for d, v in by_day.items() if today - timedelta(days=27) <= d < today - timedelta(days=13)]
    if span_days >= 28 and prev_14_days:
        prev_avg = sum(prev_14_days, ZERO) / Decimal(14)
        projected_daily = (recent_14 * Decimal("0.6")) + (avg_daily * Decimal("0.4"))
        trend_note = (
            f"oxirgi 14 kun o‘rtachasi {_som(recent_14)}/kun, "
            f"oldingi 14 kun {_som(prev_avg)}/kun"
        )
    else:
        projected_daily = avg_daily
        trend_note = f"o‘rtacha kunlik savdo {_som(avg_daily)}"

    projected_30d = projected_daily * Decimal(30)
    conf_label, _ = _confidence_label(span_days, len(sales))

    # Haftalik grafik
    weekly: dict[str, Decimal] = defaultdict(lambda: ZERO)
    for d, v in sorted(by_day.items()):
        wk = f"{d.isocalendar().week}-h"
        weekly[wk] += v
    series = [{"label": k, "value": float(round(v, 0))} for k, v in list(weekly.items())[-8:]]
    series.append({"label": "Prognoz (30k)", "value": float(round(projected_30d, 0)), "is_forecast": True})

    return {
        "refused": False,
        "answer": (
            f"Taxminiy prognoz (fakt emas): kelgusi 30 kunlik kutilayotgan savdo hajmi "
            f"{_som(projected_30d)} (kuniga o‘rtacha {_som(projected_daily)}). "
            f"Ishonchlilik darajasi: {conf_label}. Davr: {first_day.strftime('%d.%m.%Y')} – {today.strftime('%d.%m.%Y')} ({span_days} kun, {active_days} ta faol kun)."
        ),
        "rows": [
            _row("Kelgusi 30 kun (taxmin)", _som(projected_30d), trend_note),
            _row("O‘rtacha kunlik", _som(projected_daily)),
            _row("Ishonchlilik darajasi", conf_label),
            _row("Foydalanilgan davr", f"{first_day.strftime('%d.%m.%Y')} – {today.strftime('%d.%m.%Y')}", f"{len(sales)} ta chek"),
        ],
        "chart": {
            "type": "bar",
            "title": "Haftalik savdo va kelgusi oy prognozi (so‘m)",
            "unit": "so‘m",
            "series": series,
        },
    }


def forecast_demand(db: Session, today: date | None = None) -> dict:
    """Qaysi mahsulotlarga talab oshishi va qaysilari kam sotilishi mumkinligini aniqlash."""
    today = today or date.today()
    start_60 = today - timedelta(days=59)
    mid = today - timedelta(days=29)

    stmt = (
        select(m.SaleItem, m.Sale, m.Product)
        .join(m.Sale, m.SaleItem.sale_id == m.Sale.id)
        .join(m.Product, m.SaleItem.product_id == m.Product.id)
        .where(m.Sale.status != "cancelled", m.Sale.created_at >= datetime.combine(start_60, time.min))
    )
    rows = db.execute(stmt).all()
    if len(rows) < 4:
        return {
            "refused": True,
            "answer": (
                f"Talab dinamikasi prognozi rad etildi: oxirgi 60 kunda faqat {len(rows)} ta "
                f"sotuv qatori mavjud (kamida 4 ta sotuv qatori kerak)."
            ),
            "rows": [],
            "chart": None,
        }

    recent: dict[int, Decimal] = defaultdict(lambda: ZERO)
    previous: dict[int, Decimal] = defaultdict(lambda: ZERO)
    prods: dict[int, m.Product] = {}
    dates_seen: set[date] = set()

    for it, s, p in rows:
        prods[p.id] = p
        d = s.created_at.date()
        dates_seen.add(d)
        q = Decimal(it.quantity or 0)
        if d >= mid:
            recent[p.id] += q
        else:
            previous[p.id] += q

    span_days = (today - min(dates_seen)).days + 1 if dates_seen else 0
    if span_days < 14:
        return {
            "refused": True,
            "answer": (
                f"Talab prognozi uchun ma'lumot davri qisqa ({span_days} kun). "
                f"Kamida 14 kunlik savdo tarixi kerak."
            ),
            "rows": [],
            "chart": None,
        }

    rising = []
    declining = []
    for pid, p in prods.items():
        r_q = recent[pid]
        p_q = previous[pid]
        diff = r_q - p_q
        if diff > 0:
            rising.append((diff, p, r_q, p_q))
        elif diff < 0:
            declining.append((diff, p, r_q, p_q))

    rising.sort(key=lambda x: x[0], reverse=True)
    declining.sort(key=lambda x: x[0])

    conf_label, _ = _confidence_label(span_days, len(rows))
    out_rows = []
    for diff, p, r_q, p_q in rising[:4]:
        out_rows.append(_row(f"O‘sish: {p.name}", f"+{_qty(diff, p.unit)}", f"oxirgi 30k: {_qty(r_q)} / oldingi: {_qty(p_q)}"))
    for diff, p, r_q, p_q in declining[:3]:
        out_rows.append(_row(f"Pasayish: {p.name}", f"{_qty(diff, p.unit)}", f"oxirgi 30k: {_qty(r_q)} / oldingi: {_qty(p_q)}"))
    out_rows.append(_row("Ishonchlilik / Davr", conf_label, f"{start_60.strftime('%d.%m.%Y')} – {today.strftime('%d.%m.%Y')}"))

    return {
        "refused": False,
        "answer": (
            f"Taxminiy talab tahlili (fakt emas, {span_days} kunlik tarix, ishonchlilik {conf_label}): "
            f"talabi oshayotgan {len(rising)} ta, kamayayotgan {len(declining)} ta mahsulot aniqlandi."
        ),
        "rows": out_rows,
        "chart": {
            "type": "bar",
            "title": "Oxirgi 30 kun talab o‘zgarishi (mahsulotlar)",
            "unit": "birlik",
            "series": [
                {"label": p.name[:16], "value": float(round(r_q, 2))}
                for _, p, r_q, _ in rising[:6]
            ],
        } if rising else None,
    }


def forecast_stock_needed(db: Session, target_days: int = 30, today: date | None = None) -> dict:
    """Ombor uchun kerakli zaxira miqdorini tarixiy sotuv tezligi asosida hisoblash."""
    today = today or date.today()
    start = today - timedelta(days=29)
    stmt = (
        select(m.SaleItem, m.Sale, m.Product)
        .join(m.Sale, m.SaleItem.sale_id == m.Sale.id)
        .join(m.Product, m.SaleItem.product_id == m.Product.id)
        .where(
            m.Sale.status != "cancelled",
            m.Sale.created_at >= datetime.combine(start, time.min),
            m.Product.is_active == True,  # noqa: E712
        )
    )
    rows = db.execute(stmt).all()
    if not rows:
        return {
            "refused": True,
            "answer": "Zaxira prognozi rad etildi: oxirgi 30 kunda sotuv tarixi topilmadi.",
            "rows": [],
            "chart": None,
        }

    dates_seen = {s.created_at.date() for _, s, _ in rows}
    span_days = (today - min(dates_seen)).days + 1
    if span_days < 7:
        return {
            "refused": True,
            "answer": f"Zaxira prognozi uchun kamida 7 kunlik sotuv tarixi kerak (hozir {span_days} kun).",
            "rows": [],
            "chart": None,
        }

    sold_qty: dict[int, Decimal] = defaultdict(lambda: ZERO)
    prods: dict[int, m.Product] = {}
    for it, _, p in rows:
        if (p.category or "").strip().lower() == "xizmat":
            continue
        prods[p.id] = p
        sold_qty[p.id] += Decimal(it.quantity or 0)

    smap = stock_map(db)
    needs = []
    for pid, p in prods.items():
        daily = sold_qty[pid] / Decimal(max(span_days, 1))
        needed_total = daily * Decimal(target_days)
        cur = Decimal(smap.get(pid, ZERO))
        deficit = needed_total - cur
        if deficit > 0:
            needs.append((deficit, p, cur, daily, needed_total))

    needs.sort(key=lambda x: x[0], reverse=True)
    conf_label, _ = _confidence_label(span_days, len(rows))
    if not needs:
        return {
            "refused": False,
            "answer": f"Taxminiy zaxira tahlili ({span_days} kun, {conf_label}): barcha faol mahsulotlar {target_days} kunga yetarli.",
            "rows": [_row("Davr / Ishonchlilik", f"{span_days} kun", conf_label)],
            "chart": None,
        }

    out_rows = [
        _row(
            p.name,
            f"+{_qty(deficit, p.unit)} kerak",
            f"omborda {_qty(cur, p.unit)}, kunlik sotuv ~{_qty(daily, p.unit)}",
        )
        for deficit, p, cur, daily, _ in needs[:8]
    ]
    out_rows.append(_row("Ishonchlilik / Davr", conf_label, f"{start.strftime('%d.%m.%Y')} – {today.strftime('%d.%m.%Y')}"))

    return {
        "refused": False,
        "answer": (
            f"Taxminiy zaxira prognozi ({target_days} kunlik qoplama uchun, fakt emas, {conf_label}): "
            f"{len(needs)} ta mahsulot uchun qo‘shimcha zaxira tavsiya etiladi."
        ),
        "rows": out_rows,
        "chart": {
            "type": "bar",
            "title": f"{target_days} kunlik zaxira yetishmovchiligi",
            "unit": "birlik",
            "series": [{"label": p.name[:16], "value": float(round(d, 2))} for d, p, _, _, _ in needs[:6]],
        },
    }


def seasonal_demand_analysis(db: Session) -> dict:
    """Oylar kesimida mavsumiy talab tahlili (kamida 2 ta turli oy bo'lishi shart)."""
    sales = _active_sales(db)
    by_month: dict[str, tuple[Decimal, int]] = {}
    for s in sales:
        ym = s.created_at.strftime("%Y-%m")
        amt, cnt = by_month.get(ym, (ZERO, 0))
        by_month[ym] = (amt + Decimal(s.total or 0), cnt + 1)

    if len(by_month) < 2:
        return {
            "refused": True,
            "answer": (
                f"Mavsumiy tahlil rad etildi: bazada faqat {len(by_month)} ta oy ma'lumoti bor. "
                f"Mavsumiy solishtirish uchun kamida 2 ta turli oy ma'lumoti kerak."
            ),
            "rows": [],
            "chart": None,
        }

    ordered = sorted(by_month.items())
    peak_ym, (peak_amt, _) = max(ordered, key=lambda kv: kv[1][0])
    low_ym, (low_amt, _) = min(ordered, key=lambda kv: kv[1][0])
    conf_label = "Yuqori (75%)" if len(ordered) >= 6 else "Past–O‘rta (50%)"

    return {
        "refused": False,
        "answer": (
            f"Taxminiy mavsumiy tahlil ({len(ordered)} oy asosida, ishonchlilik {conf_label}): "
            f"eng yuqori savdo {peak_ym} ({_som(peak_amt)}), eng past savdo {low_ym} ({_som(low_amt)})."
        ),
        "rows": [_row(ym, _som(amt), f"{cnt} ta chek") for ym, (amt, cnt) in ordered[-6:]]
        + [_row("Ishonchlilik darajasi", conf_label, f"{ordered[0][0]} – {ordered[-1][0]}")],
        "chart": {
            "type": "line",
            "title": "Oylar bo‘yicha mavsumiy savdo dinamikasi",
            "unit": "so‘m",
            "series": [{"label": ym, "value": float(round(amt, 0))} for ym, (amt, _) in ordered[-12:]],
        },
    }


def forecast_cashflow(db: Session, today: date | None = None) -> dict:
    """Pul oqimi (tushum - xarajat + kutilayotgan nasiya) bo'yicha taxminiy prognoz."""
    today = today or date.today()
    start = today - timedelta(days=59)
    sales = _active_sales(db, start, today)
    if len(sales) < 3:
        return {
            "refused": True,
            "answer": "Pul oqimi prognozi rad etildi: kamida 7 kunlik va 3 ta chekli savdo tarixi kerak.",
            "rows": [],
            "chart": None,
        }

    first_day = min(s.created_at.date() for s in sales)
    span_days = (today - first_day).days + 1
    if span_days < 7:
        return {
            "refused": True,
            "answer": f"Pul oqimi prognozi uchun kamida 7 kunlik tarix kerak (hozir {span_days} kun).",
            "rows": [],
            "chart": None,
        }

    total_sales = sum((Decimal(s.total or 0) for s in sales), ZERO)
    payments = db.scalars(
        select(m.Payment).where(m.Payment.created_at >= datetime.combine(start, time.min))
    ).all()
    total_in = sum((Decimal(p.amount or 0) for p in payments), ZERO)
    expenses = db.scalars(
        select(m.Expense).where(
            m.Expense.type == "expense",
            m.Expense.created_at >= datetime.combine(start, time.min),
        )
    ).all()
    total_out = sum((Decimal(e.amount or 0) for e in expenses), ZERO)

    daily_in = total_in / Decimal(span_days)
    daily_out = total_out / Decimal(span_days)
    proj_in_30 = daily_in * Decimal(30)
    proj_out_30 = daily_out * Decimal(30)
    proj_net_30 = proj_in_30 - proj_out_30

    # Hozirgi kutilayotgan nasiya to'lovlari
    all_open_debt = sum(
        (max(ZERO, Decimal(s.total or 0) - Decimal(s.paid or 0)) for s in _active_sales(db)),
        ZERO,
    )
    conf_label, _ = _confidence_label(span_days, len(sales))

    return {
        "refused": False,
        "answer": (
            f"Taxminiy pul oqimi prognozi (kelgusi 30 kun, fakt emas, {conf_label}): "
            f"kutilayotgan kirim {_som(proj_in_30)}, xarajat {_som(proj_out_30)}, "
            f"sof pul oqimi {_som(proj_net_30)}. Hozirgi kutilayotgan nasiyalar: {_som(all_open_debt)}."
        ),
        "rows": [
            _row("Kutilayotgan kirim (30k)", _som(proj_in_30), f"kuniga ~{_som(daily_in)}"),
            _row("Kutilayotgan chiqim (30k)", _som(proj_out_30), f"kuniga ~{_som(daily_out)}"),
            _row("Taxminiy sof pul oqimi", _som(proj_net_30)),
            _row("Kutilayotgan nasiya to‘lovlari", _som(all_open_debt), f"savdo jami {_som(total_sales)}"),
            _row("Ishonchlilik / Davr", conf_label, f"{first_day.strftime('%d.%m.%Y')} – {today.strftime('%d.%m.%Y')}"),
        ],
        "chart": {
            "type": "bar",
            "title": "30 kunlik taxminiy pul oqimi (so‘m)",
            "unit": "so‘m",
            "series": [
                {"label": "Kirim (taxmin)", "value": float(round(proj_in_30, 0))},
                {"label": "Chiqim (taxmin)", "value": float(round(proj_out_30, 0))},
                {"label": "Sof oqim", "value": float(round(proj_net_30, 0))},
            ],
        },
    }


# ---------------------------------------------------------------- 2. SALES & CUSTOMER HABITS

def least_sold_products(db: Session, start: date | None, end: date | None, label: str) -> dict:
    """Eng kam sotilgan faol mahsulotlar."""
    prods = db.scalars(
        select(m.Product).where(m.Product.is_active == True, m.Product.deleted_at.is_(None))  # noqa: E712
    ).all()
    prods = [p for p in prods if (p.category or "").strip().lower() != "xizmat"]
    if not prods:
        return {"answer": "Faol mahsulotlar topilmadi.", "rows": [], "chart": None}

    stmt = (
        select(m.SaleItem.product_id, m.SaleItem.quantity)
        .join(m.Sale, m.SaleItem.sale_id == m.Sale.id)
        .where(m.Sale.status != "cancelled")
    )
    if start is not None:
        stmt = stmt.where(m.Sale.created_at >= datetime.combine(start, time.min))
    if end is not None:
        stmt = stmt.where(m.Sale.created_at <= datetime.combine(end, time.max))
    sold: dict[int, Decimal] = defaultdict(lambda: ZERO)
    for pid, q in db.execute(stmt).all():
        sold[pid] += Decimal(q or 0)

    ranked = sorted(prods, key=lambda p: (sold[p.id], p.name))
    top_least = ranked[:8]
    return {
        "answer": f"{label}: eng kam sotilgan mahsulotlar (sotilmaganlar ham kiritilgan):",
        "rows": [_row(p.name, _qty(sold[p.id], p.unit), p.category or "") for p in top_least],
        "chart": {
            "type": "bar",
            "title": f"Eng kam sotilgan mahsulotlar ({label})",
            "unit": "birlik",
            "series": [{"label": p.name[:16], "value": float(round(sold[p.id], 2))} for p in top_least[:6]],
        },
    }


def customer_buying_habits(db: Session, start: date | None, end: date | None, label: str) -> dict:
    """Mijozlarning xarid qilish odatlari va takroriy xaridlar tahlili."""
    sales = _active_sales(db, start, end)
    if not sales:
        return {"answer": f"{label}: tahlil qilish uchun savdolar topilmadi.", "rows": [], "chart": None}

    cust_sales: dict[int, list[m.Sale]] = defaultdict(list)
    walkin_cnt = 0
    for s in sales:
        if s.customer_id:
            cust_sales[s.customer_id].append(s)
        else:
            walkin_cnt += 1

    repeat_ids = [cid for cid, lst in cust_sales.items() if len(lst) >= 2]
    custs = {c.id: c for c in db.scalars(select(m.Customer).where(m.Customer.id.in_(list(cust_sales.keys())))).all()} if cust_sales else {}
    top_repeat = sorted(cust_sales.items(), key=lambda kv: (len(kv[1]), sum(Decimal(x.total or 0) for x in kv[1])), reverse=True)

    avg_basket = sum((Decimal(s.total or 0) for s in sales), ZERO) / Decimal(len(sales))

    # To'lov usullari
    pay_stmt = select(m.Payment)
    if start is not None:
        pay_stmt = pay_stmt.where(m.Payment.created_at >= datetime.combine(start, time.min))
    if end is not None:
        pay_stmt = pay_stmt.where(m.Payment.created_at <= datetime.combine(end, time.max))
    pay_rows = db.scalars(pay_stmt).all()
    by_method: dict[str, Decimal] = defaultdict(lambda: ZERO)
    for p in pay_rows:
        by_method[(p.method or "naqd").lower()] += Decimal(p.amount or 0)
    top_method = max(by_method.items(), key=lambda kv: kv[1])[0] if by_method else "aniqlanmadi"

    rows = [
        _row("Jami cheklar / o‘rtacha chek", f"{len(sales)} ta", _som(avg_basket)),
        _row("Ro‘yxatdagi mijozlar", f"{len(cust_sales)} ta", f"takroriy xarid qilganlar: {len(repeat_ids)} ta"),
        _row("Nomsiz (naqd) xaridorlar", f"{walkin_cnt} ta chek"),
        _row("Asosiy to‘lov usuli", top_method),
    ]
    for cid, lst in top_repeat[:4]:
        cname = custs[cid].name if cid in custs else f"Mijoz #{cid}"
        tot = sum((Decimal(x.total or 0) for x in lst), ZERO)
        rows.append(_row(f"Faol mijoz: {cname}", f"{len(lst)} marta", _som(tot)))

    return {
        "answer": (
            f"{label}: {len(cust_sales)} ta mijozdan {len(repeat_ids)} tasi takroriy xarid qilgan; "
            f"o‘rtacha chek {_som(avg_basket)}, eng ko‘p ishlatilgan to‘lov — {top_method}."
        ),
        "rows": rows,
        "chart": {
            "type": "bar",
            "title": f"Eng faol mijozlar ({label})",
            "unit": "so‘m",
            "series": [
                {
                    "label": (custs[cid].name if cid in custs else f"#{cid}")[:16],
                    "value": float(round(sum((Decimal(x.total or 0) for x in lst), ZERO), 0)),
                }
                for cid, lst in top_repeat[:6]
            ],
        } if top_repeat else None,
    }


# ---------------------------------------------------------------- 3. VISUAL ANALYTICS CHARTS

def build_visual_chart(db: Session, chart_kind: str, start: date | None, end: date | None, label: str) -> dict:
    """Real database ma'lumotlari asosida grafik/diagramma tayyorlash."""
    if chart_kind == "sales_dynamics":
        sales = _active_sales(db, start, end)
        by_day: dict[date, Decimal] = defaultdict(lambda: ZERO)
        for s in sales:
            by_day[s.created_at.date()] += Decimal(s.total or 0)
        ordered = sorted(by_day.items())[-14:]
        total = sum((v for _, v in ordered), ZERO)
        return {
            "answer": f"Savdo dinamikasi grafigi ({label}): jami {_som(total)} ({len(sales)} ta chek).",
            "rows": [_row(d.strftime("%d.%m"), _som(v)) for d, v in ordered[-6:]],
            "chart": {
                "type": "line",
                "title": f"Savdo dinamikasi ({label})",
                "unit": "so‘m",
                "series": [{"label": d.strftime("%d.%m"), "value": float(round(v, 0))} for d, v in ordered],
            },
        }

    if chart_kind == "income_expense":
        pay_stmt = select(m.Payment)
        exp_stmt = select(m.Expense)
        if start is not None:
            pay_stmt = pay_stmt.where(m.Payment.created_at >= datetime.combine(start, time.min))
            exp_stmt = exp_stmt.where(m.Expense.created_at >= datetime.combine(start, time.min))
        if end is not None:
            pay_stmt = pay_stmt.where(m.Payment.created_at <= datetime.combine(end, time.max))
            exp_stmt = exp_stmt.where(m.Expense.created_at <= datetime.combine(end, time.max))
        payments = db.scalars(pay_stmt).all()
        expenses = db.scalars(exp_stmt).all()
        kirim = sum((Decimal(p.amount or 0) for p in payments), ZERO)
        kirim += sum((Decimal(e.amount or 0) for e in expenses if e.type == "income"), ZERO)
        chiqim = sum((Decimal(e.amount or 0) for e in expenses if e.type != "income"), ZERO)
        return {
            "answer": f"Daromad va xarajatlar diagrammasi ({label}): kirim {_som(kirim)}, chiqim {_som(chiqim)}.",
            "rows": [
                _row("Jami kirim (pul oqimi)", _som(kirim)),
                _row("Jami xarajatlar", _som(chiqim)),
                _row("Farq", _som(kirim - chiqim)),
            ],
            "chart": {
                "type": "bar",
                "title": f"Daromad va xarajatlar ({label})",
                "unit": "so‘m",
                "series": [
                    {"label": "Kirim", "value": float(round(kirim, 0))},
                    {"label": "Xarajat", "value": float(round(chiqim, 0))},
                    {"label": "Sof oqim", "value": float(round(kirim - chiqim, 0))},
                ],
            },
        }

    if chart_kind == "warehouse_stock":
        prods = db.scalars(
            select(m.Product).where(m.Product.is_active == True, m.Product.deleted_at.is_(None))  # noqa: E712
        ).all()
        smap = stock_map(db)
        by_cat: dict[str, Decimal] = defaultdict(lambda: ZERO)
        for p in prods:
            if (p.category or "").strip().lower() == "xizmat":
                continue
            cat = (p.category or "Boshqa").strip()
            by_cat[cat] += Decimal(smap.get(p.id, ZERO)) * Decimal(p.price or 0)
        ordered = sorted(by_cat.items(), key=lambda kv: kv[1], reverse=True)
        return {
            "answer": "Ombor qoldiqlari diagrammasi (kategoriyalar bo‘yicha sotuv narxidagi qiymat):",
            "rows": [_row(k, _som(v)) for k, v in ordered[:6]],
            "chart": {
                "type": "bar",
                "title": "Ombor qiymati (kategoriyalar)",
                "unit": "so‘m",
                "series": [{"label": k[:16], "value": float(round(v, 0))} for k, v in ordered[:8]],
            },
        }

    if chart_kind == "debt_dynamics":
        sales = _active_sales(db)
        by_cust: dict[int, Decimal] = defaultdict(lambda: ZERO)
        for s in sales:
            rem = max(ZERO, Decimal(s.total or 0) - Decimal(s.paid or 0))
            if rem > 0 and s.customer_id:
                by_cust[s.customer_id] += rem
        custs = {c.id: c.name for c in db.scalars(select(m.Customer).where(m.Customer.id.in_(list(by_cust.keys())))).all()} if by_cust else {}
        ordered = sorted(by_cust.items(), key=lambda kv: kv[1], reverse=True)[:8]
        total_debt = sum(by_cust.values(), ZERO)
        return {
            "answer": f"Qarzdorlik diagrammasi: jami {_som(total_debt)} ({len(by_cust)} ta mijoz).",
            "rows": [_row(custs.get(cid, f"Mijoz #{cid}"), _som(amt)) for cid, amt in ordered[:6]],
            "chart": {
                "type": "bar",
                "title": "Eng katta qarzdorlar (so‘m)",
                "unit": "so‘m",
                "series": [{"label": custs.get(cid, f"#{cid}")[:16], "value": float(round(amt, 0))} for cid, amt in ordered],
            },
        }

    # product_ranking
    stmt = (
        select(m.SaleItem.product_name, m.SaleItem.line_total)
        .join(m.Sale, m.SaleItem.sale_id == m.Sale.id)
        .where(m.Sale.status != "cancelled")
    )
    if start is not None:
        stmt = stmt.where(m.Sale.created_at >= datetime.combine(start, time.min))
    if end is not None:
        stmt = stmt.where(m.Sale.created_at <= datetime.combine(end, time.max))
    by_prod: dict[str, Decimal] = defaultdict(lambda: ZERO)
    for pname, tot in db.execute(stmt).all():
        by_prod[pname] += Decimal(tot or 0)
    ordered = sorted(by_prod.items(), key=lambda kv: kv[1], reverse=True)[:8]
    return {
        "answer": f"Mahsulotlar reytingi diagrammasi ({label}):",
        "rows": [_row(f"{i+1}. {k}", _som(v)) for i, (k, v) in enumerate(ordered[:6])],
        "chart": {
            "type": "bar",
            "title": f"Top mahsulotlar ({label})",
            "unit": "so‘m",
            "series": [{"label": k[:16], "value": float(round(v, 0))} for k, v in ordered],
        },
    }
