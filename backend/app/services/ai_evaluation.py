"""Phase 5 — Self-Evaluation: AI o'z javoblari va vazifalarini baholaydi hamda takliflar yaratadi."""
from __future__ import annotations

from typing import Any

from sqlalchemy import func, select
from sqlalchemy.orm import Session

from .. import models as m


def evaluate_interaction(
    db: Session,
    *,
    command: str,
    function_name: str,
    understood_ok: bool,
    result_accurate: bool,
    error_occurred: bool,
    user_confirmed: bool | None = None,
    log_id: int | None = None,
    audit_id: int | None = None,
) -> m.AiSelfEvaluation:
    """Har bir bajarilgan savol/vazifani 5 mezon bo'yicha baholaydi."""
    correct_function = bool(function_name and function_name not in ("unknown", "none", ""))
    score = 0
    if understood_ok:
        score += 30
    if correct_function:
        score += 25
    if result_accurate:
        score += 25
    if not error_occurred:
        score += 20

    suggestion = None
    if not understood_ok:
        suggestion = f"«{command[:80]}» iborasini o‘rganish taklifiga qo‘shish tavsiya etiladi."
    elif error_occurred:
        suggestion = f"«{function_name}» funksiyasida xatolik yuz berdi — parametrlar va ruxsatlarni tekshiring."
    elif user_confirmed is False:
        suggestion = f"Foydalanuvchi «{function_name}» rejasini rad etdi — aniqlashtiruvchi savol qo‘shish kerak."

    ev = m.AiSelfEvaluation(
        log_id=log_id,
        audit_id=audit_id,
        command=command[:500],
        function_name=(function_name or "unknown")[:64],
        understood_ok=understood_ok,
        correct_function=correct_function,
        result_accurate=result_accurate,
        error_occurred=error_occurred,
        user_confirmed=user_confirmed,
        score_pct=score,
        suggestion=suggestion,
    )
    db.add(ev)
    db.flush()
    return ev


def evaluation_summary(db: Session, limit: int = 50) -> dict[str, Any]:
    stats = db.execute(
        select(
            func.count(m.AiSelfEvaluation.id),
            func.coalesce(func.avg(m.AiSelfEvaluation.score_pct), 0),
            func.sum(func.cast(m.AiSelfEvaluation.error_occurred, m.Integer)),
        )
    ).one()
    recent = db.scalars(
        select(m.AiSelfEvaluation).order_by(m.AiSelfEvaluation.id.desc()).limit(max(1, min(limit, 200)))
    ).all()
    return {
        "total_evaluated": int(stats[0] or 0),
        "avg_score_pct": round(float(stats[1] or 0), 1),
        "error_count": int(stats[2] or 0),
        "recent": [
            {
                "id": e.id,
                "command": e.command,
                "function_name": e.function_name,
                "understood_ok": e.understood_ok,
                "correct_function": e.correct_function,
                "result_accurate": e.result_accurate,
                "error_occurred": e.error_occurred,
                "user_confirmed": e.user_confirmed,
                "score_pct": e.score_pct,
                "suggestion": e.suggestion,
                "created_at": e.created_at.isoformat() if e.created_at else None,
            }
            for e in recent
        ],
    }
