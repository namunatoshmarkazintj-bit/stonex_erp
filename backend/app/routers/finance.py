from datetime import date, datetime, time, timedelta
from decimal import Decimal
import json
import time as time_mod
import urllib.request

from fastapi import APIRouter, Depends, HTTPException, Query, Response
from sqlalchemy import func, select
from sqlalchemy.orm import Session, selectinload

from .. import brand
from .. import models as m
from .. import roles
from ..database import get_db
from ..deps import require_roles
from ..schemas import (
    ExpenseIn,
    ExpenseOut,
    FinanceSummary,
    FinanceTransactionIn,
    FinanceTransactionOut,
    MonthlyComparisonOut,
    MonthStats,
    RevenueBreakdownItem,
)
from ..units import q2

def _utcnow():
    return m.get_server_now()

router = APIRouter(tags=["finance"])
_admin_or_cashier = require_roles(roles.ADMIN, roles.HEAD, roles.CASHIER)
_admin = require_roles(roles.ADMIN)


def _perm(db: Session, user: m.User, key: str) -> bool:
    """Rollar oynasidagi ruxsat (admin va master hamisha ruxsatli: o'zini bloklab qo'ymasin)."""
    if user.role in (roles.ADMIN, roles.MASTER):
        return True
    from .settings import has_permission
    return has_permission(db, user, key)


def _finance_access(db: Session = Depends(get_db), user: m.User = Depends(_admin_or_cashier)) -> m.User:
    """Moliya bo'limi: rollar oynasida «Moliya» o'chirilgan bo'lsa server ham bermaydi."""
    if not _perm(db, user, "finance"):
        raise HTTPException(403, "Moliya bo'limiga ruxsatingiz yo'q")
    return user


def _summary_access(db: Session = Depends(get_db), user: m.User = Depends(_admin_or_cashier)) -> m.User:
    """Qisqa moliya ko'rsatkichlari: Moliya yoki Asosiy oyna ruxsati bilan."""
    if not (_perm(db, user, "finance") or _perm(db, user, "dashboard")):
        raise HTTPException(403, "Moliya bo'limiga ruxsatingiz yo'q")
    return user


def _sum(db: Session, col, *conds) -> Decimal:
    return q2(db.scalar(select(func.coalesce(func.sum(col), 0)).where(*conds)) or 0)


@router.get("/finance/summary", response_model=FinanceSummary)
def summary(
    date_from: date | None = None,
    date_to: date | None = None,
    db: Session = Depends(get_db),
    user: m.User = Depends(_summary_access),
):
    def rng(col):
        c = []
        if date_from:
            c.append(col >= datetime.combine(date_from, time.min))
        if date_to:
            c.append(col <= datetime.combine(date_to, time.max))
        return c

    not_cancelled = m.Sale.status != "cancelled"
    revenue = _sum(db, m.Sale.total, not_cancelled, *rng(m.Sale.created_at))
    cogs = _sum(db, m.Sale.total_cost, not_cancelled, *rng(m.Sale.created_at))
    # Kassaga tushgan pul = to'lovlar - mijozlarga qaytarilgan pul
    refunds = _sum(db, m.Expense.amount, m.Expense.type == "refund", *rng(m.Expense.created_at))
    cash = _sum(db, m.Payment.amount, *rng(m.Payment.created_at)) - refunds
    expenses = _sum(db, m.Expense.amount, m.Expense.type == "expense", *rng(m.Expense.created_at))
    receivables = _sum(db, m.Sale.total - m.Sale.paid, not_cancelled)  # umumiy, davrga bog'liq emas
    gross = revenue - cogs

    # Ombordagi tovarlar qiymati (sotuv narxida va tannarxda)
    from ..services.stock import stock_map
    stocks = stock_map(db)
    products = db.scalars(select(m.Product).where(m.Product.is_active.is_(True))).all()
    stock_value = Decimal(0)
    stock_cost_value = Decimal(0)
    for p in products:
        if p.category and p.category.lower() == "xizmat":
            continue
        stk = stocks.get(p.id, Decimal(0))
        if stk > 0:
            stock_value += (p.price or Decimal(0)) * stk
            stock_cost_value += (p.cost_price or Decimal(0)) * stk

    # Tannarx ko'rish ruxsati bo'lmasa tannarx va undan chiqadigan foyda berilmaydi
    hidden = not _perm(db, user, "view_cost_price")
    zero = Decimal(0)
    return FinanceSummary(
        revenue=revenue,
        cash_collected=cash,
        cogs=zero if hidden else cogs,
        gross_profit=zero if hidden else gross,
        expenses=expenses,
        net_profit=zero if hidden else gross - expenses,
        receivables=receivables,
        stock_value=q2(stock_value),
        stock_cost_value=zero if hidden else q2(stock_cost_value),
        refunds=refunds,
        cost_hidden=hidden,
    )


