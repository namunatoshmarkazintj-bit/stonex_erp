"""Phase 6 — Document Intelligence, AI Communication, Workflow Builder, Knowledge Graph, Self-Diagnostics, Smart Search & Business Simulator."""
from __future__ import annotations

import base64
import csv
import io
import json
import os
import re
import xml.etree.ElementTree as ET
import zipfile
from datetime import timedelta
from decimal import Decimal
from pathlib import Path
from typing import Any

import httpx
from fastapi import HTTPException
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from .. import models as m
from . import ai_agent, ai_agents_domain as dom, ai_models, ai_tools, ai_vision
from .namuna_ai import som


# ---------------------------------------------------------------- 1. DOCUMENT INTELLIGENCE
def _extract_xlsx_text(data: bytes) -> str:
    with zipfile.ZipFile(io.BytesIO(data)) as zf:
        shared: list[str] = []
        if "xl/sharedStrings.xml" in zf.namelist():
            root = ET.fromstring(zf.read("xl/sharedStrings.xml"))
            for si in root.iter():
                if si.tag.endswith("}t") or si.tag == "t":
                    shared.append(si.text or "")
        rows_txt: list[str] = []
        sheet_names = sorted(n for n in zf.namelist() if n.startswith("xl/worksheets/sheet") and n.endswith(".xml"))
        for sn in sheet_names[:2]:
            sroot = ET.fromstring(zf.read(sn))
            for row_el in sroot.iter():
                if row_el.tag.endswith("}row"):
                    vals = []
                    for c in row_el:
                        t_attr = c.attrib.get("t")
                        v_el = next((ch for ch in c if ch.tag.endswith("}v")), None)
                        if v_el is not None and v_el.text is not None:
                            if t_attr == "s" and v_el.text.isdigit() and int(v_el.text) < len(shared):
                                vals.append(shared[int(v_el.text)])
                            else:
                                vals.append(v_el.text)
                    if vals:
                        rows_txt.append(" | ".join(vals))
        return "\n".join(rows_txt)


def _extract_docx_text(data: bytes) -> str:
    with zipfile.ZipFile(io.BytesIO(data)) as zf:
        if "word/document.xml" not in zf.namelist():
            return ""
        root = ET.fromstring(zf.read("word/document.xml"))
        paras: list[str] = []
        for p in root.iter():
            if p.tag.endswith("}p"):
                texts = [t.text for t in p.iter() if (t.tag.endswith("}t") or t.tag == "t") and t.text]
                if texts:
                    paras.append("".join(texts))
        return "\n".join(paras)


def _extract_pdf_text(data: bytes) -> tuple[str, bool]:
    """PDF matnini o'qiydi (Gemini API bo'lsa multimodal PDF, aks holda matn oqimi)."""
    key = (os.getenv("GEMINI_API_KEY") or os.getenv("GOOGLE_API_KEY") or "").strip()
    if key:
        try:
            b64 = base64.b64encode(data).decode("ascii")
            payload = {
                "contents": [{
                    "parts": [
                        {"text": "Ushbu PDF hujjatdagi barcha matn, mahsulot nomlari va summalarni aniq chiqaring."},
                        {"inline_data": {"mime_type": "application/pdf", "data": b64}},
                    ]
                }]
            }
            url = f"https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent?key={key}"
            with httpx.Client(timeout=25.0) as client:
                r = client.post(url, json=payload)
            if r.status_code == 200:
                return r.json()["candidates"][0]["content"]["parts"][0]["text"], True
        except Exception:
            pass
    # Oddiy ASCII/UTF-8 matn qismlarini ajratish (pypdf o'rnatilmagan muhit uchun fallback)
    chunks = re.findall(rb"\(([^()]{3,120})\)", data)
    decoded = " ".join(c.decode("utf-8", errors="ignore") for c in chunks[:80]).strip()
    return decoded, False


