"""Phase 6 — Advanced Enterprise AI Ecosystem Router (/ai/enterprise/*)."""
from __future__ import annotations

from fastapi import APIRouter, Depends, File, Form, HTTPException, Query, UploadFile
from pydantic import BaseModel, Field
from sqlalchemy import select
from sqlalchemy.orm import Session

from .. import models as m
from .. import roles
from ..database import get_db
from ..deps import get_current_user
from ..services import ai_agents_domain as dom
from ..services import ai_enterprise as ent
from ..services import ai_orchestrator as orch

router = APIRouter(prefix="/ai/enterprise", tags=["ai-enterprise"])


def _only_admin(user: m.User = Depends(get_current_user)) -> m.User:
    if user.role not in (roles.MASTER, roles.ADMIN):
        raise HTTPException(403, "Faqat admin uchun")
    return user


# ---------------------------------------------------------------- 1. MULTI-AGENT ARCHITECTURE
class DirectorIn(BaseModel):
    command: str = Field(min_length=2, max_length=1000)
    period: str = Field(default="daily")


class DelegateIn(BaseModel):
    caller_agent: str = Field(default="director")
    target_agent: str
    task: str = Field(default="summary")
    period: str = Field(default="daily")


@router.get("/agents")
def list_agents(_: m.User = Depends(_only_admin)):
    return orch.list_agents()


@router.post("/director/coordinate")
def director_coordinate(data: DirectorIn, db: Session = Depends(get_db), user: m.User = Depends(_only_admin)):
    return orch.director_coordinate(db, user, data.command, period=data.period)


@router.post("/agents/delegate")
def delegate_agent(data: DelegateIn, db: Session = Depends(get_db), user: m.User = Depends(_only_admin)):
    return orch.delegate(
        db, user,
        caller_agent=data.caller_agent,
        target_agent=data.target_agent,
        task=data.task,
        period=data.period,
    )


# ---------------------------------------------------------------- 2..7. SPECIALIST DOMAIN MODULES
@router.get("/director/brief")
def director_brief(period: str = "daily", db: Session = Depends(get_db), _: m.User = Depends(_only_admin)):
    return dom.director_brief(db, period=period)


@router.get("/inventory")
def smart_inventory(db: Session = Depends(get_db), _: m.User = Depends(_only_admin)):
    return dom.smart_inventory(db)


@router.get("/finance-guardian")
def financial_guardian(db: Session = Depends(get_db), _: m.User = Depends(_only_admin)):
    return dom.financial_guardian(db)


@router.get("/customers")
def customer_intelligence(db: Session = Depends(get_db), _: m.User = Depends(_only_admin)):
    return dom.customer_intelligence(db)


@router.get("/pricing")
def smart_pricing(db: Session = Depends(get_db), _: m.User = Depends(_only_admin)):
    return dom.smart_pricing(db)


@router.get("/production")
def production_intelligence(db: Session = Depends(get_db), _: m.User = Depends(_only_admin)):
    return dom.production_intelligence(db)


# ---------------------------------------------------------------- 8. DOCUMENT INTELLIGENCE
@router.post("/documents/analyze")
async def analyze_document(
    file: UploadFile = File(...),
    question: str = Form(""),
    propose_import: bool = Form(False),
    db: Session = Depends(get_db),
    user: m.User = Depends(_only_admin),
):
    data = await file.read()
    if not data:
        raise HTTPException(400, "Bo‘sh fayl yuborildi")
    if len(data) > 15 * 1024 * 1024:
        raise HTTPException(400, "Fayl hajmi 15 MB dan oshmasligi kerak")
    return ent.analyze_document(
        db, user,
        file_bytes=data,
        filename=file.filename or "doc.txt",
        question=question,
        propose_import=propose_import,
    )


# ---------------------------------------------------------------- 9. AI COMMUNICATION
class MessageIn(BaseModel):
    customer_id: int | None = None
    channel: str = Field(default="sms")
    recipient: str = Field(default="")
    message_text: str = Field(min_length=2, max_length=1000)


@router.get("/messages")
def list_messages(db: Session = Depends(get_db), _: m.User = Depends(_only_admin)):
    rows = db.scalars(select(m.AiMessageDraft).order_by(m.AiMessageDraft.id.desc()).limit(100)).all()
    return [ent._draft_out(d) for d in rows]


@router.post("/messages", status_code=201)
def create_message(data: MessageIn, db: Session = Depends(get_db), user: m.User = Depends(_only_admin)):
    return ent.prepare_message(
        db, user,
        customer_id=data.customer_id,
        channel=data.channel,
        recipient=data.recipient,
        message_text=data.message_text,
    )


@router.post("/messages/{draft_id}/confirm")
def confirm_message(draft_id: int, send: bool = True, db: Session = Depends(get_db), user: m.User = Depends(_only_admin)):
    return ent.confirm_message(db, user, draft_id, send=send)


# ---------------------------------------------------------------- 10. WORKFLOW BUILDER
class WorkflowIn(BaseModel):
    name: str = Field(min_length=2, max_length=160)
    trigger_type: str = Field(default="manual")
    condition: dict | None = None
    action_type: str = Field(default="notify")
    action_params: dict | None = None


@router.get("/workflows")
def list_workflows(db: Session = Depends(get_db), _: m.User = Depends(_only_admin)):
    rows = db.scalars(select(m.AiWorkflow).order_by(m.AiWorkflow.id.desc())).all()
    return [ent._wf_out(w) for w in rows]


@router.post("/workflows", status_code=201)
def create_workflow(data: WorkflowIn, db: Session = Depends(get_db), user: m.User = Depends(_only_admin)):
    return ent.create_workflow(
        db, user,
        name=data.name,
        trigger_type=data.trigger_type,
        condition=data.condition,
        action_type=data.action_type,
        action_params=data.action_params,
    )


@router.post("/workflows/{workflow_id}/run")
def run_workflow(workflow_id: int, db: Session = Depends(get_db), user: m.User = Depends(_only_admin)):
    return ent.run_workflow(db, user, workflow_id)


# ---------------------------------------------------------------- 11..14. GRAPH, DIAGNOSTICS, SEARCH, SIMULATOR
@router.get("/knowledge-graph")
def knowledge_graph(db: Session = Depends(get_db), _: m.User = Depends(_only_admin)):
    return ent.build_knowledge_graph(db)


@router.get("/diagnostics")
def self_diagnostics(db: Session = Depends(get_db), _: m.User = Depends(_only_admin)):
    return ent.self_diagnostics(db)


@router.get("/search")
def smart_search(q: str = Query(..., min_length=2), db: Session = Depends(get_db), _: m.User = Depends(_only_admin)):
    return ent.smart_search(db, q)


class SimulateIn(BaseModel):
    price_change_pct: float = 0.0
    cost_change_pct: float = 0.0
    volume_change_pct: float = 0.0
    extra_expense: float = 0.0
    days: int = Field(default=30, ge=1, le=365)


@router.post("/simulate")
def simulate(data: SimulateIn, db: Session = Depends(get_db), _: m.User = Depends(_only_admin)):
    return ent.simulate_business(
        db,
        price_change_pct=data.price_change_pct,
        cost_change_pct=data.cost_change_pct,
        volume_change_pct=data.volume_change_pct,
        extra_expense=data.extra_expense,
        days=data.days,
    )