@router.post("/expenses", response_model=ExpenseOut, status_code=201)
def add_expense(data: ExpenseIn, db: Session = Depends(get_db), user: m.User = Depends(_finance_access)):
    created_at = data.date or _utcnow()
    e = m.Expense(
        category=data.category,
        amount=q2(data.amount),
        note=data.note,
        type=data.type or "expense",
        payment_method=data.payment_method or "cash",
        created_by=user.id,
        created_at=created_at,
    )
    db.add(e)
    db.commit()
    db.refresh(e)
    return e


@router.get("/expenses", response_model=list[ExpenseOut])
def list_expenses(limit: int = 200, db: Session = Depends(get_db), _: m.User = Depends(_finance_access)):
    return db.scalars(select(m.Expense).order_by(m.Expense.id.desc()).limit(min(limit, 1000))).all()


@router.get("/finance/transactions", response_model=list[FinanceTransactionOut])
def list_transactions(
    type: str | None = Query(None, description="income | expense"),
    category: str | None = None,
    date_from: date | None = None,
    date_to: date | None = None,
    limit: int = 300,
    db: Session = Depends(get_db),
    _: m.User = Depends(_finance_access),
):
    """Barcha kirim va chiqim operatsiyalari jurnali."""
    real_type = type if isinstance(type, str) and type in ("income", "expense") else None
    real_cat = category if isinstance(category, str) and category != "Barchasi" else None
    items: list[FinanceTransactionOut] = []

    # 1. Chiqimlar va qo'shimcha kirimlar (Expense jadvalidan)
    stmt_exp = select(m.Expense).options(selectinload(m.Expense.creator).load_only(m.User.full_name))
    if date_from:
        stmt_exp = stmt_exp.where(m.Expense.created_at >= datetime.combine(date_from, time.min))
    if date_to:
        stmt_exp = stmt_exp.where(m.Expense.created_at <= datetime.combine(date_to, time.max))
    if real_type == "expense":
        # Mijozga qaytarilgan pul chiqim emas: u savdo tushumidan ayiriladi (pastda)
        stmt_exp = stmt_exp.where(m.Expense.type == "expense")
    elif real_type == "income":
        stmt_exp = stmt_exp.where(m.Expense.type.in_(("income", "refund")))
    elif real_type:
        stmt_exp = stmt_exp.where(m.Expense.type == real_type)
    if real_cat:
        stmt_exp = stmt_exp.where(m.Expense.category == real_cat)

    expenses = db.scalars(stmt_exp.order_by(m.Expense.created_at.desc()).limit(limit)).all()
    for e in expenses:
        user_name = e.creator.full_name if e.creator else "Boshqaruvchi"
        is_refund = e.type == "refund"
        items.append(
            FinanceTransactionOut(
                id=e.id,
                # Qaytarilgan pul: savdo tushumidan ayiriladigan manfiy kirim
                type="income" if is_refund else (e.type or "expense"),
                category=e.category,
                amount=-e.amount if is_refund else e.amount,
                payment_method=e.payment_method or "cash",
                note=e.note,
                date=e.created_at,
                created_by_name=user_name,
                source="refund" if is_refund else "expense",
            )
        )

    # 2. Savdo tushumlari (Payment jadvalidan faqat income so'ralganda yoki barchasi olinganda)
    if not real_type or real_type == "income":
        stmt_pay = (
            select(m.Payment, m.Sale)
            .join(m.Sale, m.Payment.sale_id == m.Sale.id)
            .options(selectinload(m.Sale.customer).load_only(m.Customer.name))
        )
        if date_from:
            stmt_pay = stmt_pay.where(m.Payment.created_at >= datetime.combine(date_from, time.min))
        if date_to:
            stmt_pay = stmt_pay.where(m.Payment.created_at <= datetime.combine(date_to, time.max))

        payments = db.execute(stmt_pay.order_by(m.Payment.created_at.desc()).limit(limit)).all()
        for p, s in payments:
            cat = "Qarz to‘lovi" if s.note and "qarz" in s.note.lower() else "Savdo tushumi"
            if real_cat and real_cat != cat:
                continue
            cust_name = s.customer.name if s.customer else "Mijoz"
            items.append(
                FinanceTransactionOut(
                    id=100000 + p.id,
                    type="income",
                    category=cat,
                    amount=p.amount,
                    payment_method=p.method or "cash",
                    note=f"Buyurtma #{s.id} ({cust_name})" + (f": {s.note}" if s.note else ""),
                    date=p.created_at,
                    created_by_name="Kassa",
                    source="payment",
                )
            )

    # Tartiblash: sanasi bo'yicha kamayish tartibida
    items.sort(key=lambda x: x.date, reverse=True)
    return items[:limit]


