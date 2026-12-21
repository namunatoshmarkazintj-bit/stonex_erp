"""ERP bilimlar bazasini koddan qayta quradi.

Ishlatish (backend papkasida):
    python scripts/build_ai_knowledge.py

Natija:
  * app/ai_knowledge/erp_knowledge.json  — Namuna AI server ishga tushganda o'qiydigan fayl
  * ../docs/ERP_AI_KNOWLEDGE.md          — «AVTOMATIK QISM» (API va jadvallar) yangilanadi,
                                           qo'lda yozilgan qismlarga tegilmaydi
Bazaga ulanmaydi va hech narsani o'zgartirmaydi: faqat kodni o'qiydi.
"""
import os
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
# Koddan o'qish uchun baza kerak emas: vaqtinchalik bo'sh SQLite (haqiqiy bazaga ulanmaslik uchun)
os.environ["DATABASE_URL"] = "sqlite:///" + os.path.join(tempfile.mkdtemp(), "knowledge.db")
os.environ.setdefault("ADMIN_PASSWORD", "faqat-hujjat-uchun")

from app.ai_knowledge.builder import build, save, verify  # noqa: E402

DOC = ROOT.parent / "docs" / "ERP_AI_KNOWLEDGE.md"
START, END = "<!-- AVTOMATIK QISM: BOSHI -->", "<!-- AVTOMATIK QISM: OXIRI -->"


def access_text(a: dict) -> str:
    if a["level"] == "public":
        return "ochiq (loginsiz)"
    if a["level"] == "login":
        return "har qanday kirgan xodim"
    return ", ".join(a["roles"]) + (f" — {a['note']}" if a.get("note") else "")


def render(data: dict) -> str:
    out = [START, "",
           f"_Koddan avtomatik yig'ildi: {data['generated_at']} (server versiyasi {data['server_version']}). "
           "Qo'lda tahrirlamang — `python scripts/build_ai_knowledge.py` qayta yozadi._", "",
           f"### Modullar ({data['stats']['modules']} ta)", ""]
    titles = {m["key"]: m["title"] for m in data["modules"]}
    for m in data["modules"]:
        out += [f"#### {m['title']}", "", m["purpose"], "",
                f"- **Menyu ruxsat kaliti:** {('`' + m['menu_key'] + '`') if m['menu_key'] else 'yo‘q'}",
                f"- **Ekranlar:** {', '.join('`' + x + '`' for x in m['screens']) or '—'}",
                f"- **Server routerlari:** {', '.join(m['routers'])} ({len(m['api'])} ta yo'l)",
                f"- **Jadvallar:** {', '.join(m['tables']) or '—'}",
                f"- **Bog'liq bo'limlar:** {', '.join(titles.get(x, x) for x in m['links']) or '—'}"]
        out += [f"- {n}" for n in m.get("notes", [])]
        out += [f"- _Manba: {m['source']}_", ""]
    out += ["### Rollar", ""] + [f"- `{r['code']}` — {r['title']}" for r in data["roles"]]
    out += ["", "### Kod tahlilida topilgan kamchiliklar", ""]
    out += [f"- **{i['title']}.** {i['detail']} _({i['source']})_" for i in data["known_issues"]]
    b = data["business"]
    out += ["", "### Biznes bilimlari: tushunchalar va haqiqiy jadvallar", "",
            "| Tushuncha | Bazada | Tafsilot |", "|---|---|---|"]
    out += [f"| {d['concept']} | {d['real']} | {d['detail'].replace('|', '/')} |" for d in b["data_dictionary"]]
    out += ["", "### O'lchov birliklari qoidalari", ""] + [f"- {u}" for u in b["unit_rules"]]
    out += ["", "### Mahsulot qoidalari", ""] + [f"- {u}" for u in b.get("product_rules", [])]
    out += ["", f"### Bo'limlarning ishlash mexanizmi ({len(data.get('domains', []))} ta)", ""]
    for d in data.get("domains", []):
        out += [f"#### {d['title']}", ""] + [f"- {x}" for x in d["mechanism"]]
        out += ["", f"Ma'lumot: {', '.join(d['data'])}. Manba: `{d['source']}`.", ""]
    out += ["", "### Ko'rsatkichlar formulalari", ""] + [f"- **{x['title']}:** {x['formula']}" for x in b["metrics"]]
    out += ["", f"### API yo'llari ({data['stats']['api']} ta)", ""]
    module = None
    for a in data["api"]:
        if a["module"] != module:
            module = a["module"]
            out += ["", f"**{module}**", "", "| Usul | Yo'l | Kim ishlata oladi | Izoh |", "|---|---|---|---|"]
        out.append(f"| {a['method']} | `{a['path']}` | {access_text(a['access'])} | {a['summary'].replace('|', '/')} |")
    out += ["", f"### Ma'lumotlar bazasi jadvallari ({data['stats']['tables']} ta)", ""]
    for t in data["tables"]:
        cols = ", ".join(f"{c['name']}{' →' + c['fk'][0] if c['fk'] else ''}" for c in t["columns"])
        out.append(f"- **{t['name']}** ({len(t['columns'])} ustun): {cols}")
    out += ["", END]
    return "\n".join(out)


def main() -> None:
    data = build()
    data["unverified"] = verify(data)
    path = save(data)
    print(f"Bilimlar fayli: {path} ({data['stats']})")
    for p in data["unverified"]:
        print("  TASDIQLANMAGAN:", p)
    if DOC.exists():
        text = DOC.read_text(encoding="utf-8")
        if START in text and END in text:
            text = text[:text.index(START)] + render(data) + text[text.index(END) + len(END):]
            DOC.write_text(text, encoding="utf-8")
            print(f"Hujjat yangilandi: {DOC}")


if __name__ == "__main__":
    main()
