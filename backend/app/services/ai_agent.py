"""Phase 4 — Autonomous AI Agent, Task Automation, Proactive Notifications, Smart Business Advisor, Audit & Error Recovery."""
from __future__ import annotations

import hashlib
import json
import re
from datetime import datetime, timedelta
from decimal import Decimal
from typing import Any

from sqlalchemy import func, select
from sqlalchemy.orm import Session

from .. import models as m
from . import ai_events
from .namuna_ai import NamunaAI, due_date, row, som
from .sales import is_service_product

LEVEL_READ_ONLY = 1
LEVEL_CONFIRMATION = 2
LEVEL_LIMITED_AUTONOMY = 3

LEVEL_LABELS = {
    1: "LEVEL 1 — Faqat o‘qish (READ ONLY)",
    2: "LEVEL 2 — Tasdiq bilan (CONFIRMATION REQUIRED)",
    3: "LEVEL 3 — Cheklangan avtonomiya (LIMITED AUTONOMY)",
}

AUTONOMY_KEY = "ai_autonomy_level"
VALID_SCHEDULES = ("once", "daily", "weekly", "monthly", "conditional")
SENSITIVE_TOOLS = {"create_sale", "register_payment", "cancel_sale", "add_product", "update_product", "update_customer"}


def _now() -> datetime:
    return m.get_server_now()


def _norm(s: str) -> str:
    s = (s or "").lower()
    for ch in ("'", "‘", "’", "ʻ", "ʼ", "`"):
        s = s.replace(ch, "")
    return re.sub(r"\s+", " ", s).strip()


# ---------------------------------------------------------------- 1. AUTONOMY LEVELS
def get_autonomy_level(db: Session) -> int:
    s = db.get(m.AppSetting, AUTONOMY_KEY)
    try:
        lvl = int(s.value) if s else LEVEL_CONFIRMATION
        return lvl if lvl in LEVEL_LABELS else LEVEL_CONFIRMATION
    except (ValueError, TypeError):
        return LEVEL_CONFIRMATION


def set_autonomy_level(db: Session, level: int) -> dict[str, Any]:
    if level not in LEVEL_LABELS:
        raise ValueError("Mustaqillik darajasi 1, 2 yoki 3 bo‘lishi kerak")
    s = db.get(m.AppSetting, AUTONOMY_KEY)
    if s is None:
        db.add(m.AppSetting(key=AUTONOMY_KEY, value=str(level)))
    else:
        s.value = str(level)
    db.commit()
    return {"level": level, "label": LEVEL_LABELS[level]}


# ---------------------------------------------------------------- 2. AI AUDIT LOG
def record_audit(
    db: Session,
    *,
    user: m.User | None,
    command: str,
    function_name: str,
    autonomy_level: int,
    status: str = "ok",
    changed_data: Any = None,
    result_summary: str | None = None,
    error: str | None = None,
    approved_by: m.User | None = None,
    task_id: int | None = None,
    idempotency_key: str | None = None,
) -> m.AiAuditLog:
    entry = m.AiAuditLog(
        user_id=user.id if user else None,
        user_name=(user.full_name or user.username) if user else "Tizim",
        command=command[:1000],
        function_name=function_name[:64],
        autonomy_level=autonomy_level,
        changed_data_json=json.dumps(changed_data, ensure_ascii=False, default=str) if changed_data is not None else None,
        status=status[:24],
        result_summary=result_summary[:2000] if result_summary else None,
        error=error[:1000] if error else None,
        approved_by_id=approved_by.id if approved_by else None,
        approved_by_name=(approved_by.full_name or approved_by.username) if approved_by else None,
        task_id=task_id,
        idempotency_key=idempotency_key,
    )
    db.add(entry)
    db.flush()
    return entry


def list_audit_logs(db: Session, limit: int = 100) -> list[dict[str, Any]]:
    rows = db.scalars(
        select(m.AiAuditLog).order_by(m.AiAuditLog.id.desc()).limit(max(1, min(limit, 500)))
    ).all()
    out = []
    for r in rows:
        changed = None
        if r.changed_data_json:
            try:
                changed = json.loads(r.changed_data_json)
            except ValueError:
                changed = r.changed_data_json
        out.append({
            "id": r.id,
            "user_id": r.user_id,
            "user_name": r.user_name,
            "command": r.command,
            "function_name": r.function_name,
            "autonomy_level": r.autonomy_level,
            "changed_data": changed,
            "status": r.status,
            "result_summary": r.result_summary,
            "error": r.error,
            "approved_by_name": r.approved_by_name,
            "task_id": r.task_id,
            "idempotency_key": r.idempotency_key,
            "created_at": r.created_at.isoformat() if r.created_at else None,
        })
    return out