@router.post("/finance/transactions", response_model=FinanceTransactionOut, status_code=201)
def add_transaction(
    data: FinanceTransactionIn,
    db: Session = Depends(get_db),
    user: m.User = Depends(_finance_access),
):
    """Yangi kirim yoki chiqim yozuvini kiritish."""
    created_at = data.date or _utcnow()
    e = m.Expense(
        category=data.category,
        amount=q2(data.amount),
        note=data.note,
        type=data.type,
        payment_method=data.payment_method,
        created_by=user.id,
        created_at=created_at,
    )
    db.add(e)
    db.commit()
    db.refresh(e)

    return FinanceTransactionOut(
        id=e.id,
        type=e.type,
        category=e.category,
        amount=e.amount,
        payment_method=e.payment_method,
        note=e.note,
        date=e.created_at,
        created_by_name=user.full_name,
        source="expense",
    )


@router.delete("/finance/transactions/{expense_id}", status_code=204)
def delete_transaction(expense_id: int, db: Session = Depends(get_db), admin: m.User = Depends(_admin)):
    """Xato kiritilgan kirim/chiqimni o'chirish (faqat admin). Qaytarilgan pul va chek to'lovlari
    bu yerda o'chmaydi: ular chek bilan bog'liq (bekor qilish/tiklash orqali o'zgaradi)."""
    e = db.get(m.Expense, expense_id)
    if e is None:
        raise HTTPException(404, "Yozuv topilmadi")
    if e.type == "refund":
        raise HTTPException(400, "Mijozga qaytarilgan pul chek bilan bog'liq: uni o'chirib bo'lmaydi")
    who = admin.full_name or admin.username
    kind = "Kirim" if e.type == "income" else "Chiqim"
    when = e.created_at.strftime("%d.%m.%Y") if e.created_at else ""
    # Iz qoladi: kim, qachon, qaysi yozuvni o'chirgani
    db.add(m.Notification(
        title=f"{kind} o‘chirildi",
        message=f"{who} o‘chirdi: {e.category} — {e.amount:,.0f} so‘m ({when})".replace(",", " ")
                + (f". Izoh: {e.note}" if e.note else ""),
        kind="warning",
    ))
    db.delete(e)
    db.commit()
    return None