def analyze_document(
    db: Session,
    user: m.User | None,
    *,
    file_bytes: bytes,
    filename: str,
    question: str = "",
    propose_import: bool = False,
) -> dict[str, Any]:
    ext = Path(filename or "doc.txt").suffix.lower()
    if ext in (".png", ".jpg", ".jpeg", ".webp"):
        vis = ai_vision.analyze_image(db, user, image_bytes=file_bytes, filename=filename, question=question)
        return {
            "format": ext.lstrip("."),
            "extracted_text": vis.get("ocr_text") or "",
            "summary": vis["answer"],
            "matches": vis.get("matches", []),
            "needs_confirmation": True,
            "action": vis.get("action"),
        }

    text = ""
    api_used = False
    if ext == ".xlsx":
        text = _extract_xlsx_text(file_bytes)
    elif ext == ".docx":
        text = _extract_docx_text(file_bytes)
    elif ext == ".csv":
        raw = file_bytes.decode("utf-8", errors="ignore")
        reader = csv.reader(io.StringIO(raw))
        text = "\n".join(" | ".join(r) for r in list(reader)[:100])
    elif ext == ".pdf":
        text, api_used = _extract_pdf_text(file_bytes)
    else:
        text = file_bytes.decode("utf-8", errors="ignore")

    lines = [ln.strip() for ln in text.splitlines() if ln.strip()]
    amounts = re.findall(r"\b\d[\d\s]{2,12}\b", text)

    action_out = None
    if propose_import and user and lines:
        # Tasdiqlashdan oldin bazaga yozmaydi — faqat pending AiAction yaratadi
        first = lines[0].split("|")[0].strip()[:120]
        price_mt = re.search(r"(\d{4,9})", lines[0])
        price_val = price_mt[1] if price_mt else "0"
        tool = ai_tools.TOOLS["add_product"]
        if ai_tools.user_can(user, tool):
            act = ai_tools.create_action(
                db, user, tool.name,
                {"product": {"name": first or "Hujjat mahsuloti", "unit": "m2", "price": price_val, "cost_price": "0", "initial_stock": "0"}},
                f"Hujjatdan import ({filename}): {first}",
                question or filename,
            )
            action_out = ai_tools.action_out(act)

    note = ""
    if ext == ".pdf" and not api_used and not text:
        note = " Eslatma: skanerlangan/siqilgan PDF ni to‘liq o‘qish uchun GEMINI_API_KEY yoki pypdf kerak."

    return {
        "format": ext.lstrip(".") or "txt",
        "lines_count": len(lines),
        "extracted_text": "\n".join(lines[:30]),
        "detected_numbers_count": len(amounts),
        "needs_confirmation": True,
        "action": action_out,
        "summary": f"«{filename}» ({ext}) hujjatidan {len(lines)} ta satr o‘qildi.{note} ERP ga kiritishdan oldin tasdiq talab qilinadi.",
    }


# ---------------------------------------------------------------- 2. AI COMMUNICATION
def prepare_message(
    db: Session,
    user: m.User,
    *,
    customer_id: int | None,
    channel: str,
    recipient: str,
    message_text: str,
) -> dict[str, Any]:
    if channel not in ("sms", "telegram"):
        raise HTTPException(400, "Kanal 'sms' yoki 'telegram' bo‘lishi kerak")
    cust_name = None
    if customer_id is not None:
        c = db.get(m.Customer, customer_id)
        if c is None:
            raise HTTPException(404, "Mijoz topilmadi")
        cust_name = c.name
        if not recipient:
            recipient = c.phone or ""
    if not recipient.strip():
        raise HTTPException(400, "Qabul qiluvchi raqami yoki chat ID kiritilmagan")

    draft = m.AiMessageDraft(
        user_id=user.id,
        customer_id=customer_id,
        customer_name=cust_name,
        channel=channel,
        recipient=recipient.strip()[:64],
        message_text=message_text.strip()[:1000],
        status="pending",
    )
    db.add(draft)
    db.commit()
    db.refresh(draft)
    return _draft_out(draft)


def _draft_out(d: m.AiMessageDraft) -> dict[str, Any]:
    return {
        "id": d.id,
        "customer_id": d.customer_id,
        "customer_name": d.customer_name,
        "channel": d.channel,
        "recipient": d.recipient,
        "message_text": d.message_text,
        "status": d.status,
        "approved_by_name": d.approved_by_name,
        "error": d.error,
        "created_at": d.created_at.isoformat() if d.created_at else None,
        "sent_at": d.sent_at.isoformat() if d.sent_at else None,
    }