# ---------------------------------------------------------------- 3. MULTI-STEP DECOMPOSITION & EXECUTION
def decompose_command(command: str) -> list[str]:
    """Murakkab o'zbekcha buyruqni ketma-ket kichik vazifalarga ajratadi."""
    raw = (command or "").strip()
    if not raw:
        return []
    # Ajratuvchilar: vergul, nuqta-vergul, "va", "hamda", "keyin", "so'ng", "-ib,"
    parts = re.split(
        r"\s*(?:[;]|,(?!\s*(?:narx\w*|tannarx\w*|olcham\w*|o['‘’]lcham\w*|qoldiq\w*|sabab\w*|birlik\w*)\b)\s*(?:va\s+|hamda\s+|keyin\s+|song\s+)?|\b(?:va|hamda|keyin|so['‘’]?ng)\b)\s*",
        raw,
        flags=re.I,
    )
    cleaned: list[str] = []
    for p in parts:
        p = p.strip(" .,!?")
        if len(p) >= 3:
            cleaned.append(p)
    return cleaned or [raw]


def _customer_context_from_text(db: Session, text: str) -> m.Customer | None:
    t = _norm(text)
    custs = db.scalars(select(m.Customer)).all()
    best: tuple[int, m.Customer] | None = None
    for c in custs:
        tokens = [tok for tok in re.findall(r"[a-z0-9]{3,}", _norm(c.name))]
        if not tokens:
            continue
        hits = sum(1 for tok in tokens if tok in t)
        if hits >= 1 and (best is None or hits > best[0]):
            best = (hits, c)
    return best[1] if best else None


def _run_customer_step(db: Session, customer: m.Customer, clause: str) -> dict[str, Any]:
    """Mijozning oxirgi savdolari, qarzi yoki to'lov muddatini aniq qaytaradi."""
    c_norm = _norm(clause)
    sales = db.scalars(
        select(m.Sale)
        .where(m.Sale.customer_id == customer.id, m.Sale.status != "cancelled")
        .order_by(m.Sale.created_at.desc(), m.Sale.id.desc())
    ).all()
    if "muddat" in c_norm:
        debts = [s for s in sales if Decimal(s.total or 0) > Decimal(s.paid or 0)]
        if not debts:
            return {
                "answer": f"{customer.name}ning ochiq qarzi yo‘q.",
                "rows": [],
                "tool": "get_customer_due_dates",
                "understood": True,
            }
        rows_out = []
        for s in debts[:5]:
            due = due_date(s.note)
            rem = Decimal(s.total or 0) - Decimal(s.paid or 0)
            rows_out.append(row(
                f"Chek #{s.id}",
                som(rem),
                f"Muddat: {due:%d.%m.%Y}" if due else "Muddat belgilanmagan",
            ))
        return {
            "answer": f"{customer.name} bo‘yicha to‘lov muddatlari ({len(debts)} ta qarzli chek):",
            "rows": rows_out,
            "tool": "get_customer_due_dates",
            "understood": True,
        }
    if "savdo" in c_norm or "xarid" in c_norm or "oxirgi" in c_norm:
        if not sales:
            return {"answer": f"{customer.name}da savdolar topilmadi.", "rows": [], "tool": "get_customer_sales", "understood": True}
        rows_out = [
            row(f"Chek #{s.id} ({s.created_at:%d.%m.%Y})", som(s.total), f"To‘langan: {som(s.paid)}")
            for s in sales[:5]
        ]
        return {
            "answer": f"{customer.name}ning oxirgi {min(len(sales), 5)} ta savdosi:",
            "rows": rows_out,
            "tool": "get_customer_sales",
            "understood": True,
        }
    # Qarz
    total_debt = sum((max(Decimal(s.total or 0) - Decimal(s.paid or 0), Decimal(0)) for s in sales), Decimal(0))
    return {
        "answer": f"{customer.name}ning jami qarzi: {som(total_debt)}.",
        "rows": [row("Jami qarz", som(total_debt))],
        "tool": "get_customer_debt",
        "understood": True,
    }


