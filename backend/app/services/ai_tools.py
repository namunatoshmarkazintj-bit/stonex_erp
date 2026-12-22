"""Namuna AI vositalari (function calling): ERP bilan faqat shu ro'yxatdagi funksiyalar orqali ishlanadi.

Xavfsizlik qoidalari:
  * read / report / navigate — bevosita bajariladi (bazani faqat o'qiydi).
  * write / destructive — AI faqat REJA tuzadi va `ai_actions` ga «pending» qilib yozadi. Amal
    foydalanuvchi «Tasdiqlash»ni bosgandagina (POST /ai/actions/{id}/confirm) ilova ishlatadigan
    o'sha server funksiyalari bilan bajariladi: rol, qoldiq, tannarx va boshqa tekshiruvlar ham o'sha.
  * Har bir vositaga kerakli rollar tegishli API yo'lining ruxsatidan olinadi — AI foydalanuvchidan
    ortiq vakolatga ega bo'lmaydi.
  * Har bir taklif, tasdiq, bekor qilish, xato va natija `ai_actions` da saqlanadi (audit).
  * O'chirish (mahsulot, mijoz, xodim) AI orqali umuman qilinmaydi.
"""
from __future__ import annotations

import json
import re
from dataclasses import dataclass
from datetime import timedelta
from decimal import Decimal

from fastapi import HTTPException
from sqlalchemy import select
from sqlalchemy.orm import Session

from .. import models as m

ACTION_TTL = timedelta(minutes=15)


@dataclass(frozen=True)
class Tool:
    name: str
    kind: str  # read | report | navigate | write | destructive
    title: str
    api: tuple[str, str] | None = None  # ruxsati olinadigan server yo'li
    # API funksiya ICHIDA tekshiradigan rollar (dekoratorsiz — avtomatik aniqlanmaydi): aniq ro'yxat
    roles: tuple[str, ...] | None = None


