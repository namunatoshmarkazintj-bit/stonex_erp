"""Namuna AI: savol-javob, biznes tahlili va kunlik hisobot. Faqat admin uchun.

Savollar va javoblar `ai_question_logs` ga yoziladi: admin «Javob noto'g'ri» deb belgilashi
va hammasini CSV qilib yuklab, AI qayerda xato qilayotganini tahlil qilishi mumkin.
"""
import csv
import io
import json
import logging
import time
from datetime import datetime

from fastapi import APIRouter, Depends, File, Form, HTTPException, Query, Response, UploadFile, status
from pydantic import BaseModel, Field
from sqlalchemy import select
from sqlalchemy.orm import Session

from .. import models as m
from .. import roles
from ..database import get_db
from ..deps import get_current_user
from ..ai_knowledge import builder as knowledge
from ..services import (
    ai_agent,
    ai_evaluation,
    ai_memory,
    ai_models,
    ai_panel,
    ai_security,
    ai_tools,
    ai_vision,
    ai_voice,
)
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
    conversation_id: str | None = Field(default=None, max_length=64)  # suhbat konteksti (ilova har suhbatga beradi)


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
    context_used: bool = False  # oldingi so'rov filtrlandi («endi faqat 1-sortlarini»)
    interpreted_as: str | None = None  # ma'no bo'yicha tushunilgan savol
    chart: dict | None = None  # Phase 2 visual analytics (grafik/diagramma)
    duration_ms: int | None = None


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
    tool: str | None = None
    duration_ms: int | None = None
    rating: int = 0
    error: str | None = None
    created_at: datetime


class FeedbackIn(BaseModel):
    wrong: bool = True
    comment: str | None = Field(default=None, max_length=1000)
    rating: int | None = Field(default=None, ge=-1, le=1)  # 1 yaxshi, -1 noto'g'ri
    correct_question: str | None = Field(default=None, max_length=300)  # «aslida shuni so'ragandim»


class SettingsIn(BaseModel):
    answer_style: str | None = None  # short | normal | detailed
    alerts_enabled: bool | None = None  # menga AI ogohlantirishlari ko'rinsinmi
    alerts_global: bool | None = None  # AI ogohlantirishlari umuman yozilsinmi


class PhraseIn(BaseModel):
    phrase: str = Field(min_length=2, max_length=300)
    meaning: str = Field(min_length=2, max_length=300)


class ReviewIn(BaseModel):
    meaning: str | None = Field(default=None, max_length=300)  # tasdiqlashdan oldin tuzatish mumkin


@router.post("/ask", response_model=AskOut)
def ask(data: AskIn, db: Session = Depends(get_db), user: m.User = Depends(_only_admin)):
    ai_security.check_rate_limit(user.id, db)
    clean_q = ai_security.validate_and_sanitize_input(db, user, data.question)
    started = time.perf_counter()
    error = None
    cached = None if (data.previous or data.conversation_id) else ai_models.cache_get(user.id, clean_q)
    if cached is not None:
        out = cached
    else:
        try:
            ai = NamunaAI(db, user=user)
            ai.style = ai_panel.get_pref(db, user).answer_style
            out = ai.ask(clean_q, data.previous, data.conversation_id)
            if not data.previous and not data.conversation_id and out.get("tool") == "explain_program":
                ai_models.cache_put(user.id, clean_q, out)
        except Exception as e:  # noqa: BLE001 — xato jurnalga yoziladi, foydalanuvchiga tushunarli javob
            db.rollback()
            logging.getLogger(__name__).exception("Namuna AI xatosi")
            error = f"{type(e).__name__}: {e}"[:1000]
            out = {"answer": "Ichki xato yuz berdi, javob berolmadim. Xato AI panelidagi «Xatolar» ro‘yxatiga yozildi.",
                   "rows": [], "section": None, "section_label": None, "navigate": False, "understood": False,
                   "suggestions": [], "tool": None, "action": None, "clarify": False}
    out["duration_ms"] = int((time.perf_counter() - started) * 1000)
    try:
        log = m.AiQuestionLog(
            user_id=user.id, user_name=user.full_name or user.username,
            # Maxfiy qismlar (parol, karta, pasport) jurnalga yozilmaydi
            question=ai_memory.redact(clean_q)[:300], previous=ai_memory.redact(data.previous or None),
            answer=out["answer"], rows_json=json.dumps(out["rows"], ensure_ascii=False),
            section=out["section"], understood=bool(out["understood"]),
            conversation_id=data.conversation_id, tool=(out.get("tool") or None) and out["tool"][:64],
            duration_ms=out["duration_ms"], error=error,
        )
        db.add(log)
        db.flush()
        ai_models.record_token_usage(
            db, user_id=user.id, endpoint="/ai/ask",
            prompt_text=clean_q, completion_text=out.get("answer") or "",
            latency_ms=out["duration_ms"],
        )
        ai_evaluation.evaluate_interaction(
            db,
            command=clean_q,
            function_name=out.get("tool") or ("unknown" if not out.get("understood") else "answer"),
            understood_ok=bool(out.get("understood")),
            result_accurate=error is None and bool(out.get("answer")),
            error_occurred=error is not None,
            log_id=log.id,
        )
        db.commit()
        out["log_id"] = log.id
        ai_panel.auto_suggest(db, user, log)
    except Exception:
        # Yozib bo'lmasa ham javob beriladi
        db.rollback()
    return out