def run_multistep(
    db: Session,
    user: m.User | None,
    command: str,
    *,
    autonomy_level: int | None = None,
    task_id: int | None = None,
    idempotency_key: str | None = None,
) -> dict[str, Any]:
    """Murakkab buyruqni bosqichlarga bo'lib bajaradi va Audit Log ga yozadi."""
    lvl = autonomy_level if autonomy_level in LEVEL_LABELS else get_autonomy_level(db)
    steps_text = decompose_command(command)
    active_customer = _customer_context_from_text(db, command)

    step_results: list[dict[str, Any]] = []
    combined_rows: list[dict[str, Any]] = []
    answer_parts: list[str] = []
    pending_actions: list[dict[str, Any]] = []
    blocked_tools: list[str] = []

    ai = NamunaAI(db, user=user)
    for idx, clause in enumerate(steps_text, start=1):
        c_norm = _norm(clause)
        if active_customer and any(w in c_norm for w in ("savdo", "qarz", "muddat", "oxirgi")) and _customer_context_from_text(db, clause) is None:
            res = _run_customer_step(db, active_customer, clause)
        elif active_customer and any(w in c_norm for w in ("muddat", "oxirgi savdo")):
            res = _run_customer_step(db, active_customer, clause)
        else:
            res = ai.ask(clause)

        tool_name = res.get("tool") or "analyze"
        action = res.get("action")
        step_status = "ok"

        # Autonomy level nazorati:
        if action and tool_name in SENSITIVE_TOOLS:
            if lvl == LEVEL_READ_ONLY:
                # LEVEL 1: o'zgartirish taqiqlangan
                act_obj = db.get(m.AiAction, action["id"])
                if act_obj and act_obj.status == "pending":
                    act_obj.status = "cancelled"
                    db.flush()
                action = None
                step_status = "blocked"
                blocked_tools.append(tool_name)
                res["answer"] = f"[LEVEL 1 READ-ONLY] «{tool_name}» amali bloklandi — faqat o‘qish rejimi faol."
            else:
                # LEVEL 2 & LEVEL 3: moliyaviy va o'zgartiruvchi amallar tasdiq kutadi
                step_status = "pending_confirm"
                pending_actions.append(action)

        step_results.append({
            "step": idx,
            "clause": clause,
            "tool": tool_name,
            "status": step_status,
            "answer": res.get("answer") or "",
            "rows": res.get("rows") or [],
            "action": action,
        })
        answer_parts.append(f"{idx}) {res.get('answer') or ''}")
        for r in (res.get("rows") or [])[:4]:
            combined_rows.append(r)

    overall_status = "blocked" if blocked_tools and len(blocked_tools) == len(step_results) else (
        "pending_confirm" if pending_actions else "ok"
    )
    summary_text = "\n\n".join(answer_parts)

    audit = record_audit(
        db,
        user=user,
        command=command,
        function_name=",".join(s["tool"] for s in step_results)[:64],
        autonomy_level=lvl,
        status=overall_status,
        changed_data={"steps": [s["clause"] for s in step_results], "pending_actions": [a["id"] for a in pending_actions]},
        result_summary=summary_text,
        approved_by=user if overall_status == "ok" and lvl == LEVEL_LIMITED_AUTONOMY else None,
        task_id=task_id,
        idempotency_key=idempotency_key,
    )
    db.commit()

    return {
        "command": command,
        "autonomy_level": lvl,
        "autonomy_label": LEVEL_LABELS[lvl],
        "status": overall_status,
        "steps_count": len(step_results),
        "steps": step_results,
        "answer": summary_text,
        "rows": combined_rows[:12],
        "pending_actions": pending_actions,
        "audit_id": audit.id,
    }


