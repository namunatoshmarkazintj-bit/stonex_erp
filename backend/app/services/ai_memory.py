"""Namuna AI xotira tizimi: 5 tur, har foydalanuvchiniki alohida.

  1. Short-term Memory      — suhbat konteksti (ai_contexts, 30 daqiqa): oxirgi so'rov va filtrlari.
  2. Long-term Memory       — foydalanuvchi «eslab qol» degan eslatmalar va tasdiqlagan afzalliklar (ai_memories),
                               oxirgi topshiriqlar va tez-tez beriladigan savollar (ai_question_logs dan).
  3. Business Knowledge     — ERP bilimlari (erp_knowledge.json, holati builder.status()) va admin tasdiqlagan
                               iboralar (ai_learned_phrases) — umumiy, foydalanuvchiga bog'liq emas.
  4. User Context Memory    — rol, ruxsatli vositalar, javob shakli, ogohlantirish sozlamasi (ai_user_prefs).
  5. Action History Memory  — AI orqali taklif qilingan va bajarilgan amallar (ai_actions).

Maxfiy ma'lumot (parol, karta raqami, pasport, token) xotiraga va jurnalga yozilmaydi: `redact()` yashiradi,
«eslab qol» esa bunday matnni umuman saqlamaydi. Bir foydalanuvchi boshqasining xotirasini ko'rmaydi.
"""
from __future__ import annotations

import re
from collections import Counter
from datetime import timedelta

from fastapi import HTTPException
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from .. import models as m

MAX_NOTES = 50

_SECRET_PATTERNS = [
    (re.compile(r"(?i)\b(parol\w*|password\b|pass\b|pin\s?kod\w*|pin\b|token\b|secret\b|maxfiy\s?so[‘'’`]?z\w*)"
                r"(\s*(?:[:=]|-|ham|esa|bu)?\s*)(\S+)"), r"\1\2[maxfiy]"),
    (re.compile(r"\b(?:\d[ -]?){15,18}\d\b"), "[karta raqami]"),  # 16-19 raqam (karta)
    (re.compile(r"\b[A-Z]{2}\s?\d{7}\b"), "[pasport]"),
    (re.compile(r"\b[A-Za-z0-9_\-]{32,}\b"), "[token]"),
]


def redact(text: str | None) -> str | None:
    """Maxfiy qismlarni yashiradi. Telefon, summa va mahsulot nomlari tegilmaydi."""
    if not text:
        return text
    out = text
    for pat, rep in _SECRET_PATTERNS:
        out = pat.sub(rep, out)
    return out


def has_secret(text: str) -> bool:
    return redact(text) != text


# ---------------------------------------------------------------- uzoq muddatli xotira
def remember(db: Session, user: m.User, text: str) -> tuple[bool, str]:
    """«Eslab qol: ...». (saqlandimi, javob matni)."""
    text = (text or "").strip(" :.-")
    if len(text) < 3:
        return False, "Nimani eslab qolay? Masalan: «Eslab qol: hisobotlarni qisqa ko‘rsat»."
    if has_secret(text):
        return False, ("Bu matnda maxfiy ma’lumot (parol, karta, pasport yoki kalit) bor — uni xotiraga "
                       "yozmayman. Maxfiy narsalarni dasturda saqlamang.")
    low = text.lower()
    pref = None
    if re.search(r"qisqa|lo[‘'’`]?nda", low):
        pref = "short"
    elif re.search(r"batafsil|to[‘'’`]?liq|mufassal", low):
        pref = "detailed"
    if pref:
        p = db.get(m.AiUserPref, user.id)
        if p is None:
            p = m.AiUserPref(user_id=user.id, answer_style=pref, alerts_enabled=True)
            db.add(p)
        p.answer_style = pref
    kind = "preference" if pref else "note"
    count = db.scalar(select(func.count(m.AiMemory.id)).where(m.AiMemory.user_id == user.id)) or 0
    if count >= MAX_NOTES:
        return False, f"Xotirada {MAX_NOTES} ta eslatma bor — avval keraksizini o‘chiring («… ni unut»)."
    db.add(m.AiMemory(user_id=user.id, kind=kind, text=text[:500]))
    db.commit()
    extra = " Javoblar endi " + ("qisqa" if pref == "short" else "batafsil") + " bo‘ladi." if pref else ""
    return True, f"Eslab qoldim: «{text}».{extra} Bu faqat sizning xotirangizda."