@router.post("/context/reset")
def reset_context(conversation_id: str | None = None, db: Session = Depends(get_db),
                  user: m.User = Depends(_only_admin)):
    """Yangi suhbat: qisqa xotira (oldingi so'rov filtrlari) tozalanadi. Doimiy sozlamalar qoladi."""
    q = m.AiContext.__table__.delete().where(m.AiContext.user_id == user.id)
    if conversation_id:
        q = q.where(m.AiContext.conversation_id == conversation_id)
    db.execute(q)
    db.commit()
    return {"status": "ok"}


def _log_out(x: m.AiQuestionLog) -> LogOut:
    try:
        rows = json.loads(x.rows_json or "[]")
    except ValueError:
        rows = []
    return LogOut(id=x.id, user_name=x.user_name, question=x.question, previous=x.previous, answer=x.answer,
                  rows=rows, section=x.section, understood=x.understood, marked_wrong=x.marked_wrong,
                  feedback=x.feedback, tool=x.tool, duration_ms=x.duration_ms, rating=x.rating or 0,
                  error=x.error, created_at=x.created_at)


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
def feedback(log_id: int, data: FeedbackIn, db: Session = Depends(get_db), user: m.User = Depends(_only_admin)):
    x = db.get(m.AiQuestionLog, log_id)
    if x is None:
        raise HTTPException(404, "Savol topilmadi")
    rating = data.rating if data.rating is not None else (-1 if data.wrong else 0)
    x.rating = rating
    x.marked_wrong = rating == -1
    x.feedback = (data.comment or "").strip() or None
    db.commit()
    if data.correct_question:
        # Faqat taklif: admin tasdiqlamaguncha AI buni ishlatmaydi
        ai_panel.suggest_phrase(db, x.question, data.correct_question, "feedback", user, x.id)
    return _log_out(x)


@router.get("/panel")
def ai_panel_stats(days: int = 30, db: Session = Depends(get_db), _: m.User = Depends(_only_admin)):
    """AI boshqaruv paneli: faoliyat, vositalar, amallar, xatolar, tezlik, baholar, bilimlar, o'rganish."""
    return ai_panel.panel(db, days)


@router.get("/settings")
def get_settings(db: Session = Depends(get_db), user: m.User = Depends(_only_admin)):
    return ai_panel.settings_out(db, user)


@router.put("/settings")
def put_settings(data: SettingsIn, db: Session = Depends(get_db), user: m.User = Depends(_only_admin)):
    return ai_panel.update_settings(db, user, data.model_dump())


@router.get("/learning")
def list_learning(status_: str | None = Query(None, alias="status"), db: Session = Depends(get_db),
                  _: m.User = Depends(_only_admin)):
    """O'rganish takliflari: «bu ibora = shu savol». pending — tasdiq kutmoqda."""
    q = select(m.AiLearnedPhrase).order_by(m.AiLearnedPhrase.id.desc()).limit(500)
    if status_:
        q = q.where(m.AiLearnedPhrase.status == status_)
    return [ai_panel.phrase_out(x) for x in db.scalars(q)]


@router.post("/learning", status_code=201)
def add_learning(data: PhraseIn, db: Session = Depends(get_db), user: m.User = Depends(_only_admin)):
    x = ai_panel.suggest_phrase(db, data.phrase, data.meaning, "manual", user)
    if x is None:
        raise HTTPException(409, "Bu ibora uchun taklif allaqachon bor yoki ma’no ibora bilan bir xil")
    return ai_panel.phrase_out(x)