TOOLS: dict[str, Tool] = {t.name: t for t in [
    # o'qish va hisobotlar (NamunaAI metodlari)
    Tool("get_finance_summary", "report", "Umumiy hisobot", ("GET", "/finance/summary")),
    Tool("get_sales", "read", "Savdolar", ("GET", "/sales")),
    Tool("get_receipt", "read", "Chek", ("GET", "/sales/{sale_id}")),
    Tool("get_receipts_list", "read", "Cheklar ro'yxati", ("GET", "/sales")),
    Tool("get_cash_in", "report", "Kassa tushumi", ("GET", "/finance/summary")),
    Tool("get_profit", "report", "Foyda", ("GET", "/finance/summary")),
    Tool("get_product_profit", "report", "Mahsulot foydasi", ("GET", "/finance/summary")),
    Tool("compare_periods", "report", "Davrlarni solishtirish", ("GET", "/finance/monthly-comparison")),
    Tool("get_sales_by_month", "report", "Oyma-oy savdo", ("GET", "/finance/monthly-comparison")),
    Tool("get_expenses", "read", "Xarajatlar", ("GET", "/expenses")),
    Tool("get_refunds", "read", "Qaytarilgan pul", ("GET", "/finance/transactions")),
    Tool("get_customer_debts", "read", "Qarzdorlar", ("GET", "/sales/debts")),
    Tool("get_overdue_debts", "read", "Muddati o'tgan nasiya", ("GET", "/sales/debts")),
    Tool("get_partial_payments", "read", "Qisman to'langan cheklar", ("GET", "/sales/debts")),
    Tool("get_payment_history", "read", "To'lov tarixi", ("GET", "/sales")),
    Tool("get_supplier_debts", "read", "Ta'minotchiga qarz", ("GET", "/stock/movements")),
    Tool("get_purchases", "read", "Xaridlar", ("GET", "/stock/movements")),
    Tool("get_warehouse_stock", "read", "Ombor qoldig'i", ("GET", "/products")),
    Tool("get_low_stock", "read", "Kam qolgan tovarlar", ("GET", "/products")),
    Tool("get_unsold_products", "read", "Sotilmagan tovarlar", ("GET", "/products")),
    Tool("get_stale_products", "read", "Uzoq sotilmagan tovarlar", ("GET", "/products")),
    Tool("get_products", "read", "Mahsulotlar", ("GET", "/products")),
    Tool("get_product", "read", "Mahsulot", ("GET", "/products")),
    Tool("get_top_products", "report", "Eng ko'p sotilganlar", ("GET", "/finance/revenue-breakdown")),
    Tool("get_services", "report", "Xizmatlar", ("GET", "/finance/revenue-breakdown")),
    Tool("search_customer", "read", "Mijoz", ("GET", "/customers/{id}")),
    Tool("get_customers", "read", "Mijozlar", ("GET", "/customers")),
    Tool("get_recent_customers", "read", "Oxirgi mijozlar", ("GET", "/customers")),
    Tool("get_top_customers", "report", "Eng yaxshi mijozlar", ("GET", "/customers")),
    Tool("find_duplicate_customers", "read", "Takroriy mijozlar", ("GET", "/customers")),
    Tool("get_employees", "read", "Xodimlar", ("GET", "/users"), roles=("master", "admin", "boshliq", "ish_boshqaruvchi")),
    Tool("get_employee", "read", "Xodim", ("GET", "/users"), roles=("master", "admin", "boshliq", "ish_boshqaruvchi")),
    Tool("get_attendance", "read", "Davomat", ("GET", "/attendance"), roles=("master", "admin", "boshliq", "ish_boshqaruvchi")),
    Tool("get_orders", "read", "Buyurtmalar", ("GET", "/sales")),
    Tool("get_cancelled_sales", "read", "Bekor qilingan cheklar", ("GET", "/sales")),
    Tool("get_deliveries", "read", "Yetkazishlar", ("GET", "/deliveries")),
    Tool("get_production_status", "read", "Ishlab chiqarish", ("GET", "/production")),
    Tool("get_currency_rate", "read", "Dollar kursi", ("GET", "/finance/currency-rate")),
    # biznes tahlili (ai_insights) — faqat tahlil va tavsiya, hech narsa o'zgartirmaydi
    Tool("get_business_insights", "report", "Muammolar va tavsiyalar", ("GET", "/ai/insights")),
    Tool("get_daily_report", "report", "Kunlik hisobot", ("GET", "/ai/daily-report")),
    Tool("explain_sales_change", "report", "Savdo nega o'zgardi", ("GET", "/ai/insights")),
    Tool("get_focus_products", "report", "E'tibor kerak bo'lgan mahsulotlar", ("GET", "/ai/insights")),
    Tool("analyze_debts", "report", "Qarzdorlik tahlili", ("GET", "/ai/insights")),
    Tool("get_most_profitable", "report", "Eng foydali mahsulotlar", ("GET", "/ai/insights")),
    Tool("explain_program", "read", "Dastur haqida", None),
    # biznes bilimlari va xotira
    Tool("convert_units", "read", "Birliklarni aylantirish (pachka, m2, dona)", ("GET", "/products")),
    Tool("get_catalog_profile", "read", "Mahsulotlar tarkibi (turlar, o'lchamlar, sortlar)", ("GET", "/products")),
    Tool("memory_show", "read", "Xotirani ko'rsatish", None),
    Tool("memory_save", "memory", "Eslab qolish (faqat o'z xotirasi)", None),
    Tool("memory_forget", "memory", "Xotiradan o'chirish (faqat o'z xotirasi)", None),
    Tool("ask_section", "navigate", "Qaysi oynani ochishni so'rash", None),
    Tool("suggest_section", "navigate", "Bo'limni taklif qilish (oyna o'zi ochilmaydi)", None),
    Tool("open_section", "navigate", "Oynani ochish", None),
    Tool("check_update", "read", "Dastur yangilanishi", None),
    # o'zgartiradigan amallar — faqat tasdiqdan keyin
    Tool("create_sale", "write", "Savdo yaratish", ("POST", "/sales")),
    Tool("register_payment", "write", "Qarz to'lovini kiritish", ("POST", "/sales/{sale_id}/payments")),
    Tool("update_customer", "write", "Mijoz ma'lumotini yangilash", ("PUT", "/customers/{id}")),
    Tool("add_product", "write", "Yangi mahsulot qo'shish", ("POST", "/products")),
    Tool("update_product", "write", "Mahsulot ma'lumotini yangilash", ("PATCH", "/products/{product_id}")),
    Tool("cancel_sale", "destructive", "Chekni bekor qilish", ("POST", "/sales/{sale_id}/cancel")),
]}