def forget(db: Session, user: m.User, text: str) -> int:
    """«X ni unut» — matnida X bor eslatmalar o'chadi; «hammasini unut» — barchasi. Faqat o'ziniki."""
    q = select(m.AiMemory).where(m.AiMemory.user_id == user.id)
    words = [w for w in re.findall(r"\w{3,}", (text or "").lower()) if w not in ("hammasini", "barchasini", "xotira")]
    items = db.scalars(q).all()
    if words:
        items = [x for x in items if any(w in x.text.lower() for w in words)]
    for x in items:
        db.delete(x)
    db.commit()
    return len(items)


def notes(db: Session, user: m.User) -> list[m.AiMemory]:
    return list(db.scalars(select(m.AiMemory).where(m.AiMemory.user_id == user.id).order_by(m.AiMemory.id.desc())))


# ---------------------------------------------------------------- 5 tur birga
def snapshot(db: Session, user: m.User, conversation_id: str | None = None) -> dict:
    """Foydalanuvchining xotirasi (faqat o'ziniki) — 5 tur bo'yicha."""
    import json

    from ..ai_knowledge import builder
    from .ai_tools import TOOLS, user_can
    now = m.get_server_now()
    ctx_q = select(m.AiContext).where(m.AiContext.user_id == user.id)
    if conversation_id:
        ctx_q = ctx_q.where(m.AiContext.conversation_id == conversation_id)
    contexts = []
    for c in db.scalars(ctx_q.order_by(m.AiContext.updated_at.desc()).limit(5)):
        try:
            st = json.loads(c.state_json)
        except ValueError:
            st = {}
        contexts.append({"conversation_id": c.conversation_id, "question": st.get("question"),
                         "tool": st.get("tool"), "filters": {k: st.get(k) for k in ("period", "category", "size", "sort")},
                         "updated_at": c.updated_at.isoformat(),
                         "active": (now - c.updated_at) <= timedelta(minutes=30)})
    logs = db.scalars(select(m.AiQuestionLog).where(m.AiQuestionLog.user_id == user.id)
                      .order_by(m.AiQuestionLog.id.desc()).limit(200)).all()
    frequent = Counter(x.question for x in logs if x.understood).most_common(5)
    pref = db.get(m.AiUserPref, user.id)
    actions = db.scalars(select(m.AiAction).where(m.AiAction.user_id == user.id)
                         .order_by(m.AiAction.id.desc()).limit(10)).all()
    st = builder.status()
    approved = db.scalar(select(func.count(m.AiLearnedPhrase.id)).where(m.AiLearnedPhrase.status == "approved")) or 0
    return {
        "short_term": contexts,
        "long_term": {
            "notes": [{"id": x.id, "kind": x.kind, "text": x.text, "created_at": x.created_at.isoformat()}
                      for x in notes(db, user)],
            "recent_tasks": [{"question": x.question, "tool": x.tool, "created_at": x.created_at.isoformat()}
                             for x in logs[:10]],
            "frequent": [{"question": q, "count": n} for q, n in frequent],
        },
        "business_knowledge": {"status": st["status"], "generated_at": st["generated_at"],
                               "changes": st["changes"], "unverified": st["unverified"],
                               "learned_phrases": approved},
        "user_context": {"role": user.role, "name": user.full_name or user.username,
                         "answer_style": pref.answer_style if pref else "normal",
                         "alerts_enabled": bool(pref.alerts_enabled) if pref else True,
                         "allowed_tools": sum(1 for t in TOOLS.values() if user_can(user, t)),
                         "total_tools": len(TOOLS)},
        "action_history": [{"id": a.id, "tool": a.tool, "summary": a.summary, "status": a.status,
                            "created_at": a.created_at.isoformat()} for a in actions],
    }


def delete_note(db: Session, user: m.User, note_id: int) -> None:
    x = db.get(m.AiMemory, note_id)
    if x is None or x.user_id != user.id:  # boshqa foydalanuvchining eslatmasi «yo'q» deb ko'rinadi
        raise HTTPException(404, "Eslatma topilmadi")
    db.delete(x)
    db.commit()