@router.post("/learning/{phrase_id}/approve")
def approve_learning(phrase_id: int, data: ReviewIn | None = None, db: Session = Depends(get_db),
                     user: m.User = Depends(_only_admin)):
    """Tasdiqlash: ma'no AI uchun tushunarli va faqat o'qish/hisobot/oyna ochish bo'lsa."""
    return ai_panel.review_phrase(db, user, phrase_id, True, data.meaning if data else None)


@router.post("/learning/{phrase_id}/reject")
def reject_learning(phrase_id: int, db: Session = Depends(get_db), user: m.User = Depends(_only_admin)):
    return ai_panel.review_phrase(db, user, phrase_id, False)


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


@router.get("/memory")
def my_memory(conversation_id: str | None = None, db: Session = Depends(get_db), user: m.User = Depends(_only_admin)):
    """Foydalanuvchining o'z xotirasi, 5 tur bo'yicha. Boshqa foydalanuvchining xotirasi ko'rinmaydi."""
    return ai_memory.snapshot(db, user, conversation_id)


@router.delete("/memory/{note_id}")
def delete_memory(note_id: int, db: Session = Depends(get_db), user: m.User = Depends(_only_admin)):
    ai_memory.delete_note(db, user, note_id)
    return {"status": "ok"}


@router.get("/knowledge/status")
def knowledge_status(_: m.User = Depends(_only_admin)):
    """Bilimlar bazasi kod va bazaga mosmi: o'zgargan API/jadval/ustunlar, tavsifsiz yangi modullar,
    bazada yetishmayotgan ustunlar. «stale» bo'lsa AI eski bilimni fakt sifatida aytmaydi."""
    return knowledge.status(max_age=0)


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
    return {"generated_at": k["generated_at"], "server_version": k["server_version"], "stats": k["stats"],
            "unverified": k.get("unverified", []), "changes_since_previous": k.get("previous", {}).get("diff")}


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


@router.post("/voice")
async def voice_command(
    file: UploadFile | None = File(None),
    transcript: str = Form(""),
    history_json: str = Form("[]"),
    conversation_id: str | None = Form(None),
    db: Session = Depends(get_db),
    user: m.User = Depends(_only_admin),
):
    """Ovozli buyruq (audio fayl yoki matn) -> STT -> NamunaAI -> o'zbekcha ovozli javob."""
    t0 = time.perf_counter()
    audio_bytes: bytes | None = None
    filename = "voice.wav"
    if file is not None:
        filename = file.filename or "voice.wav"
        audio_bytes = await file.read()
        if len(audio_bytes) > 15 * 1024 * 1024:
            raise HTTPException(400, "Audio fayl hajmi 15 MB dan oshmasligi kerak")

    try:
        hist = json.loads(history_json or "[]")
        if not isinstance(hist, list):
            hist = []
    except ValueError:
        hist = []

    res = ai_voice.handle_voice_command(
        db, user, transcript=transcript, audio_bytes=audio_bytes, filename=filename, conversation_id=conversation_id
    )
    ms = int((time.perf_counter() - t0) * 1000)
    q_text = res["transcript"] or "[Ovozli buyruq]"
    log = m.AiQuestionLog(
        user_id=user.id,
        user_name=user.full_name,
        question=q_text[:500],
        answer=res["answer"],
        rows_json=json.dumps(res["rows"], ensure_ascii=False),
        section=res["section"],
        understood=not res["clarify"],
        tool=res["tool"] or "voice",
        duration_ms=ms,
    )
    db.add(log)
    db.commit()
    res["log_id"] = log.id
    return res


