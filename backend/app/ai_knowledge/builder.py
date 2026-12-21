"""ERP bilimlar bazasini KODDAN avtomatik yig'ish va saqlash.

API yo'llari, ularning ruxsatlari, jadvallar va rollar to'g'ridan-to'g'ri ishlab turgan koddan
olinadi, shuning uchun hujjat bilan kod bir-biridan ajralib qolmaydi. Modullar tavsifi
`modules.py` dan (qo'lda tekshirilgan) qo'shiladi.

Fayl: app/ai_knowledge/erp_knowledge.json — server ishga tushganda shu tayyor fayl o'qiladi
(AI tizimni har safar boshidan o'rganmaydi). Yangilash: `python scripts/build_ai_knowledge.py`
yoki admin uchun POST /ai/knowledge/refresh.
"""
from __future__ import annotations

import inspect
import json
from datetime import datetime, timezone
from pathlib import Path

from fastapi.routing import APIRoute

from .. import roles
from .business import DATA_DICTIONARY, METRICS, UNIT_RULES
from .modules import KNOWN_ISSUES, MODULES

KNOWLEDGE_FILE = Path(__file__).resolve().parent / "erp_knowledge.json"
SCHEMA_VERSION = 1

ROLE_TITLES = {
    "master": "Master (tizim muhandisi)", "admin": "Admin (xo'jayin)", "boshliq": "Boshliq",
    "kassir": "Kassir", "ishchi": "Ishchi", "haydovchi": "Haydovchi",
    "ish_boshqaruvchi": "Ish boshqaruvchi", "studio": "Reklama Studio (monitor)",
}


def _router_modules():
    from ..routers import (ai, attendance, auth, backup, customers, deliveries, finance, maintenance,
                           notifications, production, products, public, sales, stock, studio, users)
    from ..routers import settings as settings_router
    return {"auth": auth, "users": users, "products": products, "stock": stock, "customers": customers,
            "sales": sales, "production": production, "finance": finance, "notifications": notifications,
            "attendance": attendance, "deliveries": deliveries, "settings": settings_router, "backup": backup,
            "maintenance": maintenance, "studio": studio, "ai": ai, "public": public}


def _access(route: APIRoute) -> dict:
    """Ruxsatni dependency zanjiridan aniqlaydi: ochiq / har qanday kirgan / aniq rollar."""
    allowed: set[str] = set()
    needs_login = False
    admin_only = False

    def walk(dep):
        nonlocal needs_login, admin_only
        for d in dep.dependencies:
            fn = d.call
            name = getattr(fn, "__name__", "")
            if name == "get_current_user":
                needs_login = True
            if name == "_only_admin":
                needs_login = admin_only = True
            for cell in (getattr(fn, "__closure__", None) or ()):
                try:
                    v = cell.cell_contents
                except ValueError:
                    continue
                if isinstance(v, tuple) and v and all(isinstance(x, str) and x in roles.ALL_ROLES for x in v):
                    allowed.update(v)
                    needs_login = True
            walk(d)

    walk(route.dependant)
    if admin_only:
        return {"level": "roles", "roles": ["admin"], "note": "faqat admin (master ham emas)"}
    if allowed:
        # require_roles master'ni har doim o'tkazadi (app/deps.py)
        return {"level": "roles", "roles": sorted(allowed | {roles.MASTER})}
    return {"level": "login" if needs_login else "public", "roles": []}


def collect_api() -> list[dict]:
    out = []
    for module, mod in _router_modules().items():
        for r in mod.router.routes:
            if not isinstance(r, APIRoute):
                continue
            doc = (inspect.getdoc(r.endpoint) or "").strip().splitlines()
            out.append({"module": module, "method": "/".join(sorted(r.methods)), "path": r.path,
                        "summary": doc[0] if doc else "", "access": _access(r)})
    return out


def collect_tables() -> list[dict]:
    from ..database import Base
    from .. import models  # noqa: F401  (jadvallarni ro'yxatdan o'tkazish)
    tables = []
    for name, t in Base.metadata.tables.items():
        tables.append({
            "name": name,
            "columns": [{"name": c.name, "type": str(c.type), "nullable": bool(c.nullable),
                         "primary_key": bool(c.primary_key),
                         "fk": [f"{fk.column.table.name}.{fk.column.name}" for fk in c.foreign_keys]}
                        for c in t.columns],
        })
    return tables


def build() -> dict:
    from ..main import app  # versiya satri uchun
    version = ""
    for r in app.routes:
        if getattr(r, "path", None) == "/" and isinstance(r, APIRoute):
            try:
                version = r.endpoint().get("version", "")
            except Exception:
                pass
    api = collect_api()
    tables = collect_tables()
    table_names = {t["name"] for t in tables}
    modules = []
    for mod in MODULES:
        m = dict(mod)
        m["api"] = [f"{a['method']} {a['path']}" for a in api if a["module"] in mod["routers"]]
        m["tables"] = [t for t in mod["tables"] if t in table_names]
        modules.append(m)
    return {
        "schema_version": SCHEMA_VERSION,
        "generated_at": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        "server_version": version,
        "roles": [{"code": r, "title": ROLE_TITLES.get(r, r)} for r in roles.ALL_ROLES],
        "modules": modules,
        "api": api,
        "tables": tables,
        "known_issues": KNOWN_ISSUES,
        "business": {"data_dictionary": DATA_DICTIONARY, "unit_rules": UNIT_RULES, "metrics": METRICS},
        "stats": {"api": len(api), "tables": len(tables), "modules": len(modules)},
    }


def save(data: dict) -> Path:
    KNOWLEDGE_FILE.write_text(json.dumps(data, ensure_ascii=False, indent=1), encoding="utf-8")
    return KNOWLEDGE_FILE


_cache: dict | None = None


def load() -> dict:
    """Tayyor bilimlar faylini o'qiydi (bir marta). Fayl yo'q bo'lsa koddan quriladi."""
    global _cache
    if _cache is None:
        try:
            _cache = json.loads(KNOWLEDGE_FILE.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            _cache = build()
    return _cache


def refresh() -> dict:
    """Koddan qayta quradi, faylga yozadi va xotiradagisini almashtiradi."""
    global _cache
    data = build()
    try:
        save(data)
    except OSError:
        pass  # Faqat o'qiladigan diskda ham xotiradagisi yangilanadi
    _cache = data
    return data
