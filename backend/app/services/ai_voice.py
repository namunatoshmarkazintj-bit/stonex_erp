"""Namuna Tosh Jilo ERP — Ovozli yordamchi (Uzbek STT / TTS formatting, Phase 3)."""
from __future__ import annotations

import base64
import os
import re
from pathlib import Path
from typing import Any

import httpx
from sqlalchemy.orm import Session

from .. import models as m
from .namuna_ai import NamunaAI

_AUDIO_MIME = {
    ".wav": "audio/wav",
    ".mp3": "audio/mp3",
    ".m4a": "audio/mp4",
    ".ogg": "audio/ogg",
    ".webm": "audio/webm",
}


def _gemini_key() -> str:
    return (os.getenv("GEMINI_API_KEY") or os.getenv("GOOGLE_API_KEY") or "").strip()


def format_uzbek_voice_text(text: str) -> str:
    """Matndagi raqam va belgilarni o'zbekcha ovozli o'qishga moslaydi."""
    if not text:
        return ""

    def _money_sub(match: re.Match) -> str:
        raw_num = re.sub(r"[\s\u00a0,]", "", match.group(1))
        try:
            n = int(float(raw_num))
        except Exception:
            return match.group(0)
        parts = []
        if n >= 1_000_000_000:
            mlrd = n // 1_000_000_000
            parts.append(f"{mlrd} milliard")
            n %= 1_000_000_000
        if n >= 1_000_000:
            mln = n // 1_000_000
            parts.append(f"{mln} million")
            n %= 1_000_000
        if n >= 1_000:
            ming = n // 1_000
            parts.append(f"{ming} ming")
            n %= 1_000
        if n > 0 or not parts:
            parts.append(str(n))
        return " ".join(parts) + " so‘m"

    out = re.sub(r"(\d[\d\s\u00a0]*(?:[.,]\d+)?)\s*(?:so['‘’`]m|som)\b", _money_sub, text, flags=re.I)
    out = out.replace("m²", "kvadrat metr").replace("×", " ga ")
    out = re.sub(r"[•#*_`]", " ", out)
    out = re.sub(r"\s+", " ", out).strip()
    return out


def transcribe_uzbek_audio(audio_bytes: bytes, filename: str = "voice.wav") -> tuple[str | None, str | None]:
    """O'zbek tilidagi audioni matnga aylantiradi (Gemini Audio orqali). Qaytaradi: (matn, xato_xabari)."""
    key = _gemini_key()
    if not key:
        return None, "Ovozni matnga aylantirish (STT) uchun GEMINI_API_KEY sozlanmagan."
    if not audio_bytes:
        return None, "Bo‘sh audio fayl yuborildi."

    ext = Path(filename or "voice.wav").suffix.lower()
    mime = _AUDIO_MIME.get(ext, "audio/wav")
    b64 = base64.b64encode(audio_bytes).decode("ascii")
    payload = {
        "contents": [{
            "parts": [
                {
                    "text": (
                        "Ushbu audio yozuvdagi o'zbek tilidagi nutqni aniq matnga aylantiring. "
                        "Faqat aytilgan so'zlarni yozing, qo'shimcha izoh qo'shmang."
                    )
                },
                {"inline_data": {"mime_type": mime, "data": b64}},
            ]
        }],
        "generationConfig": {"temperature": 0.0},
    }
    url = f"https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent?key={key}"
    try:
        with httpx.Client(timeout=25.0) as client:
            resp = client.post(url, json=payload)
        if resp.status_code != 200:
            return None, f"STT xizmati xatosi ({resp.status_code})."
        body = resp.json()
        txt = (body["candidates"][0]["content"]["parts"][0]["text"] or "").strip()
        if not txt:
            return None, "Audiodan nutq aniqlanmadi."
        return txt, None
    except Exception as e:
        return None, f"STT ulanish xatosi: {e}"


def handle_voice_command(
    db: Session,
    user: m.User | None,
    *,
    transcript: str | None = None,
    audio_bytes: bytes | None = None,
    filename: str = "voice.wav",
    conversation_id: str | None = None,
) -> dict[str, Any]:
    """Ovozli buyruqni (audio yoki matn) qayta ishlaydi va ovozli javob tayyorlaydi."""
    api_configured = bool(_gemini_key())
    clean_text = (transcript or "").strip()
    stt_error: str | None = None

    if not clean_text and audio_bytes is not None:
        clean_text, stt_error = transcribe_uzbek_audio(audio_bytes, filename=filename)

    if not clean_text:
        msg = stt_error or "Ovozli buyruq matni kiritilmadi."
        return {
            "transcript": "",
            "answer": msg,
            "voice_text": format_uzbek_voice_text(msg),
            "api_configured": api_configured,
            "rows": [],
            "chart": None,
            "section": None,
            "navigate": False,
            "tool": "voice_stt",
            "clarify": True,
            "action": None,
        }

    reply = NamunaAI(db, user=user).ask(clean_text, conversation_id=conversation_id)
    answer = reply.get("answer") or ""
    voice_text = format_uzbek_voice_text(answer)
    return {
        "transcript": clean_text,
        "answer": answer,
        "voice_text": voice_text,
        "api_configured": api_configured,
        "rows": reply.get("rows") or [],
        "chart": reply.get("chart"),
        "section": reply.get("section"),
        "navigate": bool(reply.get("navigate")),
        "tool": reply.get("tool"),
        "clarify": not bool(reply.get("understood", True)),
        "action": reply.get("action"),
    }