@router.post("/vision")
async def vision_analyze(
    file: UploadFile = File(...),
    question: str = Form(""),
    doc_hint: str | None = Form(None),
    db: Session = Depends(get_db),
    user: m.User = Depends(_only_admin),
):
    """Visual AI & OCR: rasm/hujjat tahlili, mahsulotni tanish va multimodal savol-javob."""
    t0 = time.perf_counter()
    data = await file.read()
    if not data:
        raise HTTPException(400, "Bo‘sh fayl yuborildi")
    if len(data) > 10 * 1024 * 1024:
        raise HTTPException(400, "Rasm hajmi 10 MB dan oshmasligi kerak")

    res = ai_vision.analyze_image(
        db,
        user,
        image_bytes=data,
        filename=file.filename or "upload.png",
        question=question,
        doc_hint=doc_hint,
    )
    ms = int((time.perf_counter() - t0) * 1000)
    log = m.AiQuestionLog(
        user_id=user.id,
        user_name=user.full_name,
        question=(question or f"[Rasm: {file.filename or 'upload.png'}]")[:500],
        answer=res["answer"],
        rows_json=json.dumps(res["rows"], ensure_ascii=False),
        understood=True,
        tool=f"vision:{res['doc_type']}",
        duration_ms=ms,
    )
    db.add(log)
    db.commit()
    res["log_id"] = log.id
    return res


# ---------------------------------------------------------------- Phase 4: Autonomous Agent & Smart Automation
class AutonomyIn(BaseModel):
    level: int = Field(ge=1, le=3)


class AgentExecIn(BaseModel):
    command: str = Field(min_length=2, max_length=1000)
    autonomy_level: int | None = Field(default=None, ge=1, le=3)


class TaskIn(BaseModel):
    title: str = Field(min_length=2, max_length=160)
    command: str = Field(min_length=2, max_length=1000)
    schedule_type: str = Field(default="daily")  # once | daily | weekly | monthly | conditional
    condition: dict | None = None
    autonomy_level: int = Field(default=3, ge=1, le=3)


@router.get("/agent/autonomy")
def get_autonomy(db: Session = Depends(get_db), _: m.User = Depends(_only_admin)):
    lvl = ai_agent.get_autonomy_level(db)
    return {"level": lvl, "label": ai_agent.LEVEL_LABELS[lvl], "levels": ai_agent.LEVEL_LABELS}


@router.put("/agent/autonomy")
def put_autonomy(data: AutonomyIn, db: Session = Depends(get_db), user: m.User = Depends(_only_admin)):
    res = ai_agent.set_autonomy_level(db, data.level)
    ai_agent.record_audit(
        db, user=user, command=f"Autonomy level -> {data.level}",
        function_name="set_autonomy_level", autonomy_level=data.level,
        changed_data=res, result_summary=res["label"], approved_by=user,
    )
    db.commit()
    return res


@router.post("/agent/execute")
def agent_execute(data: AgentExecIn, db: Session = Depends(get_db), user: m.User = Depends(_only_admin)):
    return ai_agent.run_multistep(db, user, data.command, autonomy_level=data.autonomy_level)


@router.get("/agent/advisor")
def agent_advisor(db: Session = Depends(get_db), _: m.User = Depends(_only_admin)):
    return ai_agent.business_advisor(db)


@router.post("/agent/proactive-scan")
def agent_proactive_scan(force: bool = False, db: Session = Depends(get_db), user: m.User = Depends(_only_admin)):
    res = ai_agent.proactive_scan(db, force=force)
    ai_agent.record_audit(
        db, user=user, command="Proaktiv hodisalar tekshiruvi",
        function_name="proactive_scan", autonomy_level=ai_agent.get_autonomy_level(db),
        result_summary=f"{res['alerts_count']} ta ogohlantirish", approved_by=user,
    )
    db.commit()
    return res


@router.get("/agent/tasks")
def list_agent_tasks(db: Session = Depends(get_db), _: m.User = Depends(_only_admin)):
    rows = db.scalars(select(m.AiAutomationTask).order_by(m.AiAutomationTask.id.desc())).all()
    return [ai_agent.task_out(t) for t in rows]


@router.post("/agent/tasks", status_code=201)
def create_agent_task(data: TaskIn, db: Session = Depends(get_db), user: m.User = Depends(_only_admin)):
    try:
        t = ai_agent.create_task(
            db, user,
            title=data.title,
            command=data.command,
            schedule_type=data.schedule_type,
            condition=data.condition,
            autonomy_level=data.autonomy_level,
        )
    except ValueError as e:
        raise HTTPException(400, str(e))
    return ai_agent.task_out(t)


@router.post("/agent/tasks/run-due")
def run_due_agent_tasks(db: Session = Depends(get_db), user: m.User = Depends(_only_admin)):
    return ai_agent.run_due_tasks(db, user)