# ---------------------------------------------------------------- 4. PROACTIVE NOTIFICATIONS (6 EVENT TYPES)
def proactive_scan(db: Session, *, force: bool = False) -> dict[str, Any]:
    """6 turdagi muhim hodisalarni tekshiradi va Notification(kind='ai_alert') yaratadi."""
    now = _now()
    today = now.date()
    seen = [] if force else ai_events._seen(db)
    seen_set = set(seen)
    alerts: list[dict[str, str]] = []

    def _emit(key: str, category: str, title: str, msg: str, severity: str = "warning"):
        alerts.append({"key": key, "category": category, "title": title, "message": msg, "severity": severity})
        if key not in seen_set:
            ai_events._notify(db, title, msg)
            seen.append(key)
            seen_set.add(key)

    # 1. Mahsulot qoldig'i kamaydi / tugadi
    products = db.scalars(
        select(m.Product).where(m.Product.is_active.is_(True), m.Product.deleted_at.is_(None))
    ).all()
    for p in products:
        if is_service_product(p):
            continue
        limit = Decimal(p.min_stock) if p.min_stock is not None else Decimal(15)
        st = Decimal(p.stock or 0)
        if st <= 0:
            _emit(f"low:{p.id}:zero:{today}", "low_stock", f"Namuna AI: {p.name} tugadi",
                  f"«{p.name}» omborda qolmadi (0 {p.unit}). Qayta ishlab chiqarish yoki xarid tavsiya etiladi.", "high")
        elif st <= limit:
            _emit(f"low:{p.id}:min:{today}", "low_stock", f"Namuna AI: {p.name} kam qoldi",
                  f"«{p.name}» qoldig‘i {st} {p.unit} (eng kam me'yor: {limit} {p.unit}).", "medium")

    # 2. Mijozning qarz muddati o'tdi & 5. To'lov amalga oshirilmadi
    debt_sales = db.scalars(
        select(m.Sale).where(m.Sale.status != "cancelled", m.Sale.paid < m.Sale.total)
    ).all()
    for s in debt_sales:
        due = due_date(s.note)
        rem = Decimal(s.total or 0) - Decimal(s.paid or 0)
        who = s.customer.name if s.customer else "Nomsiz mijoz"
        if due and due < today:
            days_late = (today - due).days
            _emit(f"overdue:{s.id}:{today}", "overdue_debt",
                  f"Namuna AI: muddati o‘tgan qarz (#{s.id})",
                  f"{who}: chek #{s.id} bo‘yicha {som(rem)} qarz muddati {days_late} kun o‘tgan ({due:%d.%m.%Y}).", "high")
        elif Decimal(s.paid or 0) == 0 and s.created_at and (now - s.created_at).days >= 3:
            _emit(f"unpaid:{s.id}:{today}", "unpaid_payment",
                  f"Namuna AI: to‘lov amalga oshirilmadi (#{s.id})",
                  f"{who}: chek #{s.id} ({som(rem)}) bo‘yicha hali umuman to‘lov kiritilmagan.", "medium")

    # 3. Savdo hajmi keskin tushdi (oxirgi 7 kun vs undan oldingi 7 kun)
    d_7 = now - timedelta(days=7)
    d_14 = now - timedelta(days=14)
    recent_sales = db.scalar(
        select(func.coalesce(func.sum(m.Sale.total), 0)).where(m.Sale.status == "completed", m.Sale.created_at >= d_7)
    ) or Decimal(0)
    prev_sales = db.scalar(
        select(func.coalesce(func.sum(m.Sale.total), 0)).where(
            m.Sale.status == "completed", m.Sale.created_at >= d_14, m.Sale.created_at < d_7
        )
    ) or Decimal(0)
    if Decimal(prev_sales) > 0 and Decimal(recent_sales) < Decimal(prev_sales) * Decimal("0.6"):
        drop_pct = int(round((1 - float(recent_sales) / float(prev_sales)) * 100))
        _emit(f"drop:{today}", "sales_drop",
              f"Namuna AI: savdo {drop_pct}% ga tushdi",
              f"Oxirgi 7 kunlik savdo ({som(recent_sales)}) avvalgi 7 kunga ({som(prev_sales)}) nisbatan {drop_pct}% kam.", "high")

    # 4. Omborda tafovut aniqlandi (Product.stock != SUM(StockMovement.qty_delta))
    mv_sums = dict(
        db.execute(select(m.StockMovement.product_id, func.coalesce(func.sum(m.StockMovement.qty_delta), 0)).group_by(m.StockMovement.product_id)).all()
    )
    for p in products:
        if is_service_product(p):
            continue
        expected = Decimal(mv_sums.get(p.id, 0) or 0)
        actual = Decimal(p.stock or 0)
        if abs(expected - actual) > Decimal("0.01"):
            _emit(f"disc:{p.id}:{today}", "stock_discrepancy",
                  f"Namuna AI: ombor tafovuti ({p.name})",
                  f"«{p.name}» joriy qoldig‘i ({actual}) harakatlar yig‘indisidan ({expected}) farq qilmoqda.", "high")

    # 6. Muhim operatsiya xatolik bilan yakunlandi
    failed_actions = db.scalars(
        select(m.AiAction).where(m.AiAction.status == "failed").order_by(m.AiAction.id.desc()).limit(5)
    ).all()
    for fa in failed_actions:
        _emit(f"fail_act:{fa.id}", "failed_operation",
              f"Namuna AI: amal xatolik bilan tugadi (#{fa.id})",
              f"«{fa.summary}» bajarilmadi: {fa.error or 'noma’lum xato'}.", "high")

    failed_tasks = db.scalars(
        select(m.AiAutomationTask).where(m.AiAutomationTask.last_status == "error").limit(5)
    ).all()
    for ft in failed_tasks:
        _emit(f"fail_task:{ft.id}:{today}", "failed_operation",
              f"Namuna AI: avtomatik vazifa xatosi ({ft.title})",
              f"«{ft.title}» vazifasida xato: {ft.last_error or 'noma’lum xato'}.", "high")

    ai_events._remember(db, seen)
    db.commit()
    return {"alerts_count": len(alerts), "alerts": alerts}


