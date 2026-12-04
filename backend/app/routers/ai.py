"""AI yordamchi endpointlari. Faqat admin, boshliq va master uchun."""
from typing import Literal

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field
from sqlalchemy.orm import Session

from .. import models as m
from .. import roles
from ..database import get_db
from ..deps import require_roles
from ..services import ai_assistant

router = APIRouter(tags=["ai"])
_allowed = require_roles(roles.ADMIN, roles.HEAD)  # master har doim ruxsatli (require_roles ichida)

MAX_HISTORY = 20
MAX_MESSAGE_LEN = 4000


class ChatMessage(BaseModel):
    role: Literal["user", "assistant"]
    content: str = Field(min_length=1, max_length=20000)


class ChatIn(BaseModel):
    messages: list[ChatMessage] = Field(min_length=1)


class ChatOut(BaseModel):
    answer: str
    tools: list[str] = []


@router.get("/ai/status")
def ai_status(_: m.User = Depends(_allowed)):
    import os
    return {"enabled": bool(os.getenv("ANTHROPIC_API_KEY")), "model": ai_assistant.MODEL}


@router.post("/ai/chat", response_model=ChatOut)
def ai_chat(data: ChatIn, db: Session = Depends(get_db), user: m.User = Depends(_allowed)):
    history = [msg.model_dump() for msg in data.messages][-MAX_HISTORY:]
    # Tarix user bilan boshlanib, user bilan tugashi kerak
    while history and history[0]["role"] != "user":
        history.pop(0)
    if not history or history[-1]["role"] != "user":
        raise HTTPException(400, "Oxirgi xabar savol bo'lishi kerak")
    if len(history[-1]["content"]) > MAX_MESSAGE_LEN:
        raise HTTPException(400, f"Savol juda uzun (maksimum {MAX_MESSAGE_LEN} belgi)")
    try:
        result = ai_assistant.chat(db, history, user.full_name)
    except ai_assistant.AIConfigError as e:
        raise HTTPException(503, str(e))
    return ChatOut(answer=result["answer"], tools=result["tools"])
