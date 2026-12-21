"""Namuna AI boshqaruv paneli (5-bosqich): faoliyat statistikasi, sozlamalar va nazorat ostidagi o'rganish.

O'rganish qoidalari:
  * AI o'z kodini, baza tuzilmasini va xavfsizlik qoidalarini o'zgartirmaydi.
  * Fikr-mulohazadan faqat TAKLIF yaratiladi: «bu ibora = shu savol» (ai_learned_phrases, status=pending).
  * Taklif faqat admin tasdiqlaganda ishlatiladi. Tasdiqlashdan oldin «ma'nosi» tekshiriladi: AI uni
    tushunishi va u faqat o'qish / hisobot / oyna ochish bo'lishi shart (amal — savdo, to'lov — bo'lmaydi).
"""
from __future__ import annotations

import json
from collections import Counter
from datetime import timedelta

from fastapi import HTTPException
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from .. import models as m
from .namuna_ai import NamunaAI, normalize

ALERTS_KEY = "ai_alerts"  # app_settings: on | off — ai_events ogohlantirishlari
STYLES = ("short", "normal", "detailed")
AUTO_LEARN_WINDOW = timedelta(minutes=3)
SAFE_KINDS = ("read", "report", "navigate")


# ---------------------------------------------------------------- sozlamalar
def alerts_on(db: Session) -> bool:
    s = db.get(m.AppSetting, ALERTS_KEY)
    return s is None or s.value != "off"


def get_pref(db: Session, user: m.User) -> m.AiUserPref:
    p = db.get(m.AiUserPref, user.id)
    return p or m.AiUserPref(user_id=user.id, answer_style="normal", alerts_enabled=True)


def settings_out(db: Session, user: m.User) -> dict:
    p = get_pref(db, user)
    return {"answer_style": p.answer_style, "alerts_enabled": bool(p.alerts_enabled),
            "alerts_global": alerts_on(db), "styles": list(STYLES)}


def update_settings(db: Session, user: m.User, data: dict) -> dict:
    p = db.get(m.AiUserPref, user.id)
    if p is None:
        p = m.AiUserPref(user_id=user.id, answer_style="normal", alerts_enabled=True)
        db.add(p)
    if data.get("answer_style") is not None:
        if data["answer_style"] not in STYLES:
            raise HTTPException(400, "Javob shakli: short, normal yoki detailed")
        p.answer_style = data["answer_style"]
    if data.get("alerts_enabled") is not None:
        p.alerts_enabled = bool(data["alerts_enabled"])
    if data.get("alerts_global") is not None:
        s = db.get(m.AppSetting, ALERTS_KEY)
        v = "on" if data["alerts_global"] else "off"
        if s is None:
            db.add(m.AppSetting(key=ALERTS_KEY, value=v))
        else:
            s.value = v
    db.commit()
    return settings_out(db, user)


# ---------------------------------------------------------------- o'rganish
def phrase_out(x: m.AiLearnedPhrase) -> dict:
    return {"id": x.id, "phrase": x.phrase, "meaning": x.meaning, "status": x.status, "source": x.source,
            "source_log_id": x.source_log_id, "created_by": x.created_by_name, "reviewed_by": x.reviewed_by_name,
            "created_at": x.created_at.isoformat() if x.created_at else None,
            "reviewed_at": x.reviewed_at.isoformat() if x.reviewed_at else None}


def suggest_phrase(db: Session, question: str, meaning: str, source: str, user: m.User | None,
                   log_id: int | None = None) -> m.AiLearnedPhrase | None:
    """Taklif yaratadi (pending). Bir xil ibora uchun ochiq taklif yoki tasdiqlangani bo'lsa — yangisi yo'q."""
    phrase = normalize(question)[:300]
    meaning = (meaning or "").strip()[:300]
    if len(phrase) < 2 or not meaning or normalize(meaning) == phrase:
        return None
    exists = db.scalar(select(m.AiLearnedPhrase).where(m.AiLearnedPhrase.phrase == phrase,
                                                       m.AiLearnedPhrase.status.in_(("pending", "approved"))))
    if exists is not None:
        return None
    x = m.AiLearnedPhrase(phrase=phrase, meaning=meaning, status="pending", source=source, source_log_id=log_id,
                          created_by_name=(user.full_name or user.username) if user else None)
    db.add(x)
    db.commit()
    return x


def auto_suggest(db: Session, user: m.User, log: m.AiQuestionLog) -> None:
    """Tushunilmagan savoldan keyin 3 daqiqa ichida tushunilgani berilsa — «shu ma'noda edi» degan taklif."""
    if not log.understood:
        return
    prev = db.scalar(select(m.AiQuestionLog).where(m.AiQuestionLog.user_id == user.id,
                                                   m.AiQuestionLog.id < log.id)
                     .order_by(m.AiQuestionLog.id.desc()).limit(1))
    if prev is None or prev.understood or (log.created_at - prev.created_at) > AUTO_LEARN_WINDOW:
        return
    suggest_phrase(db, prev.question, log.question, "auto", user, prev.id)


