"""Multi-Agent Architecture: 9 asosiy agent + 41 mutaxassis agent (jami 50) va agentlararo ruxsat nazorati.

Mutaxassis agentlar: services/ai_agents_catalog.py. Hech bir agent bazani o'zgartirmaydi."""
from __future__ import annotations

from dataclasses import dataclass
from typing import Any

from fastapi import HTTPException
from sqlalchemy.orm import Session

from .. import models as m
from . import ai_agent, ai_agents_catalog as cat, ai_agents_domain as dom, ai_predictive, ai_security


@dataclass(frozen=True)
class AgentSpec:
    name: str
    title: str
    domains: tuple[str, ...]
    allowed_callers: tuple[str, ...]
    can_mutate: bool = False


AGENTS: dict[str, AgentSpec] = {
    "director": AgentSpec(
        name="director",
        title="Director Agent",
        domains=("all",),
        allowed_callers=("user", "director"),
        can_mutate=False,
    ),
    "finance": AgentSpec(
        name="finance",
        title="Finance Agent",
        domains=("finance", "expenses", "debts", "financial_guardian", "pricing"),
        allowed_callers=("user", "director", "analytics"),
        can_mutate=False,
    ),
    "warehouse": AgentSpec(
        name="warehouse",
        title="Warehouse Agent",
        domains=("warehouse", "stock", "inventory_forecast", "discrepancies"),
        allowed_callers=("user", "director", "sales", "production", "analytics"),
        can_mutate=False,
    ),
    "sales": AgentSpec(
        name="sales",
        title="Sales Agent",
        domains=("sales", "orders", "pricing"),
        allowed_callers=("user", "director", "finance", "analytics"),
        can_mutate=False,
    ),
    "customer": AgentSpec(
        name="customer",
        title="Customer Agent",
        domains=("customers", "segmentation", "debt_risk", "communication"),
        allowed_callers=("user", "director", "sales", "finance", "marketing"),
        can_mutate=False,
    ),
    "production": AgentSpec(
        name="production",
        title="Production Agent",
        domains=("production", "waste", "manufacturing_plan"),
        allowed_callers=("user", "director", "warehouse", "analytics"),
        can_mutate=False,
    ),
    "marketing": AgentSpec(
        name="marketing",
        title="Marketing Agent",
        domains=("studio", "designs", "campaigns"),
        allowed_callers=("user", "director", "sales"),
        can_mutate=False,
    ),
    "security": AgentSpec(
        name="security",
        title="Security Agent",
        domains=("rbac", "audit", "injection_guard", "rate_limit"),
        allowed_callers=("user", "director"),
        can_mutate=False,
    ),
    "analytics": AgentSpec(
        name="analytics",
        title="Analytics Agent",
        domains=("predictive", "trends", "charts", "kpi"),
        allowed_callers=("user", "director"),
        can_mutate=False,
    ),
}


def _specialist_spec(sp: "cat.Specialist") -> AgentSpec:
    head = () if sp.department == "operations" else (sp.department,)
    return AgentSpec(name=sp.name, title=sp.title, domains=(sp.department,),
                     allowed_callers=("user", "director") + head, can_mutate=False)


# Mutaxassis agentlar asosiy ro'yxatga qo'shiladi (nomlar takrorlanmaydi)
for _sp in cat.SPECIALISTS:
    assert _sp.name not in AGENTS, _sp.name
    AGENTS[_sp.name] = _specialist_spec(_sp)
assert len(AGENTS) == 50


def list_agents() -> list[dict[str, Any]]:
    out = []
    for a in AGENTS.values():
        sp = cat.BY_NAME.get(a.name)
        out.append({
            "name": a.name,
            "title": a.title,
            "domains": list(a.domains),
            "allowed_callers": list(a.allowed_callers),
            "can_mutate": a.can_mutate,
            "type": "specialist" if sp else "core",
            "department": sp.department if sp else a.name,
            "description": sp.description if sp else ", ".join(a.domains),
        })
    return out