@router.post("/agent/tasks/{task_id}/run")
def run_agent_task(task_id: int, db: Session = Depends(get_db), user: m.User = Depends(_only_admin)):
    try:
        return ai_agent.run_task(db, user, task_id)
    except ValueError as e:
        raise HTTPException(404, str(e))


@router.patch("/agent/tasks/{task_id}/toggle")
def toggle_agent_task(task_id: int, db: Session = Depends(get_db), _: m.User = Depends(_only_admin)):
    t = db.get(m.AiAutomationTask, task_id)
    if t is None:
        raise HTTPException(404, "Vazifa topilmadi")
    t.is_active = not t.is_active
    db.commit()
    return ai_agent.task_out(t)


@router.delete("/agent/tasks/{task_id}")
def delete_agent_task(task_id: int, db: Session = Depends(get_db), _: m.User = Depends(_only_admin)):
    t = db.get(m.AiAutomationTask, task_id)
    if t is None:
        raise HTTPException(404, "Vazifa topilmadi")
    db.delete(t)
    db.commit()
    return {"deleted": True, "id": task_id}


@router.get("/agent/recovery")
def agent_recovery(db: Session = Depends(get_db), _: m.User = Depends(_only_admin)):
    return ai_agent.get_recovery_report(db)


@router.post("/agent/tasks/{task_id}/retry")
def retry_agent_task(task_id: int, db: Session = Depends(get_db), user: m.User = Depends(_only_admin)):
    try:
        return ai_agent.retry_task(db, user, task_id)
    except ValueError as e:
        raise HTTPException(404, str(e))


@router.get("/agent/audit")
def agent_audit(limit: int = 100, db: Session = Depends(get_db), _: m.User = Depends(_only_admin)):
    return ai_agent.list_audit_logs(db, limit)


# ---------------------------------------------------------------- Phase 5: Unified AI Control Center, Memory, Models & Self-Evaluation
class ModelConfigIn(BaseModel):
    provider: str
    model_name: str


class BusinessRuleIn(BaseModel):
    key: str = Field(min_length=2, max_length=120)
    value: str = Field(min_length=2, max_length=1000)


class FixKnowledgeIn(BaseModel):
    phrase_id: int | None = None
    phrase: str = Field(min_length=2, max_length=300)
    correct_meaning: str = Field(min_length=2, max_length=300)


@router.get("/control-center")
def control_center(days: int = 30, db: Session = Depends(get_db), user: m.User = Depends(_only_admin)):
    """Phase 5: Yagona AI Boshqaruv Markazi (12 bo'lim)."""
    panel_data = ai_panel.panel(db, days)
    model_cfg = ai_models.get_active_config(db)
    usage = ai_models.get_usage_stats(db)
    eval_data = ai_evaluation.evaluation_summary(db, limit=20)
    kb_stat = knowledge.status(max_age=0)
    tasks = db.scalars(select(m.AiAutomationTask).order_by(m.AiAutomationTask.id.desc()).limit(50)).all()
    audits = ai_agent.list_audit_logs(db, limit=30)
    vision_logs = db.scalars(
        select(m.AiQuestionLog)
        .where(m.AiQuestionLog.tool.like("vision:%"))
        .order_by(m.AiQuestionLog.id.desc())
        .limit(20)
    ).all()
    mem_count = db.scalars(select(m.AiMemory).where(m.AiMemory.user_id == user.id)).all()
    ctx_count = db.scalars(select(m.AiContext).where(m.AiContext.user_id == user.id)).all()

    return {
        "overall_status": {
            "status": "healthy" if kb_stat.get("status") == "current" else "needs_refresh",
            "autonomy_level": ai_agent.get_autonomy_level(db),
            "modules_active": 14,
            "modules": [
                "AI Brain", "ERP Knowledge Base", "Long-term Memory",
                "Database Intelligence", "Business Intelligence", "Predictive AI",
                "Function Calling", "ERP Control", "Voice Assistant",
                "Visual AI", "Autonomous Agent", "Smart Automation",
                "Security Layer", "Audit System",
            ],
        },
        "memory_summary": {
            "long_term_items": len(mem_count),
            "short_term_contexts": len(ctx_count),
            "learned_phrases": len(db.scalars(select(m.AiLearnedPhrase)).all()),
        },
        "knowledge_base": kb_stat,
        "completed_tasks": audits,
        "automations": [ai_agent.task_out(t) for t in tasks],
        "voice_settings": {
            "tts_engine": "Windows SpeechSynthesizer (O'zbekcha formatlash)",
            "stt_engine": "Gemini Multimodal Audio" if model_cfg["gemini_ready"] else "Matn/Diktovka (GEMINI_API_KEY kutilmoqda)",
            "gemini_ready": model_cfg["gemini_ready"],
        },
        "vision_history": [
            {
                "id": v.id,
                "question": v.question,
                "tool": v.tool,
                "answer": v.answer[:240],
                "created_at": v.created_at.isoformat() if v.created_at else None,
            }
            for v in vision_logs
        ],
        "errors": panel_data.get("errors", []),
        "api_model_status": model_cfg,
        "token_usage": usage,
        "response_speed": {
            "avg_ms": usage["avg_latency_ms"],
            "cache_hits": usage["cache_hits"],
        },
        "activity_stats": {
            "panel": panel_data,
            "self_evaluation": eval_data,
        },
    }


