"""Namuna AI: savol-javob. Faqat admin uchun, bazani faqat o'qiydi.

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
    out = NamunaAI(db).ask(data.question, data.previous)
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