def confirm_message(db: Session, user: m.User, draft_id: int, send: bool = True) -> dict[str, Any]:
    d = db.get(m.AiMessageDraft, draft_id)
    if d is None:
        raise HTTPException(404, "Xabar loyihasi topilmadi")
    if d.status != "pending":
        return _draft_out(d)

    if not send:
        d.status = "cancelled"
        db.commit()
        return _draft_out(d)

    d.approved_by_id = user.id
    d.approved_by_name = user.full_name or user.username

    if d.channel == "telegram":
        bot_token = (os.getenv("TELEGRAM_BOT_TOKEN") or "").strip()
        if bot_token:
            try:
                url = f"https://api.telegram.org/bot{bot_token}/sendMessage"
                with httpx.Client(timeout=10.0) as client:
                    r = client.post(url, json={"chat_id": d.recipient, "text": d.message_text})
                if r.status_code == 200:
                    d.status = "sent"
                    d.sent_at = m.get_server_now()
                else:
                    d.status = "failed"
                    d.error = f"Telegram API xatosi ({r.status_code})"
            except Exception as e:
                d.status = "failed"
                d.error = str(e)[:300]
        else:
            d.status = "approved"
            d.error = "TELEGRAM_BOT_TOKEN sozlanmagan — xabar tasdiqlandi, lekin tashqi kanalga yuborilmadi."
    else:
        # SMS shlyuz sozlanmagan bo'lsa soxta 'sent' qilmaymiz
        d.status = "approved"
        d.error = "SMS shlyuz sozlanmagan — xabar tasdiqlandi, lekin yuborish uchun SMS provayder ulanishi kerak."

    ai_agent.record_audit(
        db, user=user, command=f"Xabar ({d.channel}) -> {d.recipient}",
        function_name="send_communication", autonomy_level=2,
        changed_data={"draft_id": d.id, "channel": d.channel, "status": d.status},
        result_summary=d.message_text[:200], approved_by=user,
    )
    db.commit()
    return _draft_out(d)


# ---------------------------------------------------------------- 3. WORKFLOW BUILDER
def create_workflow(
    db: Session,
    user: m.User,
    *,
    name: str,
    trigger_type: str,
    condition: dict | None,
    action_type: str,
    action_params: dict | None,
) -> dict[str, Any]:
    if trigger_type not in ("low_stock", "overdue_debt", "sales_drop", "manual", "daily"):
        raise HTTPException(400, f"Noto'g'ri trigger turi: {trigger_type}")
    if action_type not in ("notify", "advisor_brief", "prepare_message", "propose_reorder"):
        raise HTTPException(400, f"Noto'g'ri amal turi: {action_type}")
    wf = m.AiWorkflow(
        user_id=user.id,
        name=name.strip()[:160],
        trigger_type=trigger_type,
        condition_json=json.dumps(condition, ensure_ascii=False) if condition else None,
        action_type=action_type,
        action_params_json=json.dumps(action_params, ensure_ascii=False) if action_params else None,
    )
    db.add(wf)
    db.commit()
    db.refresh(wf)
    return _wf_out(wf)


def _wf_out(w: m.AiWorkflow) -> dict[str, Any]:
    return {
        "id": w.id,
        "name": w.name,
        "trigger_type": w.trigger_type,
        "condition": json.loads(w.condition_json) if w.condition_json else None,
        "action_type": w.action_type,
        "action_params": json.loads(w.action_params_json) if w.action_params_json else None,
        "is_active": w.is_active,
        "run_count": w.run_count,
        "last_run_at": w.last_run_at.isoformat() if w.last_run_at else None,
        "last_result": w.last_result,
    }


def run_workflow(db: Session, user: m.User, workflow_id: int) -> dict[str, Any]:
    w = db.get(m.AiWorkflow, workflow_id)
    if w is None:
        raise HTTPException(404, "Workflow topilmadi")

    triggered = True
    reason = "Trigger faol"
    if w.trigger_type == "low_stock":
        inv = dom.smart_inventory(db)
        triggered = inv["low_stock_count"] > 0
        reason = f"Kam qoldiq: {inv['low_stock_count']} ta"
    elif w.trigger_type == "overdue_debt":
        cust = dom.customer_intelligence(db)
        over = sum(c["overdue_count"] for c in cust["customers"])
        triggered = over > 0
        reason = f"Muddati o'tgan qarz: {over} ta"

    if not triggered:
        w.last_run_at = m.get_server_now()
        w.last_result = f"O'tkazib yuborildi ({reason})"
        db.commit()
        return {"workflow": _wf_out(w), "triggered": False, "result": w.last_result}

    if w.action_type == "notify":
        scan = ai_agent.proactive_scan(db, force=False)
        res_txt = f"Bildirishnoma: {scan['alerts_count']} ta hodisa"
    elif w.action_type == "advisor_brief":
        adv = ai_agent.business_advisor(db)
        res_txt = adv["answer"]
    elif w.action_type == "propose_reorder":
        inv = dom.smart_inventory(db)
        res_txt = f"Qayta buyurtma tavsiyasi: {inv['low_stock_count']} ta mahsulot"
    else:
        res_txt = f"Xabar tayyorlash workflow bajarildi ({reason})"

    w.run_count = (w.run_count or 0) + 1
    w.last_run_at = m.get_server_now()
    w.last_result = res_txt[:1000]
    ai_agent.record_audit(
        db, user=user, command=f"Workflow #{w.id}: {w.name}",
        function_name=f"workflow:{w.action_type}", autonomy_level=3,
        result_summary=res_txt, approved_by=user,
    )
    db.commit()
    return {"workflow": _wf_out(w), "triggered": True, "result": res_txt}


