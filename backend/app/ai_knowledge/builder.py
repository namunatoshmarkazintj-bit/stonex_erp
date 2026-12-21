"""ERP bilimlar bazasini KODDAN avtomatik yig'ish va saqlash.

API yo'llari, ularning ruxsatlari, jadvallar va rollar to'g'ridan-to'g'ri ishlab turgan koddan
olinadi, shuning uchun hujjat bilan kod bir-biridan ajralib qolmaydi. Modullar tavsifi
`modules.py` dan (qo'lda tekshirilgan) qo'shiladi.

Fayl: app/ai_knowledge/erp_knowledge.json — server ishga tushganda shu tayyor fayl o'qiladi
(AI tizimni har safar boshidan o'rganmaydi). Yangilash: `python scripts/build_ai_knowledge.py`
yoki admin uchun POST /ai/knowledge/refresh.
"""
from __future__ import annotations

import hashlib
import inspect
import json
import time
from datetime import datetime, timezone
from pathlib import Path

from fastapi.routing import APIRoute

from .. import roles
from .business import DATA_DICTIONARY, METRICS, UNIT_RULES
from .domains import DOMAINS, INFRA_ROUTERS, PRODUCT_RULES
from .modules import KNOWN_ISSUES, MODULES

KNOWLEDGE_FILE = Path(__file__).resolve().parent / "erp_knowledge.json"
SCHEMA_VERSION = 2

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
        "business": {"data_dictionary": DATA_DICTIONARY, "unit_rules": UNIT_RULES, "metrics": METRICS,
                     "product_rules": PRODUCT_RULES},
        "domains": DOMAINS,
        "stats": {"api": len(api), "tables": len(tables), "modules": len(modules), "domains": len(DOMAINS)},
        "fingerprint": fingerprint(api, tables),
    }


def fingerprint(api: list[dict], tables: list[dict]) -> str:
    """Kod tuzilmasining barmoq izi: API yo'llari + ruxsatlar + jadvallar va ustunlar + modullar."""
    parts = sorted(f"{a['method']} {a['path']} {json.dumps(a['access'], sort_keys=True)}" for a in api)
    parts += sorted(f"T {t['name']} " + ",".join(sorted(f"{c['name']}:{c['type']}" for c in t["columns"]))
                    for t in tables)
    parts += sorted(f"M {m['key']} {','.join(m['routers'])}" for m in MODULES)
    return hashlib.sha256("\n".join(parts).encode("utf-8")).hexdigest()[:16]


def _diff(saved: dict, live: dict) -> dict:
    s_api = {f"{a['method']} {a['path']}": a["access"] for a in saved.get("api", [])}
    l_api = {f"{a['method']} {a['path']}": a["access"] for a in live["api"]}
    s_tab = {t["name"]: {c["name"] for c in t["columns"]} for t in saved.get("tables", [])}
    l_tab = {t["name"]: {c["name"] for c in t["columns"]} for t in live["tables"]}
    return {
        "api_added": sorted(set(l_api) - set(s_api)), "api_removed": sorted(set(s_api) - set(l_api)),
        "access_changed": sorted(k for k in set(s_api) & set(l_api) if s_api[k] != l_api[k]),
        "tables_added": sorted(set(l_tab) - set(s_tab)), "tables_removed": sorted(set(s_tab) - set(l_tab)),
        "columns_changed": sorted(f"{t}: +{sorted(l_tab[t] - s_tab[t])} −{sorted(s_tab[t] - l_tab[t])}"
                                  for t in set(s_tab) & set(l_tab) if s_tab[t] != l_tab[t]),
    }


def verify(live: dict) -> list[str]:
    """Qo'lda yozilgan bilimlarni ishlab turgan kod bilan tekshiradi. Qaytaradi: tasdiqlanmagan narsalar."""
    problems = []
    routers = {a["module"] for a in live["api"]}
    covered = {r for mod in MODULES for r in mod["routers"]}
    for r in sorted(routers - covered - set(INFRA_ROUTERS)):
        problems.append(f"Yangi modul «{r}»: bilimlar bazasida tavsifi yo'q (AI u haqida taxmin qilmaydi)")
    for mod in MODULES:
        for r in mod["routers"]:
            if r not in routers:
                problems.append(f"«{mod['title']}»: router «{r}» kodda topilmadi")
    names = {t["name"] for t in live["tables"]}
    for mod in MODULES:
        for t in mod["tables"]:
            if t not in names:
                problems.append(f"«{mod['title']}»: jadval «{t}» kodda yo'q")
    keys = {mod["key"] for mod in MODULES}
    for d in DOMAINS:
        for k in d["modules"]:
            if k not in keys:
                problems.append(f"Bo'lim «{d['title']}»: modul «{k}» yo'q")
    return problems


def db_drift() -> list[str]:
    """Haqiqiy bazada modelda bor-u bazada yo'q jadval va ustunlar (migratsiya qilinmagan)."""
    from sqlalchemy import inspect as sa_inspect

    from ..database import Base, engine
    out = []
    try:
        insp = sa_inspect(engine)
        existing = set(insp.get_table_names())
        for name, t in Base.metadata.tables.items():
            if name not in existing:
                out.append(f"Bazada jadval yo'q: {name}")
                continue
            cols = {c["name"] for c in insp.get_columns(name)}
            missing = [c.name for c in t.columns if c.name not in cols]
            if missing:
                out.append(f"{name}: bazada ustun yo'q — {', '.join(missing)}")
    except Exception as e:  # noqa: BLE001
        out.append(f"Bazani tekshirib bo'lmadi: {type(e).__name__}")
    return out


_status_cache: tuple[float, dict] | None = None


def status(max_age: float = 60.0) -> dict:
    """Saqlangan bilimlar ishlab turgan kod va bazaga mosmi. Mos bo'lmasa — eskirgan (haqiqat deb olinmaydi)."""
    global _status_cache
    if _status_cache and time.monotonic() - _status_cache[0] < max_age:
        return _status_cache[1]
    saved = load()
    live = {"api": collect_api(), "tables": collect_tables()}
    fp = fingerprint(live["api"], live["tables"])
    diff = _diff(saved, live)
    changes = sum(len(v) for v in diff.values())
    out = {"status": "current" if saved.get("fingerprint") == fp and not changes else "stale",
           "saved_fingerprint": saved.get("fingerprint"), "live_fingerprint": fp,
           "generated_at": saved.get("generated_at"), "changes": changes, "diff": diff,
           "unverified": verify({**live}), "db_drift": db_drift()}
    _status_cache = (time.monotonic(), out)
    return out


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
    """Koddan qayta quradi, tekshiradi (verify), faylga yozadi va xotiradagisini almashtiradi.
    Tekshiruvdan o'tmagan qismlar «unverified» bo'lib qoladi — AI ularni fakt sifatida aytmaydi."""
    global _cache, _status_cache
    old = load()
    data = build()
    data["unverified"] = verify(data)
    data["previous"] = {"generated_at": old.get("generated_at"), "fingerprint": old.get("fingerprint"),
                        "diff": _diff(old, data)}
    _status_cache = None
    try:
        save(data)
    except OSError:
        pass  # Faqat o'qiladigan diskda ham xotiradagisi yangilanadi
    _cache = data
    return data