@router.get("/finance/monthly-comparison", response_model=MonthlyComparisonOut)
def monthly_comparison(
    cur_date_from: date | None = None,
    cur_date_to: date | None = None,
    prev_date_from: date | None = None,
    prev_date_to: date | None = None,
    cur_label: str | None = None,
    prev_label: str | None = None,
    db: Session = Depends(get_db),
    user: m.User = Depends(_finance_access),
):
    """Davrlarni (oylik yoki ixtiyoriy tanlangan davr) o'rtasida solishtirish."""
    today = date.today()
    month_names = {
        1: "Yanvar", 2: "Fevral", 3: "Mart", 4: "Aprel",
        5: "May", 6: "Iyun", 7: "Iyul", 8: "Avgust",
        9: "Sentyabr", 10: "Oktyabr", 11: "Noyabr", 12: "Dekabr"
    }

    if cur_date_from and cur_date_to and prev_date_from and prev_date_to:
        c_start, c_end = cur_date_from, cur_date_to
        p_start, p_end = prev_date_from, prev_date_to
        c_label = cur_label or f"{c_start.strftime('%d.%m')} - {c_end.strftime('%d.%m')}"
        p_label = prev_label or f"{p_start.strftime('%d.%m')} - {p_end.strftime('%d.%m')}"
        c_year = c_end.year
        p_year = p_end.year
    else:
        # Default: Joriy oy vs O'tgan oy
        c_start = date(today.year, today.month, 1)
        c_end = today
        c_label = cur_label or month_names[today.month]
        c_year = today.year

        if today.month == 1:
            p_start = date(today.year - 1, 12, 1)
            p_end = date(today.year - 1, 12, 31)
        else:
            p_start = date(today.year, today.month - 1, 1)
            next_month_start = date(today.year, today.month, 1)
            p_end = next_month_start - timedelta(days=1)
        p_label = prev_label or month_names[p_start.month]
        p_year = p_start.year

    def calc_period(s_date: date, e_date: date, m_name: str, yr: int) -> MonthStats:
        cond_sales = [
            m.Sale.created_at >= datetime.combine(s_date, time.min),
            m.Sale.created_at <= datetime.combine(e_date, time.max),
            m.Sale.status != "cancelled",
        ]
        cond_exp = [
            m.Expense.created_at >= datetime.combine(s_date, time.min),
            m.Expense.created_at <= datetime.combine(e_date, time.max),
            m.Expense.type == "expense"
        ]
        rev = _sum(db, m.Sale.total, *cond_sales)
        cogs = _sum(db, m.Sale.total_cost, *cond_sales)
        exp = _sum(db, m.Expense.amount, *cond_exp)
        sales_cnt = db.scalar(select(func.count(m.Sale.id)).where(*cond_sales)) or 0
        total_exp = cogs + exp
        net = rev - total_exp
        return MonthStats(
            month_name=m_name,
            year=yr,
            revenue=rev,
            expenses=total_exp,
            cogs=cogs,
            operational_expenses=exp,
            net_profit=net,
            sales_count=int(sales_cnt)
        )

    cur_stats = calc_period(c_start, c_end, c_label, c_year)
    prev_stats = calc_period(p_start, p_end, p_label, p_year)
    if not _perm(db, user, "view_cost_price"):
        # Tannarx ko'rish ruxsati yo'q: tannarx va foyda berilmaydi, xarajat faqat operatsion
        for st in (cur_stats, prev_stats):
            st.cogs = Decimal(0)
            st.expenses = st.operational_expenses
            st.net_profit = Decimal(0)

    def calc_growth(cur: Decimal, prev: Decimal) -> float:
        if prev == 0:
            return 100.0 if cur > 0 else (0.0 if cur == 0 else -100.0)
        diff = float((cur - prev) / abs(prev) * 100)
        return round(diff, 1)

    rev_growth = calc_growth(cur_stats.revenue, prev_stats.revenue)
    exp_growth = calc_growth(cur_stats.expenses, prev_stats.expenses)
    profit_growth = calc_growth(cur_stats.net_profit, prev_stats.net_profit)

    return MonthlyComparisonOut(
        current=cur_stats,
        previous=prev_stats,
        revenue_growth_percent=rev_growth,
        expense_growth_percent=exp_growth,
        net_profit_growth_percent=profit_growth,
    )