@router.get("/memory/all")
def list_all_memory(db: Session = Depends(get_db), user: m.User = Depends(_only_admin)):
    long_term = db.scalars(
        select(m.AiMemory).where(m.AiMemory.user_id == user.id).order_by(m.AiMemory.id.desc()).limit(200)
    ).all()
    phrases = db.scalars(select(m.AiLearnedPhrase).order_by(m.AiLearnedPhrase.id.desc()).limit(200)).all()
    return {
        "memories": [
            {
                "id": x.id,
                "kind": x.kind,
                "fact_key": x.text.split(":", 1)[0] if ":" in x.text else x.kind,
                "fact_value": x.text,
                "created_at": x.created_at.isoformat() if x.created_at else None,
            }
            for x in long_term
        ],
        "phrases": [ai_panel.phrase_out(p) for p in phrases],
    }


@router.delete("/memory/{mem_id}")
def delete_memory_item(mem_id: int, db: Session = Depends(get_db), user: m.User = Depends(_only_admin)):
    x = db.get(m.AiMemory, mem_id)
    if x is None or x.user_id != user.id:
        raise HTTPException(404, "Xotira yozuvi topilmadi")
    db.delete(x)
    db.commit()
    return {"deleted": True, "id": mem_id}


@router.post("/memory/business-rule", status_code=201)
def add_business_rule(data: BusinessRuleIn, db: Session = Depends(get_db), user: m.User = Depends(_only_admin)):
    txt = f"{data.key.strip()}: {ai_memory.redact(data.value.strip())}"[:500]
    x = m.AiMemory(
        user_id=user.id,
        kind="business_rule",
        text=txt,
    )
    db.add(x)
    db.commit()
    db.refresh(x)
    return {"id": x.id, "kind": x.kind, "fact_key": data.key.strip(), "fact_value": x.text}


@router.put("/memory/fix")
def fix_knowledge_phrase(data: FixKnowledgeIn, db: Session = Depends(get_db), user: m.User = Depends(_only_admin)):
    if data.phrase_id is not None:
        return ai_panel.review_phrase(db, user, data.phrase_id, approve=True, meaning=data.correct_meaning)
    x = ai_panel.suggest_phrase(db, data.phrase, data.correct_meaning, "manual_fix", user)
    if x is None:
        raise HTTPException(409, "Bu ibora allaqachon mavjud")
    return ai_panel.review_phrase(db, user, x.id, approve=True, meaning=data.correct_meaning)


@router.get("/models")
def get_models(db: Session = Depends(get_db), _: m.User = Depends(_only_admin)):
    return {
        "config": ai_models.get_active_config(db),
        "usage": ai_models.get_usage_stats(db),
    }


@router.put("/models")
def update_model(data: ModelConfigIn, db: Session = Depends(get_db), user: m.User = Depends(_only_admin)):
    try:
        cfg = ai_models.set_active_config(db, data.provider, data.model_name)
    except ValueError as e:
        raise HTTPException(400, str(e))
    ai_agent.record_audit(
        db, user=user, command=f"Model -> {data.provider}/{data.model_name}",
        function_name="set_active_model", autonomy_level=ai_agent.get_autonomy_level(db),
        changed_data=cfg, result_summary=cfg["model_name"], approved_by=user,
    )
    db.commit()
    return cfg


@router.get("/evaluation")
def get_evaluation(limit: int = 50, db: Session = Depends(get_db), _: m.User = Depends(_only_admin)):
    return ai_evaluation.evaluation_summary(db, limit=limit)
