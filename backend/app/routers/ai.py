"""Namuna AI: savol-javob, biznes tahlili va kunlik hisobot. Faqat admin uchun.

Savollar va javoblar `ai_question_logs` ga yoziladi: admin «Javob noto'g'ri» deb belgilashi
va hammasini CSV qilib yuklab, AI qayerda xato qilayotganini tahlil qilishi mumkin.
"""
import csv
import io
import json
from datetime import datetime

from fastapi import APIRouter, Depends, HTTPException, Query, Response, status
from pydantic import BaseModel, Field
from sqlalchemy import select
from sqlalchemy.orm import Session

from .. import models as m
from .. import roles
from ..database import get_db
from ..deps import get_current_user
from ..ai_knowledge import builder as knowledge
from ..services import ai_tools
from ..services.namuna_ai import NamunaAI

router = APIRouter(prefix="/ai", tags=["ai"])


def _only_admin(user: m.User = Depends(get_current_user)) -> m.User:
    # require_roles "master" ni ham o'tkazadi, bu bo'lim esa faqat adminniki
    if user.role != roles.ADMIN:
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Namuna AI faqat admin uchun")
    return user


class AskIn(BaseModel):
    question: str = Field(min_length=1, max_length=300)
    previous: str | None = Field(default=None, max_length=300)  # «o'tgan oychi?» kabi davomiy savollar uchun


class AskRow(BaseModel):
    label: str
    value: str
    note: str | None = None


class AskOut(BaseModel):
    answer: str
    rows: list[AskRow] = []
    section: str | None = None
    section_label: str | None = None
    navigate: bool = False
    understood: bool = True
    suggestions: list[str] = []
    log_id: int | None = None
    tool: str | None = None  # AI qaysi vositani (function) ishlatdi
    action: dict | None = None  # tasdiq kutayotgan amal: POST /ai/actions/{id}/confirm
    clarify: bool = False  # aniqlashtiruvchi savol


class LogOut(BaseModel):
    id: int
    user_name: str | None = None
    question: str
    previous: str | None = None
    answer: str
    rows: list[AskRow] = []
    section: str | None = None
    understood: bool
    marked_wrong: bool
    feedback: str | None = None
    created_at: datetime


class FeedbackIn(BaseModel):
    wrong: bool = True
    comment: str | None = Field(default=None, max_length=1000)


@router.post("/ask", response_model=AskOut)
def ask(data: AskIn, db: Session = Depends(get_db), user: m.User = Depends(_only_admin)):
    out = NamunaAI(db, user=user).ask(data.question, data.previous)
    try:
        log = m.AiQuestionLog(
            user_id=user.id, user_name=user.full_name or user.username,
            question=data.question.strip()[:300], previous=(data.previous or None),
            answer=out["answer"], rows_json=json.dumps(out["rows"], ensure_ascii=False),
            section=out["section"], understood=bool(out["understood"]),
        )
        db.add(log)
        db.commit()
        out["log_id"] = log.id
    except Exception:
        # Yozib bo'lmasa ham javob beriladi
        db.rollback()
    return out


def _log_out(x: m.AiQuestionLog) -> LogOut:
    try:
        rows = json.loads(x.rows_json or "[]")
    except ValueError:
        rows = []
    return LogOut(id=x.id, user_name=x.user_name, question=x.question, previous=x.previous, answer=x.answer,
                  rows=rows, section=x.section, understood=x.understood, marked_wrong=x.marked_wrong,
                  feedback=x.feedback, created_at=x.created_at)


def _query(db: Session, only: str | None, limit: int):
    stmt = select(m.AiQuestionLog).order_by(m.AiQuestionLog.id.desc()).limit(min(max(limit, 1), 5000))
    if only == "not_understood":
        stmt = stmt.where(m.AiQuestionLog.understood.is_(False))
    elif only == "wrong":
        stmt = stmt.where(m.AiQuestionLog.marked_wrong.is_(True))
    return db.scalars(stmt).all()


@router.get("/log", response_model=list[LogOut])
def list_log(only: str | None = Query(None, description="not_understood | wrong"), limit: int = 300,
             db: Session = Depends(get_db), _: m.User = Depends(_only_admin)):
    return [_log_out(x) for x in _query(db, only, limit)]


@router.post("/log/{log_id}/feedback", response_model=LogOut)
def feedback(log_id: int, data: FeedbackIn, db: Session = Depends(get_db), _: m.User = Depends(_only_admin)):
    x = db.get(m.AiQuestionLog, log_id)
    if x is None:
        raise HTTPException(404, "Savol topilmadi")
    x.marked_wrong = data.wrong
    x.feedback = (data.comment or "").strip() or None
    db.commit()
    return _log_out(x)


@router.get("/actions")
def list_actions(limit: int = 100, db: Session = Depends(get_db), _: m.User = Depends(_only_admin)):
    """AI taklif qilgan va bajargan amallar jurnali (audit): kim, qachon, nima, natija yoki xato."""
    rows = db.scalars(select(m.AiAction).order_by(m.AiAction.id.desc()).limit(min(max(limit, 1), 1000))).all()
    return [ai_tools.action_out(a) for a in rows]