_access_cache: dict | None = None


def allowed_roles(tool: Tool) -> list[str] | None:
    """Vosita uchun ruxsatli rollar — tegishli API yo'lining haqiqiy ruxsatidan (None = cheklanmagan).
    Vositada aniq `roles` bo'lsa, u API ruxsati bilan kesishtiriladi (qattiqrog'i olinadi)."""
    global _access_cache
    if tool.roles is not None:
        base = allowed_roles(Tool(tool.name, tool.kind, tool.title, tool.api))
        return [r for r in tool.roles if base is None or r in base]
    if tool.api is None:
        return None
    if _access_cache is None:
        from ..ai_knowledge.builder import collect_api
        _access_cache = {(a["method"], a["path"]): a["access"] for a in collect_api()}
    acc = _access_cache.get(tool.api)
    if acc is None or acc["level"] != "roles":
        return None
    return acc["roles"]


def user_can(user: m.User, tool: Tool) -> bool:
    roles_ = allowed_roles(tool)
    return roles_ is None or user.role in roles_


# ---------------------------------------------------------------- matndan qiymatlar

def parse_amount(text: str) -> Decimal | None:
    """«500 ming», «1.5 mln», «1 200 000», «200000 so'm» → so'm."""
    t = text.lower().replace(",", ".")
    mt = re.search(r"(\d+(?:\.\d+)?)\s*(mlrd|milliard)", t)
    if mt:
        return Decimal(mt[1]) * 1_000_000_000
    mt = re.search(r"(\d+(?:\.\d+)?)\s*(mln|million|mil\b)", t)
    if mt:
        return Decimal(mt[1]) * 1_000_000
    mt = re.search(r"(\d+(?:\.\d+)?)\s*(ming|k\b)", t)
    if mt:
        return Decimal(mt[1]) * 1000
    mt = re.search(r"\b(\d{1,3}(?: \d{3})+|\d{4,})\b", t)
    if mt:
        return Decimal(mt[1].replace(" ", ""))
    return None


QTY_RE = re.compile(r"(\d+(?:[.,]\d+)?)\s*(m2|m²|kv\.?\s*m|kvm|kvadrat|kv\b|metr kvadrat|pachka|pach|korobka|quti|"
                    r"dona|ta\b|sht)", re.I)


def parse_qty(text: str) -> tuple[Decimal, str] | None:
    """(miqdor, birlik): birlik «m2» | «pachka» | «dona». Pul summasi bilan adashmaslik uchun
    faqat birlik so'zi yonidagi son olinadi."""
    mt = QTY_RE.search(text.lower())
    if not mt:
        return None
    unit = mt[2].lower()
    q = Decimal(mt[1].replace(",", "."))
    if unit.startswith(("pach", "korobka", "quti")):
        return q, "pachka"
    if unit in ("dona", "ta", "sht"):
        return q, "dona"
    return q, "m2"


def parse_method(norm: str) -> str:
    if "karta" in norm or "plastik" in norm:
        return "karta"
    if "bank" in norm or "perechisl" in norm or "otkazma" in norm:
        return "bank"
    return "naqd"