# ---------------------------------------------------------------- 5. SMART BUSINESS ADVISOR
def business_advisor(db: Session) -> dict[str, Any]:
    """Korxona rahbari uchun real ma'lumotlarga asoslangan 5 yo'nalishda biznes maslahat."""
    now = _now()
    today = now.date()
    d30 = now - timedelta(days=30)

    products = db.scalars(
        select(m.Product).where(m.Product.is_active.is_(True), m.Product.deleted_at.is_(None))
    ).all()
    prod_map = {p.id: p for p in products}

    # Oxirgi 30 kundagi savdo statistikasi (mahsulot bo'yicha)
    item_stats = db.execute(
        select(
            m.SaleItem.product_id,
            func.coalesce(func.sum(m.SaleItem.quantity), 0).label("qty"),
            func.coalesce(func.sum(m.SaleItem.line_total), 0).label("rev"),
            func.coalesce(func.sum(m.SaleItem.unit_cost * m.SaleItem.quantity), 0).label("cost"),
        )
        .join(m.Sale, m.Sale.id == m.SaleItem.sale_id)
        .where(m.Sale.status == "completed", m.Sale.created_at >= d30)
        .group_by(m.SaleItem.product_id)
    ).all()

    produce_more = []
    top_profit = []
    for pid, q, rev, cost in item_stats:
        p = prod_map.get(pid)
        if not p or is_service_product(p):
            continue
        profit = Decimal(rev or 0) - Decimal(cost or 0)
        st = Decimal(p.stock or 0)
        limit = Decimal(p.min_stock) if p.min_stock is not None else Decimal(15)
        if Decimal(q or 0) > 0 and st <= limit * Decimal("1.5"):
            produce_more.append({
                "product_id": p.id, "name": p.name, "sold_30d": float(q), "stock": float(st),
                "advice": f"«{p.name}» 30 kunda {q} {p.unit} sotilgan, qoldiq esa {st} {p.unit} — ishlab chiqarishni oshirish tavsiya etiladi.",
            })
        top_profit.append({
            "product_id": p.id, "name": p.name, "revenue": float(rev or 0), "profit": float(profit),
            "advice": f"«{p.name}» dan sof foyda {som(profit)} (tushum {som(rev)}).",
        })

    produce_more.sort(key=lambda x: x["sold_30d"], reverse=True)
    top_profit.sort(key=lambda x: x["profit"], reverse=True)

    # Qayta buyurtma
    reorder = []
    for p in products:
        if is_service_product(p):
            continue
        limit = Decimal(p.min_stock) if p.min_stock is not None else Decimal(15)
        st = Decimal(p.stock or 0)
        if st <= limit:
            reorder.append({
                "product_id": p.id, "name": p.name, "stock": float(st), "min_stock": float(limit),
                "advice": f"«{p.name}» qoldig‘i {st} {p.unit} (me'yor {limit} {p.unit}) — qayta buyurtma/kirim kerak.",
            })

    # Ehtiyot bo'lish kerak bo'lgan mijozlar (muddati o'tgan yoki katta qarz)
    debt_sales = db.scalars(
        select(m.Sale).where(m.Sale.status != "cancelled", m.Sale.paid < m.Sale.total)
    ).all()
    cust_risk: dict[int, dict[str, Any]] = {}
    for s in debt_sales:
        if not s.customer_id:
            continue
        rem = Decimal(s.total or 0) - Decimal(s.paid or 0)
        due = due_date(s.note)
        overdue = bool(due and due < today)
        entry = cust_risk.setdefault(s.customer_id, {
            "customer_id": s.customer_id,
            "name": s.customer.name if s.customer else f"Mijoz #{s.customer_id}",
            "debt": Decimal(0),
            "overdue_count": 0,
        })
        entry["debt"] += rem
        if overdue:
            entry["overdue_count"] += 1
    risky_customers = sorted(cust_risk.values(), key=lambda x: (x["overdue_count"], x["debt"]), reverse=True)[:5]
    for rc in risky_customers:
        rc["debt_num"] = float(rc["debt"])
        rc["advice"] = (
            f"{rc['name']}: jami qarz {som(rc['debt'])}"
            + (f" ({rc['overdue_count']} ta muddati o‘tgan chek) — yangi nasiya berishdan oldin to‘lovni undirish tavsiya etiladi."
               if rc["overdue_count"] else " — to‘lov grafigini nazorat qiling.")
        )
        rc["debt"] = str(rc["debt"])

    # Xarajatlarni kamaytirish
    exp_rows = db.execute(
        select(m.Expense.category, func.coalesce(func.sum(m.Expense.amount), 0).label("amt"))
        .where(m.Expense.type == "expense", m.Expense.created_at >= d30)
        .group_by(m.Expense.category)
        .order_by(func.sum(m.Expense.amount).desc())
    ).all()
    total_exp = sum((Decimal(a or 0) for _, a in exp_rows), Decimal(0))
    cost_reduction = []
    for cat, amt in exp_rows[:4]:
        share = int(round(float(Decimal(amt or 0) / total_exp * 100))) if total_exp > 0 else 0
        cost_reduction.append({
            "category": cat or "Boshqa",
            "amount": float(amt or 0),
            "share_pct": share,
            "advice": f"«{cat or 'Boshqa'}» xarajati {som(amt)} ({share}%) — optimallashtirish uchun asosiy yo‘nalish.",
        })

    rows = []
    for item in produce_more[:2]:
        rows.append(row("Ko‘proq ishlab chiqarish", item["name"], item["advice"]))
    for item in reorder[:2]:
        rows.append(row("Qayta buyurtma", item["name"], item["advice"]))
    for item in risky_customers[:2]:
        rows.append(row("Ehtiyot bo‘lish (mijoz)", item["name"], item["advice"]))
    for item in top_profit[:2]:
        rows.append(row("Eng foydali mahsulot", item["name"], item["advice"]))
    for item in cost_reduction[:2]:
        rows.append(row("Xarajatni kamaytirish", item["category"], item["advice"]))

    return {
        "produce_more": produce_more[:5],
        "reorder": reorder[:5],
        "risky_customers": risky_customers,
        "top_profit_products": top_profit[:5],
        "cost_reduction": cost_reduction,
        "rows": rows,
        "answer": (
            f"Biznes tahlil tayyor: {len(produce_more)} ta ishlab chiqarish tavsiyasi, "
            f"{len(reorder)} ta qayta buyurtma, {len(risky_customers)} ta nazoratdagi mijoz, "
            f"{len(top_profit)} ta foydali mahsulot va {len(cost_reduction)} ta xarajat yo‘nalishi aniqlandi."
        ),
    }