# ---------------------------------------------------------------- 4. KNOWLEDGE GRAPH
def build_knowledge_graph(db: Session) -> dict[str, Any]:
    nodes: list[dict[str, Any]] = []
    edges: list[dict[str, Any]] = []

    products = db.scalars(select(m.Product).where(m.Product.is_active.is_(True)).limit(30)).all()
    customers = db.scalars(select(m.Customer).limit(30)).all()
    sales = db.scalars(select(m.Sale).where(m.Sale.status != "cancelled").order_by(m.Sale.id.desc()).limit(30)).all()
    prod_tasks = db.scalars(select(m.ProductionTask).order_by(m.ProductionTask.id.desc()).limit(20)).all()

    for p in products:
        nodes.append({"id": f"product:{p.id}", "type": "Product", "label": p.name, "stock": float(p.stock or 0)})
    for c in customers:
        nodes.append({"id": f"customer:{c.id}", "type": "Customer", "label": c.name})
    for s in sales:
        nodes.append({"id": f"sale:{s.id}", "type": "Sale", "label": f"Chek #{s.id}", "total": float(s.total or 0)})
        if s.customer_id:
            edges.append({"from": f"customer:{s.customer_id}", "to": f"sale:{s.id}", "relation": "PURCHASED"})
            if Decimal(s.total or 0) > Decimal(s.paid or 0):
                edges.append({"from": f"customer:{s.customer_id}", "to": f"sale:{s.id}", "relation": "OWES_DEBT"})
    for pt in prod_tasks:
        nodes.append({"id": f"production:{pt.id}", "type": "ProductionTask", "label": f"Ishlab chiqarish #{pt.id}"})
        edges.append({"from": f"production:{pt.id}", "to": f"product:{pt.product_id}", "relation": "PRODUCES"})

    sale_ids = {s.id for s in sales}
    if sale_ids:
        for it in db.scalars(select(m.SaleItem).where(m.SaleItem.sale_id.in_(sale_ids))).all():
            edges.append({"from": f"sale:{it.sale_id}", "to": f"product:{it.product_id}", "relation": "CONTAINS"})

    return {
        "nodes_count": len(nodes),
        "edges_count": len(edges),
        "nodes": nodes[:80],
        "edges": edges[:120],
    }


# ---------------------------------------------------------------- 5. AI SELF-DIAGNOSTICS
def self_diagnostics(db: Session) -> dict[str, Any]:
    from ..ai_knowledge import builder
    now = m.get_server_now()
    d7 = now - timedelta(days=7)

    total_logs = db.scalar(select(func.count(m.AiQuestionLog.id)).where(m.AiQuestionLog.created_at >= d7)) or 0
    err_logs = db.scalar(select(func.count(m.AiQuestionLog.id)).where(m.AiQuestionLog.created_at >= d7, m.AiQuestionLog.error.is_not(None))) or 0
    slow_logs = db.scalar(select(func.count(m.AiQuestionLog.id)).where(m.AiQuestionLog.created_at >= d7, m.AiQuestionLog.duration_ms > 1000)) or 0
    avg_ms = db.scalar(select(func.avg(m.AiQuestionLog.duration_ms)).where(m.AiQuestionLog.created_at >= d7)) or 0

    kb = builder.status(max_age=0)
    model_cfg = ai_models.get_active_config(db)
    issues = []
    if err_logs > 0:
        issues.append(f"Oxirgi 7 kunda {err_logs} ta savol xatolik bilan yakunlangan")
    if slow_logs > 0:
        issues.append(f"{slow_logs} ta sekin so'rov (>1000 ms) aniqlandi")
    if kb.get("status") != "current":
        issues.append("Bilimlar bazasi yangilanishni talab qiladi")
    if not model_cfg["gemini_ready"]:
        issues.append("GEMINI_API_KEY sozlanmagan (STT/OCR demo rejimda)")

    return {
        "health": "healthy" if err_logs == 0 and kb.get("status") == "current" else "warning",
        "total_requests_7d": int(total_logs),
        "errors_7d": int(err_logs),
        "slow_requests_7d": int(slow_logs),
        "avg_latency_ms": int(round(float(avg_ms or 0))),
        "knowledge_status": kb.get("status"),
        "issues": issues,
    }