PHONE_RE = re.compile(r"(\+?998[\s-]?\d{2}[\s-]?\d{3}[\s-]?\d{2}[\s-]?\d{2}|\b\d{2}[\s-]?\d{3}[\s-]?\d{2}[\s-]?\d{2}\b)")


def parse_phone(text: str) -> str | None:
    mt = PHONE_RE.search(text)
    if not mt:
        return None
    from ..utils.phone import normalize_phone
    return normalize_phone(mt[1])


# ---------------------------------------------------------------- reja (pending action)

def create_action(db: Session, user: m.User, tool: str, params: dict, summary: str, question: str) -> m.AiAction:
    a = m.AiAction(user_id=user.id, user_name=user.full_name or user.username, tool=tool,
                   question=(question or "")[:300], params_json=json.dumps(params, ensure_ascii=False, default=str),
                   summary=summary, status="pending", expires_at=m.get_server_now() + ACTION_TTL)
    db.add(a)
    db.commit()
    return a


def action_out(a: m.AiAction) -> dict:
    return {"id": a.id, "tool": a.tool, "title": TOOLS[a.tool].title if a.tool in TOOLS else a.tool,
            "kind": TOOLS[a.tool].kind if a.tool in TOOLS else "write", "summary": a.summary,
            "params": json.loads(a.params_json or "{}"), "status": a.status, "error": a.error,
            "result": json.loads(a.result_json) if a.result_json else None,
            "created_at": a.created_at, "expires_at": a.expires_at, "executed_at": a.executed_at,
            "user_name": a.user_name}


# ---------------------------------------------------------------- bajarish (faqat tasdiqdan keyin)

def execute(db: Session, user: m.User, action_id: int) -> m.AiAction:
    """Tasdiqlangan rejani bajaradi. Xato bo'lsa «failed» va aniq sababi yoziladi — «bajarildi» deyilmaydi."""
    a = db.get(m.AiAction, action_id)
    if a is None:
        raise HTTPException(404, "Amal topilmadi")
    if a.user_id != user.id:
        raise HTTPException(403, "Bu amalni boshqa foydalanuvchi taklif qilgan")
    if a.status != "pending":
        raise HTTPException(409, f"Amal allaqachon {a.status} holatida")
    if a.expires_at < m.get_server_now():
        a.status = "expired"
        db.commit()
        raise HTTPException(410, "Tasdiqlash muddati o'tdi (15 daqiqa). Buyruqni qayta yozing.")
    tool = TOOLS.get(a.tool)
    if tool is None or not user_can(user, tool):
        a.status, a.error = "failed", "Sizning rolingizga bu amal ruxsat etilmagan"
        db.commit()
        raise HTTPException(403, a.error)
    params = json.loads(a.params_json)
    action_id_saved = a.id
    try:
        result = _run(db, user, a.tool, params)
    except HTTPException as e:
        db.rollback()
        a = db.get(m.AiAction, action_id_saved)
        a.status, a.error, a.executed_at = "failed", str(e.detail), m.get_server_now()
        db.add(m.AiAuditLog(
            user_id=a.user_id,
            user_name=a.user_name,
            command=a.question or a.summary,
            function_name=a.tool,
            autonomy_level=2,
            changed_data_json=a.params_json,
            status="error",
            error=str(e.detail),
            approved_by_id=user.id,
            approved_by_name=user.full_name or user.username,
        ))
        db.commit()
        return a
    except Exception as e:  # kutilmagan xato ham yashirilmaydi
        db.rollback()
        a = db.get(m.AiAction, action_id_saved)
        a.status, a.error, a.executed_at = "failed", f"Kutilmagan xato: {e}", m.get_server_now()
        db.add(m.AiAuditLog(
            user_id=a.user_id,
            user_name=a.user_name,
            command=a.question or a.summary,
            function_name=a.tool,
            autonomy_level=2,
            changed_data_json=a.params_json,
            status="error",
            error=f"Kutilmagan xato: {e}",
            approved_by_id=user.id,
            approved_by_name=user.full_name or user.username,
        ))
        db.commit()
        return a
    a = db.get(m.AiAction, action_id_saved)
    a.status, a.executed_at = "executed", m.get_server_now()
    a.result_json = json.dumps(result, ensure_ascii=False, default=str)
    db.add(m.AiAuditLog(
        user_id=a.user_id,
        user_name=a.user_name,
        command=a.question or a.summary,
        function_name=a.tool,
        autonomy_level=2,
        changed_data_json=a.params_json,
        status="ok",
        result_summary=a.summary,
        approved_by_id=user.id,
        approved_by_name=user.full_name or user.username,
    ))
    db.commit()
    return a