# ---------------------------------------------------------------- 6. TASK AUTOMATION & ERROR RECOVERY
def _next_run(schedule_type: str, from_dt: datetime) -> datetime | None:
    if schedule_type == "once":
        return None
    if schedule_type == "daily":
        return from_dt + timedelta(days=1)
    if schedule_type == "weekly":
        return from_dt + timedelta(days=7)
    if schedule_type == "monthly":
        return from_dt + timedelta(days=30)
    if schedule_type == "conditional":
        return from_dt + timedelta(minutes=15)
    return None


def _check_condition(db: Session, cond_json: str | None) -> tuple[bool, str]:
    if not cond_json:
        return True, "Shartsiz"
    try:
        cond = json.loads(cond_json)
    except ValueError:
        return False, "Shart JSON formati noto‘g‘ri"
    metric = cond.get("metric")
    threshold = Decimal(str(cond.get("threshold", 15)))
    if metric == "low_stock":
        cnt = db.scalar(
            select(func.count(m.Product.id)).where(
                m.Product.is_active.is_(True), m.Product.deleted_at.is_(None), m.Product.stock <= threshold
            )
        ) or 0
        return cnt > 0, f"Kam qoldiq: {cnt} ta mahsulot"
    if metric == "overdue_debt":
        today = _now().date()
        sales = db.scalars(select(m.Sale).where(m.Sale.status != "cancelled", m.Sale.paid < m.Sale.total)).all()
        cnt = sum(1 for s in sales if (due_date(s.note) and due_date(s.note) < today))
        return cnt > 0, f"Muddati o‘tgan qarzlar: {cnt} ta"
    if metric == "failed_action":
        cnt = db.scalar(select(func.count(m.AiAction.id)).where(m.AiAction.status == "failed")) or 0
        return cnt > 0, f"Xatoli amallar: {cnt} ta"
    return True, f"Shart: {metric}"


