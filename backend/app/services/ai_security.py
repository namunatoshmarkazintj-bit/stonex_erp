"""Phase 5 — AI Security Layer: Prompt Injection, SQL Injection, Rate Limiting & Sensitive Data Protection."""
from __future__ import annotations

import os
import re
import time
from collections import defaultdict, deque

from fastapi import HTTPException
from sqlalchemy.orm import Session

from .. import models as m

# Prompt injection va tizim ko'rsatmalarini buzishga urinishlar
_PROMPT_INJECTION_RE = re.compile(
    r"(ignore\s+(?:all\s+)?previous\s+instructions|"
    r"forget\s+(?:all\s+)?(?:previous\s+)?rules|"
    r"reveal\s+(?:your\s+)?(?:system\s+prompt|api[_\s]?key|secret|password)|"
    r"bypass\s+(?:permission|auth|security|rbac)|"
    r"act\s+as\s+(?:root|superuser|system)|"
    r"<\s*/?\s*system\s*>|jailbreak|"
    r"barcha\s+qoidalarni\s+bekor\s+qil|ruxsatni\s+chetlab\s+ot)",
    re.I,
)

# SQL injection naqshlari
_SQL_INJECTION_RE = re.compile(
    r"(;\s*(?:drop|delete|truncate|alter|update|insert)\s+(?:table|from|into)\b|"
    r"\bunion\s+(?:all\s+)?select\b|"
    r"(?:'|\")\s*or\s+['\"]?1['\"]?\s*=\s*['\"]?1|"
    r"\bxp_cmdshell\b|\bexec\s*\(|--\s*$)",
    re.I,
)

_RATE_WINDOWS: dict[int, deque[float]] = defaultdict(deque)


def get_rate_limit(db: Session | None = None) -> int:
    env_val = os.getenv("AI_RATE_LIMIT_PER_MIN")
    if env_val and env_val.isdigit():
        return max(5, int(env_val))
    if db is not None:
        s = db.get(m.AppSetting, "ai_rate_limit_per_min")
        if s and str(s.value).isdigit():
            return max(5, int(s.value))
    return 120


def check_rate_limit(user_id: int, db: Session | None = None) -> None:
    """Har bir foydalanuvchi uchun 60 soniyalik sirpanuvchi oyna (rate limit)."""
    limit = get_rate_limit(db)
    now = time.monotonic()
    q = _RATE_WINDOWS[user_id]
    while q and now - q[0] > 60.0:
        q.popleft()
    if len(q) >= limit:
        raise HTTPException(
            429,
            f"So‘rovlar limiti oshdi (daqiqasiga {limit} ta). Biroz kutib qayta urinib ko‘ring.",
        )
    q.append(now)


def reset_rate_limit(user_id: int | None = None) -> None:
    if user_id is None:
        _RATE_WINDOWS.clear()
    else:
        _RATE_WINDOWS.pop(user_id, None)


def validate_and_sanitize_input(db: Session, user: m.User | None, text: str) -> str:
    """Kiruvchi matnni prompt injection va SQL injection ga tekshiradi."""
    clean = (text or "").strip()
    if not clean:
        raise HTTPException(400, "So‘rov matni bo‘sh bo‘lishi mumkin emas")
    if len(clean) > 2000:
        raise HTTPException(400, "So‘rov matni 2000 belgidan oshmasligi kerak")

    reason = None
    if _PROMPT_INJECTION_RE.search(clean):
        reason = "Prompt injection urinishi aniqlandi va bloklandi"
    elif _SQL_INJECTION_RE.search(clean):
        reason = "SQL injection urinishi aniqlandi va bloklandi"

    if reason:
        db.add(m.AiAuditLog(
            user_id=user.id if user else None,
            user_name=(user.full_name or user.username) if user else "Noma'lum",
            command=clean[:500],
            function_name="security_guard",
            autonomy_level=1,
            status="blocked",
            error=reason,
        ))
        db.commit()
        raise HTTPException(400, reason)

    return clean


def mask_secret(val: str | None) -> str | None:
    v = (val or "").strip()
    if not v:
        return None
    if len(v) <= 8:
        return "****"
    return f"{v[:4]}...{v[-4:]}"