# ---------------------------------------------------------------- 6. SMART SEARCH
def smart_search(db: Session, query: str) -> dict[str, Any]:
    q = (query or "").strip().lower()
    if len(q) < 2:
        raise HTTPException(400, "Qidiruv matni kamida 2 ta belgi bo‘lishi kerak")

    products = [
        {"module": "products", "id": p.id, "title": p.name, "subtitle": f"SKU: {p.sku or '-'} | Qoldiq: {p.stock} {p.unit} | Narx: {som(p.price)}"}
        for p in db.scalars(select(m.Product).where(m.Product.is_active.is_(True), m.Product.deleted_at.is_(None))).all()
        if q in (p.name or "").lower() or q in (p.sku or "").lower() or q in (p.category or "").lower() or q in (p.color or "").lower()
    ][:15]

    customers = [
        {"module": "customers", "id": c.id, "title": c.name, "subtitle": f"Tel: {c.phone or '-'}"}
        for c in db.scalars(select(m.Customer)).all()
        if q in (c.name or "").lower() or q in (c.phone or "").lower()
    ][:15]

    expenses = [
        {"module": "expenses", "id": e.id, "title": f"{e.category}: {som(e.amount)}", "subtitle": e.note or ""}
        for e in db.scalars(select(m.Expense).order_by(m.Expense.id.desc()).limit(200)).all()
        if q in (e.category or "").lower() or q in (e.note or "").lower()
    ][:10]

    prod_tasks = [
        {"module": "production", "id": pt.id, "title": f"Ishlab chiqarish #{pt.id} ({pt.status})", "subtitle": pt.note or ""}
        for pt in db.scalars(select(m.ProductionTask).order_by(m.ProductionTask.id.desc()).limit(100)).all()
        if q in (pt.note or "").lower() or q in (pt.status or "").lower() or (pt.product and q in pt.product.name.lower())
    ][:10]

    all_hits = products + customers + expenses + prod_tasks
    return {
        "query": query,
        "total_hits": len(all_hits),
        "by_module": {
            "products": len(products),
            "customers": len(customers),
            "expenses": len(expenses),
            "production": len(prod_tasks),
        },
        "results": all_hits,
    }


# ---------------------------------------------------------------- 7. BUSINESS SIMULATOR (READ-ONLY)
def simulate_business(
    db: Session,
    *,
    price_change_pct: float = 0.0,
    cost_change_pct: float = 0.0,
    volume_change_pct: float = 0.0,
    extra_expense: float = 0.0,
    days: int = 30,
) -> dict[str, Any]:
    """Alohida xavfsiz simulyatsiya muhiti — haqiqiy bazaga HECH QANDAY o'zgartirish kiritmaydi."""
    since = m.get_server_now() - timedelta(days=max(1, min(days, 365)))
    sales = db.scalars(select(m.Sale).where(m.Sale.status == "completed", m.Sale.created_at >= since)).all()
    base_rev = sum((Decimal(s.total or 0) for s in sales), Decimal(0))
    base_cost = sum((Decimal(s.total_cost or 0) for s in sales), Decimal(0))
    base_exp = db.scalar(
        select(func.coalesce(func.sum(m.Expense.amount), 0)).where(m.Expense.type == "expense", m.Expense.created_at >= since)
    ) or Decimal(0)
    base_profit = base_rev - base_cost - Decimal(base_exp)

    p_mult = Decimal("1") + Decimal(str(price_change_pct)) / Decimal("100")
    c_mult = Decimal("1") + Decimal(str(cost_change_pct)) / Decimal("100")
    v_mult = Decimal("1") + Decimal(str(volume_change_pct)) / Decimal("100")

    sim_rev = (base_rev * p_mult * v_mult).quantize(Decimal("1"))
    sim_cost = (base_cost * c_mult * v_mult).quantize(Decimal("1"))
    sim_exp = (Decimal(base_exp) + Decimal(str(extra_expense))).quantize(Decimal("1"))
    sim_profit = sim_rev - sim_cost - sim_exp

    return {
        "simulation_only": True,
        "db_modified": False,
        "period_days": days,
        "inputs": {
            "price_change_pct": price_change_pct,
            "cost_change_pct": cost_change_pct,
            "volume_change_pct": volume_change_pct,
            "extra_expense": extra_expense,
        },
        "baseline": {
            "revenue": float(base_rev),
            "cost": float(base_cost),
            "expenses": float(base_exp),
            "net_profit": float(base_profit),
        },
        "projected": {
            "revenue": float(sim_rev),
            "cost": float(sim_cost),
            "expenses": float(sim_exp),
            "net_profit": float(sim_profit),
            "profit_delta": float(sim_profit - base_profit),
        },
    }