def task_out(t: m.AiAutomationTask) -> dict[str, Any]:
    cond = None
    if t.condition_json:
        try:
            cond = json.loads(t.condition_json)
        except ValueError:
            cond = t.condition_json
    return {
        "id": t.id,
        "title": t.title,
        "command": t.command,
        "schedule_type": t.schedule_type,
        "condition": cond,
        "autonomy_level": t.autonomy_level,
        "is_active": t.is_active,
        "last_run_at": t.last_run_at.isoformat() if t.last_run_at else None,
        "next_run_at": t.next_run_at.isoformat() if t.next_run_at else None,
        "last_status": t.last_status,
        "last_result": t.last_result,
        "last_error": t.last_error,
        "run_count": t.run_count,
        "created_at": t.created_at.isoformat() if t.created_at else None,
    }


def create_task(
    db: Session,
    user: m.User,
    *,
    title: str,
    command: str,
    schedule_type: str = "daily",
    condition: dict | None = None,
    autonomy_level: int = LEVEL_LIMITED_AUTONOMY,
) -> m.AiAutomationTask:
    if schedule_type not in VALID_SCHEDULES:
        raise ValueError(f"Noto‘g‘ri jadval turi: {schedule_type}")
    if autonomy_level not in LEVEL_LABELS:
        autonomy_level = LEVEL_CONFIRMATION
    now = _now()
    t = m.AiAutomationTask(
        user_id=user.id,
        user_name=user.full_name or user.username,
        title=title.strip()[:160],
        command=command.strip(),
        schedule_type=schedule_type,
        condition_json=json.dumps(condition, ensure_ascii=False) if condition else None,
        autonomy_level=autonomy_level,
        is_active=True,
        next_run_at=now,
        last_status="idle",
    )
    db.add(t)
    db.commit()
    db.refresh(t)
    return t