@router.post("/actions/{action_id}/confirm")
def confirm_action(action_id: int, db: Session = Depends(get_db), user: m.User = Depends(_only_admin)):
    """Foydalanuvchi tasdiqlagan rejani bajaradi (oddiy server funksiyalari va ularning tekshiruvlari bilan)."""
    a = ai_tools.execute(db, user, action_id)
    out = ai_tools.action_out(a)
    out["message"] = (_done_text(out) if a.status == "executed" else f"Bajarilmadi: {a.error}")
    return out


@router.post("/actions/{action_id}/cancel")
def cancel_action(action_id: int, db: Session = Depends(get_db), user: m.User = Depends(_only_admin)):
    out = ai_tools.action_out(ai_tools.cancel(db, user, action_id))
    out["message"] = "Amal bekor qilindi, hech narsa o'zgarmadi." if out["status"] == "cancelled" else \
        f"Amal {out['status']} holatida."
    return out


@router.get("/insights")
def insights(db: Session = Depends(get_db), _: m.User = Depends(_only_admin)):
    """Biznes tahlili: topilgan muammolar (daraja, dalil, tavsiya). Faqat o'qiydi, hech narsa o'zgartirmaydi."""
    from ..services.ai_insights import Insights
    return Insights(db).report()


@router.get("/daily-report")
def daily_report(day: str | None = Query(None, description="YYYY-MM-DD; bo'lmasa bugun"),
                 db: Session = Depends(get_db), _: m.User = Depends(_only_admin)):
    """Kunlik hisobot: savdo, tushum, xarajat, foyda, yangi mijozlar, qarzlar, ombor, ishlab chiqarish + metodika."""
    from ..services.ai_insights import Insights
    try:
        d = datetime.strptime(day, "%Y-%m-%d").date() if day else None
    except ValueError:
        raise HTTPException(400, "Sana YYYY-MM-DD ko'rinishida bo'lsin")
    return Insights(db).daily_report(d)


def _done_text(a: dict) -> str:
    res = a.get("result") or {}
    if a["tool"] == "create_sale":
        return f"Bajarildi: chek #{res.get('sale_id')} yaratildi."
    if a["tool"] == "register_payment":
        return "Bajarildi: to'lov kiritildi (" + ", ".join(f"chek #{p['sale_id']}" for p in res.get("payments", [])) + ")."
    if a["tool"] == "update_customer":
        return f"Bajarildi: mijoz #{res.get('customer_id')} yangilandi."
    if a["tool"] == "cancel_sale":
        return f"Bajarildi: chek #{res.get('sale_id')} bekor qilindi."
    return "Bajarildi."


@router.get("/knowledge")
def knowledge_summary(_: m.User = Depends(_only_admin)):
    """AI bilimlar bazasi: modullar, rollar, ma'lum kamchiliklar va statistika (API/jadval ro'yxatisiz)."""
    k = knowledge.load()
    return {key: k.get(key) for key in ("schema_version", "generated_at", "server_version", "stats", "roles",
                                         "modules", "known_issues")}


@router.post("/knowledge/refresh")
def knowledge_refresh(_: m.User = Depends(_only_admin)):
    """Bilimlar bazasini ishlab turgan koddan qayta quradi (bazadagi ma'lumotga tegmaydi)."""
    k = knowledge.refresh()
    return {"generated_at": k["generated_at"], "server_version": k["server_version"], "stats": k["stats"]}


def _cell(v) -> str:
    s = str(v if v is not None else "").replace("\r", " ").replace("\n", " ").strip()
    return "'" + s if s[:1] in ("=", "+", "-", "@") else s  # Excel formulasiga aylanmasin


@router.get("/log/export")
def export_log(only: str | None = None, db: Session = Depends(get_db), _: m.User = Depends(_only_admin)):
    buf = io.StringIO()
    w = csv.writer(buf, delimiter=";")
    w.writerow(["#", "Sana", "Kim", "Savol", "Oldingi savol", "Javob", "Jadval", "Bo'lim",
                "Tushundimi", "Noto'g'ri deb belgilangan", "Izoh"])
    for x in _query(db, only, 5000):
        o = _log_out(x)
        table = " | ".join(f"{r.label}: {r.value}" for r in o.rows)
        w.writerow([o.id, o.created_at.strftime("%d.%m.%Y %H:%M"), _cell(o.user_name), _cell(o.question),
                    _cell(o.previous), _cell(o.answer), _cell(table), o.section or "",
                    "ha" if o.understood else "yo'q", "ha" if o.marked_wrong else "", _cell(o.feedback)])
    name = f"Namuna_AI_savollar_{datetime.now().strftime('%Y_%m_%d')}.csv"
    return Response(content="\ufeff" + buf.getvalue(), media_type="text/csv; charset=utf-8",
                    headers={"Content-Disposition": f'attachment; filename="{name}"'})
