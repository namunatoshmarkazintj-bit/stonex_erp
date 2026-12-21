"""Phase 5 — Model Provider Management, Token/Cost Tracking & Performance Cache."""
from __future__ import annotations

import json
import os
import time
from decimal import Decimal
from typing import Any

from sqlalchemy import func, select
from sqlalchemy.orm import Session

from .. import models as m
from .ai_security import mask_secret

MODEL_CONFIG_KEY = "ai_model_config"

SUPPORTED_PROVIDERS = {
    "local_hybrid": {
        "label": "Namuna Local Hybrid (Deterministic + DB)",
        "models": ["namuna-local-v5"],
        "requires_key": None,
        "cost_per_1k_usd": Decimal("0"),
    },
    "gemini": {
        "label": "Google Gemini (Multimodal STT/Vision/Text)",
        "models": ["gemini-2.5-flash", "gemini-2.5-pro"],
        "requires_key": "GEMINI_API_KEY",
        "cost_per_1k_usd": Decimal("0.00035"),
    },
    "openai": {
        "label": "OpenAI (External Adapter)",
        "models": ["gpt-4o-mini", "gpt-4o"],
        "requires_key": "OPENAI_API_KEY",
        "cost_per_1k_usd": Decimal("0.00060"),
    },
    "anthropic": {
        "label": "Anthropic Claude (External Adapter)",
        "models": ["claude-3-5-sonnet"],
        "requires_key": "ANTHROPIC_API_KEY",
        "cost_per_1k_usd": Decimal("0.00300"),
    },
}

# Qisqa muddatli (15 soniya) takroriy read-only so'rovlar keshi
_QUERY_CACHE: dict[tuple[int | None, str], tuple[float, dict[str, Any]]] = {}
_CACHE_TTL_SEC = 15.0
_CACHE_HITS = 0


def _key_status(env_name: str | None) -> tuple[bool, str | None]:
    if not env_name:
        return True, None
    val = (os.getenv(env_name) or "").strip()
    if not val and env_name == "GEMINI_API_KEY":
        val = (os.getenv("GOOGLE_API_KEY") or "").strip()
    return bool(val), mask_secret(val)


def get_active_config(db: Session) -> dict[str, Any]:
    s = db.get(m.AppSetting, MODEL_CONFIG_KEY)
    cfg = {"provider": "local_hybrid", "model_name": "namuna-local-v5"}
    if s and s.value:
        try:
            loaded = json.loads(s.value)
            if loaded.get("provider") in SUPPORTED_PROVIDERS:
                cfg["provider"] = loaded["provider"]
            if loaded.get("model_name"):
                cfg["model_name"] = loaded["model_name"]
        except ValueError:
            pass
    # Agar GEMINI_API_KEY mavjud bo'lsa va hali local_hybrid tanlangan bo'lsa ham holatini ko'rsatamiz
    meta = SUPPORTED_PROVIDERS[cfg["provider"]]
    key_ok, key_hint = _key_status(meta["requires_key"])
    gemini_ok, gemini_hint = _key_status("GEMINI_API_KEY")
    return {
        "provider": cfg["provider"],
        "provider_label": meta["label"],
        "model_name": cfg["model_name"],
        "api_configured": key_ok,
        "key_hint": key_hint,
        "gemini_ready": gemini_ok,
        "gemini_key_hint": gemini_hint,
        "supported_providers": {
            k: {
                "label": v["label"],
                "models": v["models"],
                "requires_key": v["requires_key"],
                "key_configured": _key_status(v["requires_key"])[0],
            }
            for k, v in SUPPORTED_PROVIDERS.items()
        },
    }


def set_active_config(db: Session, provider: str, model_name: str) -> dict[str, Any]:
    if provider not in SUPPORTED_PROVIDERS:
        raise ValueError(f"Qo'llab-quvvatlanmaydigan provayder: {provider}")
    allowed_models = SUPPORTED_PROVIDERS[provider]["models"]
    if model_name not in allowed_models:
        raise ValueError(f"{provider} uchun ruxsat etilgan modellar: {', '.join(allowed_models)}")
    payload = json.dumps({"provider": provider, "model_name": model_name}, ensure_ascii=False)
    s = db.get(m.AppSetting, MODEL_CONFIG_KEY)
    if s is None:
        db.add(m.AppSetting(key=MODEL_CONFIG_KEY, value=payload))
    else:
        s.value = payload
    db.commit()
    return get_active_config(db)


def estimate_tokens(text: str) -> int:
    return max(1, len((text or "").strip()) // 4) if text else 0


def record_token_usage(
    db: Session,
    *,
    user_id: int | None,
    endpoint: str,
    prompt_text: str,
    completion_text: str,
    latency_ms: int,
    provider_override: str | None = None,
) -> m.AiTokenUsage:
    cfg = get_active_config(db)
    provider = provider_override or cfg["provider"]
    model_name = cfg["model_name"]
    pt = estimate_tokens(prompt_text)
    ct = estimate_tokens(completion_text)
    tot = pt + ct
    rate = SUPPORTED_PROVIDERS.get(provider, SUPPORTED_PROVIDERS["local_hybrid"])["cost_per_1k_usd"]
    cost = (Decimal(tot) / Decimal(1000)) * rate

    row = m.AiTokenUsage(
        user_id=user_id,
        provider=provider,
        model_name=model_name,
        endpoint=endpoint[:48],
        prompt_tokens=pt,
        completion_tokens=ct,
        total_tokens=tot,
        estimated_cost_usd=cost.quantize(Decimal("0.000001")),
        latency_ms=max(0, int(latency_ms)),
    )
    db.add(row)
    db.flush()
    return row


def get_usage_stats(db: Session) -> dict[str, Any]:
    totals = db.execute(
        select(
            func.count(m.AiTokenUsage.id),
            func.coalesce(func.sum(m.AiTokenUsage.prompt_tokens), 0),
            func.coalesce(func.sum(m.AiTokenUsage.completion_tokens), 0),
            func.coalesce(func.sum(m.AiTokenUsage.total_tokens), 0),
            func.coalesce(func.sum(m.AiTokenUsage.estimated_cost_usd), 0),
            func.coalesce(func.avg(m.AiTokenUsage.latency_ms), 0),
        )
    ).one()
    return {
        "requests": int(totals[0] or 0),
        "prompt_tokens": int(totals[1] or 0),
        "completion_tokens": int(totals[2] or 0),
        "total_tokens": int(totals[3] or 0),
        "estimated_cost_usd": float(totals[4] or 0),
        "avg_latency_ms": int(round(float(totals[5] or 0))),
        "cache_hits": _CACHE_HITS,
    }


def cache_get(user_id: int | None, key_text: str) -> dict[str, Any] | None:
    global _CACHE_HITS
    k = (user_id, key_text.strip().lower())
    hit = _QUERY_CACHE.get(k)
    if hit and (time.monotonic() - hit[0]) <= _CACHE_TTL_SEC:
        _CACHE_HITS += 1
        return dict(hit[1])
    return None


def cache_put(user_id: int | None, key_text: str, value: dict[str, Any]) -> None:
    # Faqat read-only (actionsiz) javoblarni keshlaymiz
    if value.get("action") or not value.get("understood"):
        return
    if len(_QUERY_CACHE) > 250:
        _QUERY_CACHE.clear()
    _QUERY_CACHE[(user_id, key_text.strip().lower())] = (time.monotonic(), dict(value))


def cache_clear() -> None:
    _QUERY_CACHE.clear()