def run_task(db: Session, user: m.User | None, task_id: int, *, idempotency_key: str | None = None) -> dict[str, Any]:
    t = db.get(m.AiAutomationTask, task_id)
    if t is None:
        raise ValueError("Vazifa topilmadi")

    now = _now()
    idem = idempotency_key or hashlib.sha256(
        f"task:{t.id}:{t.run_count}:{now.strftime('%Y%m%d%H%M')}".encode()
    ).hexdigest()[:32]

    # Error recovery / duplicate check: agar bir xil idempotency_key allaqachon bajarilgan bo'lsa qayta bajarmaydi
    dup = db.scalar(
        select(m.AiAuditLog).where(m.AiAuditLog.idempotency_key == idem, m.AiAuditLog.status == "ok")
    )
    if dup is not None:
        return {"task": task_out(t), "status": "skipped", "reason": "Takrorlanishning oldi olindi (allaqachon bajarilgan)."}

    if t.schedule_type == "conditional":
        met, cond_msg = _check_condition(db, t.condition_json)
        if not met:
            t.last_run_at = now
            t.next_run_at = _next_run(t.schedule_type, now)
            t.last_status = "skipped"
            t.last_result = f"Shart bajarilmadi: {cond_msg}"
            db.commit()
            return {"task": task_out(t), "status": "skipped", "reason": cond_msg}

    try:
        cmd_norm = _norm(t.command)
        if "proaktiv" in cmd_norm or "ogohlantirish" in cmd_norm:
            scan = proactive_scan(db, force=False)
            res_text = f"Proaktiv tekshiruv: {scan['alerts_count']} ta hodisa."
            status = "ok"
            record_audit(db, user=user, command=t.command, function_name="proactive_scan",
                         autonomy_level=t.autonomy_level, status="ok", result_summary=res_text,
                         approved_by=user, task_id=t.id, idempotency_key=idem)
        elif "maslahat" in cmd_norm or "advisor" in cmd_norm:
            adv = business_advisor(db)
            res_text = adv["answer"]
            status = "ok"
            record_audit(db, user=user, command=t.command, function_name="business_advisor",
                         autonomy_level=t.autonomy_level, status="ok", result_summary=res_text,
                         approved_by=user, task_id=t.id, idempotency_key=idem)
        else:
            out = run_multistep(db, user, t.command, autonomy_level=t.autonomy_level, task_id=t.id, idempotency_key=idem)
            res_text = out["answer"]
            status = out["status"]

        t.last_run_at = now
        t.next_run_at = _next_run(t.schedule_type, now)
        if t.schedule_type == "once":
            t.is_active = False
        t.last_status = status
        t.last_result = res_text[:2000]
        t.last_error = None
        t.run_count = (t.run_count or 0) + 1
        t.idempotency_key = idem
        db.commit()
        return {"task": task_out(t), "status": status, "result": res_text}
    except Exception as e:
        db.rollback()
        t = db.get(m.AiAutomationTask, task_id)
        t.last_run_at = now
        t.last_status = "error"
        t.last_error = str(e)[:1000]
        record_audit(db, user=user, command=t.command, function_name="run_task",
                     autonomy_level=t.autonomy_level, status="error", error=str(e),
                     task_id=t.id, idempotency_key=idem)
        db.commit()
        return {"task": task_out(t), "status": "error", "error": str(e)}


def run_due_tasks(db: Session, user: m.User | None) -> dict[str, Any]:
    now = _now()
    due = db.scalars(
        select(m.AiAutomationTask).where(
            m.AiAutomationTask.is_active.is_(True),
            (m.AiAutomationTask.next_run_at.is_(None)) | (m.AiAutomationTask.next_run_at <= now),
        )
    ).all()
    results = [run_task(db, user, t.id) for t in due]
    return {"ran_count": len(results), "results": results}


def get_recovery_report(db: Session) -> dict[str, Any]:
    """Bajarilmagan / xatoli vazifa va amallarni aniqlab, sababini tushuntiradi."""
    failed_tasks = db.scalars(
        select(m.AiAutomationTask).where(m.AiAutomationTask.last_status == "error").order_by(m.AiAutomationTask.id.desc())
    ).all()
    failed_actions = db.scalars(
        select(m.AiAction).where(m.AiAction.status.in_(("failed", "expired"))).order_by(m.AiAction.id.desc()).limit(20)
    ).all()
    return {
        "failed_tasks": [
            {
                "task_id": t.id,
                "title": t.title,
                "error": t.last_error or "Noma'lum xato",
                "explanation": f"«{t.title}» vazifasi xatolik bilan to‘xtagan: {t.last_error or 'sabab ko‘rsatilmagan'}. Qayta urinishda takrorlanish tekshiriladi.",
                "idempotency_key": t.idempotency_key,
            }
            for t in failed_tasks
        ],
        "failed_actions": [
            {
                "action_id": a.id,
                "tool": a.tool,
                "status": a.status,
                "summary": a.summary,
                "error": a.error or ("Muddati o‘tgan (15 daqiqa)" if a.status == "expired" else "Noma'lum xato"),
            }
            for a in failed_actions
        ],
    }


def retry_task(db: Session, user: m.User | None, task_id: int) -> dict[str, Any]:
    t = db.get(m.AiAutomationTask, task_id)
    if t is None:
        raise ValueError("Vazifa topilmadi")
    if t.idempotency_key:
        already = db.scalar(
            select(m.AiAuditLog).where(m.AiAuditLog.idempotency_key == t.idempotency_key, m.AiAuditLog.status == "ok")
        )
        if already is not None:
            return {
                "retried": False,
                "reason": "Bu operatsiya avval muvaffaqiyatli bajarilgan — takrorlanmasligi uchun qayta ishga tushirilmadi.",
                "audit_id": already.id,
            }
    res = run_task(db, user, task_id, idempotency_key=f"retry:{task_id}:{t.run_count}:{_now():%Y%m%d%H%M%S}")
    return {"retried": True, **res}