@router.get("/finance/revenue-breakdown", response_model=list[RevenueBreakdownItem])
def revenue_breakdown(
    date_from: date | None = None,
    date_to: date | None = None,
    group_by: str = "categories",
    db: Session = Depends(get_db),
    user: m.User = Depends(_finance_access),
):
    """Nimadan ko'p pul tushdi (Kategoriyalar, mahsulotlar, xizmatlar va to'lov turlari bo'yicha)."""
    conds = [m.Sale.status != "cancelled"]  # bekor qilingan cheklar tushum emas
    if date_from:
        conds.append(m.Sale.created_at >= datetime.combine(date_from, time.min))
    if date_to:
        conds.append(m.Sale.created_at <= datetime.combine(date_to, time.max))

    palette = [
        "#10B981", "#0284C7", "#8B5CF6", "#F59E0B", "#EC4899",
        "#14B8A6", "#6366F1", "#EF4444", "#84CC16", "#64748B",
    ]

    if group_by == "payment":
        sale_stmt = select(m.Sale)
        if conds:
            sale_stmt = sale_stmt.where(*conds)
        sales = db.scalars(sale_stmt).all()
        method_labels = {
            "naqd": ("Naqd pul", "#10B981"),
            "cash": ("Naqd pul", "#10B981"),
            "karta": ("Plastik karta", "#0284C7"),
            "card": ("Plastik karta", "#0284C7"),
            "bank": ("Bank hisobi", "#8B5CF6"),
            "transfer": ("Bank hisobi", "#8B5CF6"),
            "debt": ("Qarz (Nasiya)", "#F59E0B"),
            "nasiya": ("Qarz (Nasiya)", "#F59E0B"),
        }
        buckets: dict[str, dict] = {
            "Naqd pul": {"amount": Decimal(0), "profit": Decimal(0), "count": 0, "color": "#10B981"},
            "Plastik karta": {"amount": Decimal(0), "profit": Decimal(0), "count": 0, "color": "#0284C7"},
            "So‘mda (UZS)": {"amount": Decimal(0), "profit": Decimal(0), "count": 0, "color": "#14B8A6"},
            "Dollarda (USD)": {"amount": Decimal(0), "profit": Decimal(0), "count": 0, "color": "#6366F1"},
            "Qarz (Nasiya)": {"amount": Decimal(0), "profit": Decimal(0), "count": 0, "color": "#F59E0B"},
        }
        total_usd_raw = Decimal(0)
        total_all = Decimal(0)
        sale_ids = [s.id for s in sales]
        payments_by_sale: dict[int, list[m.Payment]] = {}
        if sale_ids:
            all_payments = db.scalars(
                select(m.Payment).where(m.Payment.sale_id.in_(sale_ids))
            ).all()
            for p in all_payments:
                payments_by_sale.setdefault(p.sale_id, []).append(p)

        for idx, s in enumerate(sales):
            amt = s.total or Decimal(0)
            cost = s.total_cost or Decimal(0)
            sale_profit = amt - cost
            total_all += amt
            sale_payments = payments_by_sale.get(s.id, [])
            paid_sum = Decimal(0)
            seen_labels: set[str] = set()

            for p in sale_payments:
                p_amt = p.amount or Decimal(0)
                if p_amt <= 0:
                    continue
                paid_sum += p_amt
                pm = (p.method or "naqd").strip().lower()
                if pm in method_labels:
                    label, color = method_labels[pm]
                else:
                    label = pm.capitalize() if pm else "Boshqa"
                    color = palette[idx % len(palette)]
                if label not in buckets:
                    buckets[label] = {"amount": Decimal(0), "profit": Decimal(0), "count": 0, "color": color}
                buckets[label]["amount"] += p_amt
                if amt > 0:
                    buckets[label]["profit"] += (sale_profit * p_amt / amt)
                if label not in seen_labels:
                    buckets[label]["count"] += 1
                    seen_labels.add(label)

            # Valyuta bo'yicha: So'm (UZS) va Dollar (USD)
            p_uzs = s.paid_uzs or Decimal(0)
            p_usd = s.paid_usd or Decimal(0)
            rate = s.currency_rate or Decimal(1)
            usd_in_uzs = p_usd * rate if p_usd > 0 else Decimal(0)
            if p_uzs <= 0 and p_usd <= 0 and paid_sum > 0:
                p_uzs = paid_sum

            if p_uzs > 0:
                buckets["So‘mda (UZS)"]["amount"] += p_uzs
                if amt > 0:
                    buckets["So‘mda (UZS)"]["profit"] += (sale_profit * p_uzs / amt)
                buckets["So‘mda (UZS)"]["count"] += 1

            if usd_in_uzs > 0:
                total_usd_raw += p_usd
                buckets["Dollarda (USD)"]["amount"] += usd_in_uzs
                if amt > 0:
                    buckets["Dollarda (USD)"]["profit"] += (sale_profit * usd_in_uzs / amt)
                buckets["Dollarda (USD)"]["count"] += 1

            unpaid = amt - paid_sum
            if unpaid > Decimal("0.01") or (not sale_payments and amt > 0):
                rem = unpaid if sale_payments else amt
                label = "Qarz (Nasiya)"
                buckets[label]["amount"] += rem
                if amt > 0:
                    buckets[label]["profit"] += (sale_profit * rem / amt)
                buckets[label]["count"] += 1

        if total_usd_raw > 0:
            usd_val = buckets.pop("Dollarda (USD)")
            usd_str = f"{total_usd_raw:,.2f}".rstrip("0").rstrip(".").replace(",", " ")
            buckets[f"Dollarda (${usd_str})"] = usd_val

        result: list[RevenueBreakdownItem] = []
        for k, v in buckets.items():
            amt = v["amount"]
            pct = float((amt / total_all * 100)) if total_all > 0 else 0.0
            result.append(
                RevenueBreakdownItem(
                    category=k,
                    amount=amt,
                    profit=round(v["profit"], 2),
                    percentage=round(pct, 1),
                    count=v["count"],
                    color_hex=v["color"],
                )
            )
        result.sort(key=lambda x: x.amount, reverse=True)
        if not _perm(db, user, "view_cost_price"):
            for it in result:
                it.profit = Decimal(0)
        return result

    stmt = (
        select(m.SaleItem, m.Product)
        .join(m.Sale, m.SaleItem.sale_id == m.Sale.id)
        .join(m.Product, m.SaleItem.product_id == m.Product.id)
    )
    if conds:
        stmt = stmt.where(*conds)

    rows = db.execute(stmt).all()

    buckets: dict[str, dict] = {}
    if group_by == "categories":
        for std_cat in [
            "Marmar",
            "Kerama granit",
            "Kafel",
            "Tayyor mahsulot",
            "Xomashyo",
            "Qo‘shimcha",
        ]:
            buckets[std_cat] = {"amount": Decimal(0), "profit": Decimal(0), "count": 0}
        db_cats = db.scalars(
            select(m.Product.category)
            .where(m.Product.is_active == True, m.Product.deleted_at.is_(None))  # noqa: E712
            .distinct()
        ).all()
        for c in db_cats:
            c_clean = (c or "").strip()
            if c_clean and c_clean.lower() != "granit" and c_clean not in buckets:
                buckets[c_clean] = {"amount": Decimal(0), "profit": Decimal(0), "count": 0}
    elif group_by == "services":
        for std_srv in [
            "Razmer kesish",
            "Faska ochish",
            "Silliqlash",
            "Chizish",
        ]:
            buckets[std_srv] = {"amount": Decimal(0), "profit": Decimal(0), "count": 0}

    total_all = Decimal(0)
    for item, prod in rows:
        raw_name = (item.product_name or prod.name or "Noma'lum").strip()
        p_name = raw_name.lower()
        raw_cat = (prod.category or "").strip()
        cat = raw_cat.lower()
        is_service = (
            "xizmat" in cat
            or p_name.startswith("razmer kesish")
            or p_name.startswith("faska ochish")
            or p_name.startswith("silliqlash")
            or p_name.startswith("chizish")
        )
        if group_by == "services":
            if not is_service:
                continue
            if p_name.startswith("razmer kesish"):
                key = "Razmer kesish"
            elif p_name.startswith("faska ochish"):
                key = "Faska ochish"
            elif p_name.startswith("silliqlash"):
                key = "Silliqlash"
            elif p_name.startswith("chizish"):
                key = "Chizish"
            else:
                key = raw_name
        elif group_by == "products":
            key = raw_name
        else:  # categories (mahsulot qo'shishdagi kategoriyalar bo'yicha)
            key = raw_cat if raw_cat else ("Xizmatlar" if is_service else "Boshqa")

        item_total = item.line_total or Decimal(0)
        u_cost = item.unit_cost if (item.unit_cost is not None and item.unit_cost > 0) else (prod.cost_price or Decimal(0))
        item_cost = (item.quantity or Decimal(0)) * u_cost
        item_profit = item_total - item_cost

        total_all += item_total
        if key not in buckets:
            buckets[key] = {"amount": Decimal(0), "profit": Decimal(0), "count": 0, "tokens": set(), "product_code": ""}
        buckets[key]["amount"] += item_total
        buckets[key]["profit"] += item_profit
        buckets[key]["count"] += 1
        if group_by == "products" and not buckets[key].get("product_code"):
            p_code = (prod.sku or prod.qr_code or "").strip()
            if p_code:
                buckets[key]["product_code"] = p_code
        for tok in (raw_name, raw_cat, prod.sku or "", prod.qr_code or ""):
            t = tok.strip()
            if t:
                buckets[key].setdefault("tokens", set()).add(t)

    sorted_items = sorted(buckets.items(), key=lambda kv: kv[1]["amount"], reverse=True)
    result: list[RevenueBreakdownItem] = []
    for idx, (k, v) in enumerate(sorted_items):
        amt = v["amount"]
        if group_by in ("categories", "services") or amt > 0 or total_all == 0:
            pct = float((amt / total_all * 100)) if total_all > 0 else 0.0
            result.append(
                RevenueBreakdownItem(
                    category=k,
                    amount=amt,
                    profit=v["profit"],
                    percentage=round(pct, 1),
                    count=v["count"],
                    color_hex=palette[idx % len(palette)],
                    search_text=" ".join(v.get("tokens", ())),
                    product_code=v.get("product_code", ""),
                )
            )
    if not _perm(db, user, "view_cost_price"):
        for it in result:
            it.profit = Decimal(0)
    return result