def validate_meaning(db: Session, user: m.User, meaning: str) -> dict:
    """Ma'no AI uchun tushunarli va xavfsiz (faqat o'qish/hisobot/oyna) ekanini tekshiradi."""
    from .ai_tools import TOOLS
    ai = NamunaAI(db, user=user)
    out = ai.ask(meaning, conversation_id="__learning_check__")
    db.execute(m.AiContext.__table__.delete().where(m.AiContext.conversation_id == "__learning_check__"))
    db.commit()
    if not out["understood"]:
        raise HTTPException(400, "AI bu ma’noni tushunmadi — boshqacha yozing")
    if out.get("action") or out.get("clarify"):
        raise HTTPException(400, "Iboraga faqat ma’lumot ko‘rish, hisobot yoki oyna ochishni bog‘lash mumkin "
                                 "(savdo, to‘lov kabi amallarni emas)")
    tools = [t for t in (out.get("tool") or "").split(",") if t]
    bad = [t for t in tools if t in TOOLS and TOOLS[t].kind not in SAFE_KINDS]
    if bad or "permission_denied" in tools:
        raise HTTPException(400, "Bu ma’no amalga yoki yopiq ma’lumotga olib boradi — tasdiqlanmaydi")
    return out


def review_phrase(db: Session, user: m.User, phrase_id: int, approve: bool, meaning: str | None = None) -> dict:
    x = db.get(m.AiLearnedPhrase, phrase_id)
    if x is None:
        raise HTTPException(404, "Taklif topilmadi")
    if x.status != "pending":
        raise HTTPException(409, f"Taklif allaqachon ko‘rib chiqilgan ({x.status})")
    if meaning:
        x.meaning = meaning.strip()[:300]
    if approve:
        validate_meaning(db, user, x.meaning)
    x.status = "approved" if approve else "rejected"
    x.reviewed_by_name = user.full_name or user.username
    x.reviewed_at = m.get_server_now()
    db.commit()
    return phrase_out(x)


# ---------------------------------------------------------------- statistika
def _pct(a: int, b: int) -> float:
    return round(a / b * 100, 1) if b else 0.0


def panel(db: Session, days: int = 30) -> dict:
    days = max(1, min(days, 365))
    now = m.get_server_now()
    since = now - timedelta(days=days)
    logs = db.scalars(select(m.AiQuestionLog).where(m.AiQuestionLog.created_at >= since)
                      .order_by(m.AiQuestionLog.id.desc())).all()
    total = len(logs)
    understood = sum(1 for x in logs if x.understood)
    durations = sorted(x.duration_ms for x in logs if x.duration_ms is not None)
    tools = Counter(t for x in logs for t in (x.tool or "").split(",") if t)
    by_day = Counter(x.created_at.date().isoformat() for x in logs)
    errors = [x for x in logs if x.error]
    actions = db.scalars(select(m.AiAction).where(m.AiAction.created_at >= since)
                         .order_by(m.AiAction.id.desc())).all()
    a_status = Counter(a.status for a in actions)
    from ..ai_knowledge import builder
    k = builder.load()
    pending = db.scalar(select(func.count(m.AiLearnedPhrase.id)).where(m.AiLearnedPhrase.status == "pending")) or 0
    approved = db.scalar(select(func.count(m.AiLearnedPhrase.id)).where(m.AiLearnedPhrase.status == "approved")) or 0
    return {
        "period_days": days,
        "activity": {
            "questions": total, "understood": understood, "not_understood": total - understood,
            "understood_pct": _pct(understood, total),
            "by_day": [{"day": d, "count": n} for d, n in sorted(by_day.items())],
            "users": dict(Counter(x.user_name or "?" for x in logs)),
        },
        "ratings": {"good": sum(1 for x in logs if x.rating == 1),
                    "wrong": sum(1 for x in logs if x.rating == -1 or x.marked_wrong),
                    "unrated": sum(1 for x in logs if not x.rating and not x.marked_wrong)},
        "speed": {"avg_ms": round(sum(durations) / len(durations)) if durations else None,
                  "p95_ms": durations[min(len(durations) - 1, int(len(durations) * 0.95))] if durations else None,
                  "max_ms": durations[-1] if durations else None, "measured": len(durations)},
        "tools": [{"tool": t, "count": n} for t, n in tools.most_common(20)],
        "actions": {"by_status": dict(a_status),
                    "recent": [{"id": a.id, "tool": a.tool, "summary": a.summary, "status": a.status,
                                "user": a.user_name, "error": a.error,
                                "created_at": a.created_at.isoformat()} for a in actions[:15]]},
        "errors": {"count": len(errors) + a_status.get("failed", 0),
                   "recent": [{"question": x.question, "error": x.error, "created_at": x.created_at.isoformat()}
                              for x in errors[:10]]
                   + [{"question": a.question or a.summary, "error": a.error, "created_at": a.created_at.isoformat()}
                      for a in actions if a.status == "failed"][:10]},
        "knowledge": {"status": builder.status()["status"],
                      "generated_at": k.get("generated_at"), "server_version": k.get("server_version"),
                      "stats": k.get("stats"), "modules": len(k.get("modules") or []),
                      "known_issues": len(k.get("known_issues") or [])},
        "learning": {"pending": pending, "approved": approved},
        "tokens": {"used": 0, "note": "Namuna AI tashqi til modelidan (LLM) foydalanmaydi: javoblar serverning o‘zida "
                                      "hisoblanadi, ma’lumot tashqariga chiqmaydi va token sarfi yo‘q."},
        "alerts_global": alerts_on(db),
        "generated_at": now.isoformat(timespec="seconds"),
    }


def log_row(x: m.AiQuestionLog) -> dict:
    try:
        rows = json.loads(x.rows_json or "[]")
    except ValueError:
        rows = []
    return {"id": x.id, "question": x.question, "answer": x.answer, "rows": rows, "tool": x.tool,
            "duration_ms": x.duration_ms, "rating": x.rating, "error": x.error, "understood": x.understood,
            "created_at": x.created_at.isoformat() if x.created_at else None}