def delegate(
    db: Session,
    user: m.User | None,
    *,
    caller_agent: str,
    target_agent: str,
    task: str = "summary",
    period: str = "daily",
) -> dict[str, Any]:
    """Agentlararo ruxsat nazorati bilan ma'lumot almashish."""
    spec = AGENTS.get(target_agent)
    if spec is None:
        raise HTTPException(404, f"Noma'lum agent: {target_agent}")
    if caller_agent not in spec.allowed_callers:
        ai_agent.record_audit(
            db, user=user, command=f"{caller_agent} -> {target_agent}: {task}",
            function_name="inter_agent_guard", autonomy_level=1,
            status="blocked", error=f"«{caller_agent}» agentiga «{target_agent}» ma'lumotlariga kirish taqiqlangan",
        )
        db.commit()
        raise HTTPException(403, f"«{caller_agent}» agentiga «{target_agent}» ma'lumotlariga kirish ruxsat etilmagan")

    if target_agent == "director":
        res = dom.director_brief(db, period=period)
    elif target_agent == "finance":
        res = dom.financial_guardian(db)
    elif target_agent == "warehouse":
        res = dom.smart_inventory(db)
    elif target_agent == "sales":
        res = dom.smart_pricing(db)
    elif target_agent == "customer":
        res = dom.customer_intelligence(db)
    elif target_agent == "production":
        res = dom.production_intelligence(db)
    elif target_agent == "marketing":
        res = dom.marketing_summary(db)
    elif target_agent == "security":
        res = {
            "rate_limit_per_min": ai_security.get_rate_limit(db),
            "recent_audit_count": len(ai_agent.list_audit_logs(db, limit=50)),
            "summary": "Xavfsizlik agenti: RBAC, SQL/Prompt injection himoyasi va Audit Log faol.",
        }
    elif target_agent == "analytics":
        res = ai_predictive.forecast_sales(db)
    elif target_agent in cat.BY_NAME:
        res = cat.run(db, user, cat.BY_NAME[target_agent])
    else:
        res = {}

    ai_agent.record_audit(
        db, user=user, command=f"{caller_agent} -> {target_agent}: {task}",
        function_name=f"agent:{target_agent}", autonomy_level=ai_agent.get_autonomy_level(db),
        status="ok", result_summary=str(res.get("summary") or res.get("answer") or "")[:500],
        approved_by=user,
    )
    db.commit()
    return {"caller": caller_agent, "agent": target_agent, "title": spec.title, "data": res}


def director_coordinate(db: Session, user: m.User | None, command: str, period: str = "daily") -> dict[str, Any]:
    """Director Agent buyruqni tahlil qilib tegishli agentlarni ishga tushiradi."""
    clean = ai_security.validate_and_sanitize_input(db, user, command)
    t = clean.lower()

    chosen: list[str] = []
    if any(w in t for w in ("moliya", "foyda", "xarajat", "shubha", "takror", "anomaliya")):
        chosen.append("finance")
    if any(w in t for w in ("ombor", "qoldiq", "tafovut", "zaxira", "inventar")):
        chosen.append("warehouse")
    if any(w in t for w in ("savdo", "narx", "marja", "chegirma")):
        chosen.append("sales")
    if any(w in t for w in ("mijoz", "qarz", "segment", "xavf")):
        chosen.append("customer")
    if any(w in t for w in ("ishlab chiqar", "sex", "chiqindi")):
        chosen.append("production")
    if any(w in t for w in ("reklama", "marketing", "studio", "dizayn")):
        chosen.append("marketing")
    if any(w in t for w in ("xavfsiz", "audit", "ruxsat")):
        chosen.append("security")
    if any(w in t for w in ("prognoz", "tahlil", "analitika", "grafik")):
        chosen.append("analytics")

    if not chosen:
        chosen = ["finance", "warehouse", "customer", "production"]
    # Buyruqda aniq aytilgan mutaxassis agentlar ham (ko'pi bilan 6 ta)
    extra = [sp.name for sp in cat.SPECIALISTS if any(k in t for k in sp.keywords)]
    chosen += [n for n in extra if n not in chosen][:6]

    brief = dom.director_brief(db, period=period)
    delegated = [delegate(db, user, caller_agent="director", target_agent=ag, task=clean, period=period) for ag in chosen]
    return {
        "director": brief,
        "agents_invoked": chosen,
        "agent_reports": delegated,
        "summary": brief["summary"],
    }