def _csv_safe(val: object) -> str:
    s = str(val or "").replace(";", " ").replace("\r", " ").replace("\n", " ").strip()
    if s and s[0] in ("=", "+", "-", "@", "\t"):
        return f"'{s}"
    return s


@router.get("/finance/export")
def export_transactions_csv(
    date_from: date | None = None,
    date_to: date | None = None,
    db: Session = Depends(get_db),
    user: m.User = Depends(_finance_access),
):
    """Excel formatidagi CSV hisobot fayli (UTF-8 BOM bilan)."""
    txs = list_transactions(date_from=date_from, date_to=date_to, limit=1000, db=db, _=user)

    lines = [
        f"MOLIYA VA KIRIM-CHIQIM HISOBOTI ({brand.COMPANY_SHORT})",
        f"Eksport vaqti: {datetime.now().strftime('%d.%m.%Y %H:%M')}",
        "",
        "#;Sana;Turi;Kategoriya;To'lov usuli;Summa (so'm);Izoh;Mas'ul",
    ]

    total_in = Decimal(0)
    total_out = Decimal(0)

    for i, t in enumerate(txs, 1):
        dt_str = t.date.strftime("%d.%m.%Y %H:%M")
        t_type = "Kirim" if t.type == "income" else "Chiqim"
        method_str = "Naqd" if t.payment_method == "cash" else ("Karta" if t.payment_method == "card" else "Bank")
        clean_cat = _csv_safe(t.category)
        clean_note = _csv_safe(t.note)
        clean_author = _csv_safe(t.created_by_name)
        lines.append(f"{i};{dt_str};{t_type};{clean_cat};{method_str};{int(t.amount)};{clean_note};{clean_author}")

        if t.type == "income":
            total_in += t.amount
        else:
            total_out += t.amount

    lines.append("")
    lines.append("MOLIYAVIY XULOSA:")
    lines.append(f"Jami Kirim;{int(total_in)} so'm")
    lines.append(f"Jami Chiqim;{int(total_out)} so'm")
    lines.append(f"Sof Foyda;{int(total_in - total_out)} so'm")

    # UTF-8 with BOM (\ufeff) allows Microsoft Excel to open without UTF-8 encoding problems
    csv_content = "\ufeff" + "\r\n".join(lines)
    filename = f"{brand.ID}_moliya_{datetime.now().strftime('%Y_%m_%d')}.csv"

    return Response(
        content=csv_content,
        media_type="text/csv; charset=utf-8",
        headers={"Content-Disposition": f'attachment; filename="{filename}"'},
    )


_cbu_cache = {
    "rate": 12023.0,
    "diff": "0.00",
    "date": "",
    "updated_at": 0.0,
}


@router.get("/finance/currency-rate")
def get_currency_rate():
    """Markaziy bank (CBU) rasmiy AQSH dollari kursini olish (10 daqiqa keshlash bilan)"""
    now = time_mod.time()
    if now - _cbu_cache["updated_at"] < 600 and _cbu_cache["rate"] > 0:
        return _cbu_cache

    try:
        req = urllib.request.Request(
            "https://cbu.uz/uz/arkhiv-kursov-valyut/json/",
            headers={"User-Agent": "NamunaKafelERP/1.0"}
        )
        with urllib.request.urlopen(req, timeout=4) as resp:
            data = json.loads(resp.read().decode("utf-8"))
            for row in data:
                if row.get("Ccy") == "USD":
                    _cbu_cache["rate"] = float(row.get("Rate", 12023.0))
                    _cbu_cache["diff"] = str(row.get("Diff", "0.00"))
                    _cbu_cache["date"] = str(row.get("Date", ""))
                    _cbu_cache["updated_at"] = now
                    break
    except Exception:
        pass

    return _cbu_cache
