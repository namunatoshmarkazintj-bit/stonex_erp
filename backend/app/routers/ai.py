"""Namuna AI: savol-javob. Faqat admin uchun, bazani faqat o'qiydi."""
from fastapi import APIRouter, Depends, HTTPException, status
from pydantic import BaseModel, Field
from sqlalchemy.orm import Session

from .. import models as m
from .. import roles
from ..database import get_db
from ..deps import get_current_user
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


@router.post("/ask", response_model=AskOut)
def ask(data: AskIn, db: Session = Depends(get_db), _: m.User = Depends(_only_admin)):
    return NamunaAI(db).ask(data.question, data.previous)