def cancel(db: Session, user: m.User, action_id: int) -> m.AiAction:
    a = db.get(m.AiAction, action_id)
    if a is None:
        raise HTTPException(404, "Amal topilmadi")
    if a.user_id != user.id:
        raise HTTPException(403, "Bu amalni boshqa foydalanuvchi taklif qilgan")
    if a.status == "pending":
        a.status = "cancelled"
        db.commit()
    return a


def _run(db: Session, user: m.User, tool: str, p: dict) -> dict:
    from ..schemas import SaleIn
    from . import sales as svc
    if tool == "create_sale":
        data = SaleIn(**p["sale"])
        sale = svc.create_sale(db, user, data)
        return {"sale_id": sale.id, "total": str(sale.total), "paid": str(sale.paid),
                "debt": str(max(sale.total - sale.paid, Decimal(0)))}
    if tool == "register_payment":
        done = []
        for part in p["parts"]:
            try:
                sale = svc.add_payment(db, user, int(part["sale_id"]), Decimal(str(part["amount"])), p["method"])
            except HTTPException as e:
                if not done:
                    raise
                # Oldingi qismlar saqlangan: buni ochiq aytamiz, «bajarilmadi» demaymiz
                ok = ", ".join(f"chek #{d['sale_id']} ga {d['amount']}" for d in done)
                raise HTTPException(e.status_code, f"Qisman bajarildi: {ok} kiritildi; chek #{part['sale_id']} "
                                                   f"ga kiritilmadi: {e.detail}")
            done.append({"sale_id": sale.id, "amount": part["amount"],
                         "debt_left": str(max(sale.total - sale.paid, Decimal(0)))})
        return {"payments": done}
    if tool == "update_customer":
        c = db.get(m.Customer, int(p["customer_id"]))
        if c is None:
            raise HTTPException(404, "Mijoz topilmadi")
        if p.get("name"):
            c.name = p["name"].strip()[:128]
        if p.get("phone"):
            c.phone = p["phone"]
        db.commit()
        return {"customer_id": c.id, "name": c.name, "phone": c.phone}
    if tool == "add_product":
        from ..routers.products import create_product
        from ..schemas import ProductIn
        data = ProductIn(**p["product"])
        out = create_product(data, db=db, admin=user)
        return {"product_id": out.id, "name": out.name, "price": str(out.price), "stock": str(out.stock)}
    if tool == "update_product":
        from ..routers.products import update_product as api_update_product
        from ..schemas import ProductUpdate
        data = ProductUpdate(**p["changes"])
        out = api_update_product(int(p["product_id"]), data, db=db, user=user)
        return {"product_id": out.id, "name": out.name, "price": str(out.price), "cost_price": str(out.cost_price)}
    if tool == "cancel_sale":
        reason = (p.get("reason") or "").strip()
        if len(reason) < 3:
            raise HTTPException(400, "Bekor qilish sababini yozing (kamida 3 ta belgi)")
        sale = svc.cancel_order(db, user, int(p["sale_id"]), reason=reason)
        return {"sale_id": sale.id, "status": sale.status}
    raise HTTPException(400, f"Noma'lum amal: {tool}")
