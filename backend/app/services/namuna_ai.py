"""Namuna AI: admin savoliga dasturning o'z bazasidan javob beradi.

Bazani FAQAT O'QIYDI. Ma'lumot tashqi xizmatlarga yuborilmaydi: savol shu yerda,
kalit so'zlar va nomlar (mijoz, mahsulot, xodim) bo'yicha tushuniladi. Raqamlar
Moliya bo'limidagi formulalar bilan hisoblanadi, shuning uchun ekrandagilarga mos.
"""
from __future__ import annotations

import difflib
import json
import re
from collections import defaultdict
from dataclasses import dataclass, field
from datetime import date, datetime, time, timedelta
from decimal import Decimal

from sqlalchemy import func, select
from sqlalchemy.orm import Session, selectinload

from .. import models as m

ZERO = Decimal(0)
LIMIT = 10
MONTHS = ["yanvar", "fevral", "mart", "aprel", "may", "iyun", "iyul", "avgust",
          "sentabr", "oktabr", "noyabr", "dekabr"]

SECTIONS = {
    "dashboard": "Asosiy oyna", "pos": "Savdo (POS)", "orders": "Buyurtmalar",
    "deliveries": "Yetkazib berish", "sales": "Savdolar", "customers": "Mijozlar",
    "debts": "Nasiyalar", "purchases": "Xaridlar", "finance": "Moliya",
    "products": "Mahsulotlar", "stock": "Ombor", "production": "Ishlab chiqarish",
    "users": "Xodimlar",
}
if hasattr(m, "StudioDesign"):
    SECTIONS["studio"] = "AI REKLAMA STUDIO"

# Oyna nomlari: birinchi mos kelgani olinadi, shuning uchun aniqroqlari oldinda
SECTION_WORDS = [
    ("studio", ("studio", "reklama")),
    ("production", ("ishlab", "sex")),
    ("deliveries", ("yetkaz", "dostavka")),
    ("debts", ("nasiya", "qarz")),
    ("purchases", ("xarid",)),
    ("orders", ("buyurtma", "zakaz")),
    ("pos", ("kassa", "pos")),
    ("finance", ("moliya", "xarajat", "chiqim", "foyda", "kirim")),
    ("stock", ("ombor", "sklad", "qoldiq")),
    ("products", ("mahsulot", "tovar", "narx")),
    ("customers", ("mijoz", "klient")),
    ("users", ("xodim", "ishchi", "davomat", "maosh")),
    ("sales", ("savdo", "sotuv", "chek")),
    ("dashboard", ("asosiy", "bosh", "dashboard")),
]

# Oyna faqat BUYRUQ fe'li bo'lsa ochiladi. «bo'limini», «oynasini» kabi otlar buyruq emas:
# «Ombor bo'limini tushuntir» oyna ochmasligi kerak.
NAV_WORDS = {"och", "ochib", "ochgin", "oching", "ochvor", "ot", "otkaz", "otib", "otamiz", "olib",
             "kir", "kirgiz", "kiramiz", "otkazib"}

EXAMPLES = ["Umumiy hisobot", "Kunlik hisobot", "Muammolar bormi?", "Bugungi savdo qancha?", "Kim eng ko‘p qarzdor?",
            "Shu oydagi foyda", "Eng ko‘p sotilgan mahsulotlar", "Qaysi tovar kam qoldi?",
            "Omborni och"]

_CYR = {"а": "a", "б": "b", "в": "v", "г": "g", "д": "d", "е": "e", "ё": "yo", "ж": "j", "з": "z",
        "и": "i", "й": "y", "к": "k", "л": "l", "м": "m", "н": "n", "о": "o", "п": "p", "р": "r",
        "с": "s", "т": "t", "у": "u", "ф": "f", "х": "x", "ц": "ts", "ч": "ch", "ш": "sh", "щ": "sh",
        "ъ": "", "ь": "", "ы": "i", "э": "e", "ю": "yu", "я": "ya", "ў": "o", "қ": "q", "ғ": "g", "ҳ": "h"}


# ---------------------------------------------------------------- yordamchilar

def normalize(text: str) -> str:
    """Kirill -> lotin, kichik harf, tutuq belgilarisiz: «Ўтган ойда» -> «otgan oyda»."""
    s = "".join(_CYR.get(ch, ch) for ch in (text or "").lower())
    s = re.sub(r"[‘’ʻʼ`´'\"“”«»]", "", s)
    s = re.sub(r"(?<!\d)\.|\.(?!\d)", " ", s)  # nuqta faqat raqam orasida qoladi (15.12.2026)
    return re.sub(r"\s+", " ", re.sub(r"[^\w.#№ ]", " ", s)).strip()


def som(v) -> str:
    return f"{int(round(Decimal(v or 0))):,}".replace(",", " ") + " so‘m"


def qty(v, unit: str | None = None) -> str:
    s = f"{Decimal(v or 0):,.2f}".replace(",", " ").rstrip("0").rstrip(".")
    return f"{s} {unit}" if unit else s


def _dec(v) -> Decimal:
    return Decimal(str(v)) if v is not None else ZERO


def box_m2_of(p) -> Decimal:
    """1 pachka necha m2: products.box_m2, bo'lmasa pachkadagi dona × bo'yi × eni (sales.to_base_qty kabi)."""
    box = _dec(getattr(p, "box_m2", None))
    if box <= 0 and p.box_pieces and p.tile_length and p.tile_width:
        box = _dec(p.box_pieces) * _dec(p.tile_length) / 100 * _dec(p.tile_width) / 100
    return box


def dona_m2_of(p) -> Decimal:
    """1 dona necha m2: products.dona_m2, bo'lmasa bo'yi × eni."""
    d = _dec(getattr(p, "dona_m2", None))
    if d <= 0 and p.tile_length and p.tile_width:
        d = _dec(p.tile_length) / 100 * _dec(p.tile_width) / 100
    return d


def qty_full(p, q) -> str:
    """Miqdor mahsulotning asosiy birligida (m2/dona/kg...); m2 bo'lsa pachka va donaga ham aylantiriladi.
    Turli birliklar hech qachon bir-biriga qo'shilmaydi."""
    base = qty(q, p.unit)
    if (p.unit or "").lower() in ("m2", "m²", "kv.m"):
        parts = []
        box = box_m2_of(p)
        if box > 0:
            parts.append(f"{qty(_dec(q) / box)} pachka")
        dona = dona_m2_of(p)
        if dona > 0:
            parts.append(f"{qty(_dec(q) / dona)} dona")
        if parts:
            return f"{base} (≈ {', '.join(parts)})"
    return base


def convert_qty(p, amount: Decimal, src: str, dst: str) -> tuple[str, str | None]:
    """Mahsulotning o'z ma'lumoti bilan birlik aylantirish: (natija, izoh). Taxmin qilinmaydi."""
    base = (p.unit or "").lower()
    if base not in ("m2", "m²", "kv.m"):
        return (f"{qty(amount)} {src} — aylantirilmaydi",
                f"bu mahsulot «{p.unit}» bilan o‘lchanadi; m2 va pachkaga aylantirilmaydi")
    box, dona = box_m2_of(p), dona_m2_of(p)
    need = {"pachka": box, "dona": dona}
    for u in (src, dst):
        if u in need and need[u] <= 0:
            return ("ma’lumot yo‘q", f"mahsulotda {'pachka' if u == 'pachka' else 'dona'} o‘lchami kiritilmagan")
    m2 = amount * (box if src == "pachka" else dona if src == "dona" else 1)
    if dst == "m2":
        val = m2
    else:
        val = m2 / (box if dst == "pachka" else dona)
    note = None
    if dst in ("pachka", "dona") and val != val.to_integral_value():
        whole = int(val) + 1
        note = f"butun {dst} bilan: {whole} {dst} = {qty(whole * (box if dst == 'pachka' else dona))} m2"
    elif dst == "m2" and src == "pachka" and dona > 0:
        note = f"≈ {qty(m2 / dona)} dona"
    return f"{qty(val)} {dst}", note


def size_text(p) -> str:
    if p.tile_length and p.tile_width:
        return f"{qty(p.tile_length)}×{qty(p.tile_width)}"
    return ""


DUE_RE = re.compile(r"\[Nasiya muddati:\s*(\d{2})\.(\d{2})\.(\d{4})\]")


def due_date(note: str | None) -> date | None:
    """Nasiya muddati chek izohida saqlanadi: «[Nasiya muddati: dd.mm.yyyy]» (pos_screen.dart)."""
    mt = DUE_RE.search(note or "")
    if not mt:
        return None
    try:
        return date(int(mt[3]), int(mt[2]), int(mt[1]))
    except ValueError:
        return None


def phone_key(phone: str | None) -> str:
    digits = re.sub(r"\D", "", phone or "")
    return digits[-9:] if len(digits) >= 9 else ""


# Qisqartmalar va keng tarqalgan xatolar (so'z boshi bo'yicha): «qrz» -> «qarz», «maxsulotlar» -> «mahsulotlar»
ABBREV_EXACT = {"chrk": "chek", "chk": "chek", "chik": "chek", "chak": "chek", "check": "chek", "chekk": "chek",
                "qrz": "qarz", "svdo": "savdo", "sovdo": "savdo", "mjz": "mijoz", "omb": "ombor", "bgn": "bugun",
                "bugn": "bugun", "kch": "kecha", "hsbt": "hisobot", "xrjt": "xarajat", "tlv": "tolov",
                "nsy": "nasiya", "fyd": "foyda", "dlr": "dollar", "mln": "mln", "rmr": "marmar", "grn": "granit",
                "pls": "iltimos", "ok": "", "pj": "iltimos", "sotuvla": "sotuvlar"}
ABBREV_PREFIX = (("chrk", "chek"), ("chekk", "chek"), ("maxsulot", "mahsulot"), ("mahsulat", "mahsulot"), ("xisobot", "hisobot"), ("hisobt", "hisobot"),
                 ("hodim", "xodim"), ("tushim", "tushum"), ("qarizdor", "qarzdor"), ("qarzdr", "qarzdor"),
                 ("xarajt", "xarajat"), ("harajat", "xarajat"), ("rasxot", "rasxod"), ("tulov", "tolov"),
                 ("nasya", "nasiya"), ("foida", "foyda"), ("tavar", "tovar"), ("qoldq", "qoldiq"),
                 ("klent", "klient"), ("mijos", "mijoz"), ("sotilgn", "sotilgan"), ("savdolr", "savdolar"),
                 ("bugungi", "bugungi"), ("ombr", "ombor"), ("skald", "sklad"))


def expand_abbrev(text: str) -> str:
    out = []
    for t in text.split():
        if t in ABBREV_EXACT:
            t = ABBREV_EXACT[t]
        else:
            for wrong, right in ABBREV_PREFIX:
                if t.startswith(wrong) and wrong != right:
                    t = right + t[len(wrong):]
                    break
        if t:
            out.append(t)
    return " ".join(out)


_TASK_SEP = re.compile(r"[,;]|\b(?:va|hamda|keyin|so[‘’ʻʼ'`]?ng(?:ra)?|shuningdek|yana)\b", re.I)
_GERUND = re.compile(r"\b((?:ko[‘’ʻʼ'`]?rsat|chiqar|ayt|ber|hisobla|top|yoz|keltir|sana|tayyorla)ib)\b"
                     r"(?!\s+(?:ber|bering|qo[‘’ʻʼ'`]?y|yubor|chiq|tur)\b)", re.I)


def split_tasks(raw: str) -> list[str]:
    """Bir nechta topshiriqli so'rovni qismlarga bo'ladi: vergul, «va», «keyin», «...ib» (ko'rsatib, chiqarib)."""
    text = _GERUND.sub(r"\1 ,", raw or "")
    return [p.strip() for p in _TASK_SEP.split(text) if p and len(p.strip().split()) >= 1 and p.strip(" ?.!")]


_SORT_VALUE = re.compile(r"^(?:sort\s*)?(1[.,]5|[1-3]|oliy)(?:\s*-?\s*(?:sort|nav))?$")


def sort_key(v) -> str | None:
    """products.sort dan sort: «1», «sort 1», «1-sort», «1.5» -> «1», «1.5». Boshqa qiymatlar («125», «#500»,
    «qora» — haqiqiy bazada bu maydonga kod yoki rang ham yozilgan) sort hisoblanmaydi."""
    mt = _SORT_VALUE.match(str(v or "").strip().lower())
    return mt[1].replace(",", ".") if mt else None


GENERIC_TOOLS = {"get_products", "ask_section"}  # eng umumiy javoblar — ma'no aniqroq bo'lsa almashtiriladi
AMBIGUOUS_NAV = {"olib"}
# Bitta umumiy so'z («pul», «mijoz», «hisobot») bo'yicha topiladigan javoblar: aniq parafraza ularni almashtiradi.
# Nom, chek raqami yoki amal bilan topilgan javoblar hech qachon almashtirilmaydi.
KEYWORD_GUESS_TOOLS = {"get_cash_in", "get_products", "get_customers", "get_finance_summary", "ask_section"}
SIZE_WORD = re.compile(r"\d+(?:[x×х]\d+)+")  # «60x60» nomda bo'lsa ham u o'lcham, mahsulot nomi emas
def _redact(text):
    from .ai_memory import redact
    return redact(text)


CONTEXT_TTL = timedelta(minutes=30)
# Kontekst bilan qayta ishlatsa bo'ladigan javoblar (filtr: davr, tur, o'lcham, sort)
REFINABLE = {"stock", "low_stock", "top_products", "products", "product_profit", "unsold", "stale_products",
             "sales", "profit", "summary", "cash", "expenses", "receipts", "services", "most_profitable",
             "refunds", "cancelled", "orders", "partial_payments", "payment_history", "production", "purchases"}
REFINE_WORDS = ("faqat", "shulardan", "ulardan", "bulardan", "shundan", "undan", "ichidan", "endi", "shularni",
                "ularni", "bularni")
TOPIC_STEMS = ("savdo", "sotuv", "sotil", "foyda", "qarz", "nasiya", "ombor", "qoldi", "mahsulot", "tovar", "mijoz",
               "klient", "xodim", "ishchi", "xarajat", "kassa", "tolov", "tushum", "chek", "buyurtma", "zakaz",
               "xarid", "yetkaz", "davomat", "hisobot", "kurs", "dollar", "ishlab", "muammo", "tavsiya")


_SHORT_STEM_SUFFIX = re.compile(r"(dor)?(lar|lari|i|si)?(ning|ni|ga|da|dan|dagi|chi)?")


def _stem_hit(tok: str, stem: str) -> bool:
    """Bo'lim so'zi: uzun o'zak (5+ harf) — boshlanishi bo'yicha; qisqasi («bosh», «sex», «qarz») faqat
    qo'shimchalari bilan, aks holda «boshliq», «boshqa» ham «bosh oyna» bo'lib qolardi."""
    if not tok.startswith(stem):
        return False
    return len(stem) >= 5 or bool(_SHORT_STEM_SUFFIX.fullmatch(tok[len(stem):]))


def day(d) -> str:
    return d.strftime("%d.%m.%Y") if d else "—"


def row(label, value, note=None) -> dict:
    return {"label": str(label), "value": str(value), "note": note}


@dataclass
class Period:
    start: date | None = None
    end: date | None = None
    label: str = ""

    @property
    def given(self) -> bool:
        return self.start is not None

    def conds(self, col) -> list:
        if self.start is None:
            return []
        return [col >= datetime.combine(self.start, time.min), col <= datetime.combine(self.end, time.max)]


@dataclass
class Reply:
    text: str
    section: str | None = None
    rows: list[dict] = field(default_factory=list)
    understood: bool = True
    navigate: bool = False
    suggestions: list[str] = field(default_factory=list)
    tool: str | None = None  # qaysi vosita (function) ishlatildi — app/services/ai_tools.py
    action: dict | None = None  # tasdiq kutayotgan amal (savdo, to'lov ...)
    clarify: bool = False  # aniqlashtiruvchi savol
    interpreted: str | None = None  # ma'no bo'yicha tushunilgan savol (ai_semantic)
    chart: dict | None = None  # Phase 2: grafik / diagramma

    def as_dict(self) -> dict:
        return {"answer": self.text, "rows": self.rows, "section": self.section,
                "section_label": SECTIONS.get(self.section or ""), "navigate": self.navigate,
                "understood": self.understood, "suggestions": self.suggestions, "tool": self.tool,
                "action": self.action, "clarify": self.clarify, "interpreted_as": self.interpreted,
                "chart": self.chart}


def _month_range(y: int, mo: int) -> tuple[date, date]:
    nxt = date(y + (mo == 12), mo % 12 + 1, 1)
    return date(y, mo, 1), nxt - timedelta(days=1)


def _month_no(token: str) -> int | None:
    t = token.replace("sentyabr", "sentabr").replace("oktyabr", "oktabr")
    for i, name in enumerate(MONTHS, 1):
        if re.fullmatch(name + r"(da|ning|dagi|ni|gi|oyi|oyida)?", t):
            return i
    return None


def parse_period(text: str, today: date) -> Period:
    """Savoldagi davr. Topilmasa — dastur ishga tushganidan beri hammasi."""
    toks = text.split()

    def has(*stems):
        return any(t.startswith(s) for t in toks for s in stems)

    found = []
    for d, mo, y in re.findall(r"\b(\d{1,2})\.(\d{1,2})(?:\.(\d{4}))?\b", text):
        try:
            found.append(date(int(y) if y else today.year, int(mo), int(d)))
        except ValueError:
            pass
    if found:
        a, b = min(found), max(found)
        return Period(a, b, day(a) if a == b else f"{day(a)} – {day(b)}")

    year = next((int(y) for y in re.findall(r"\b(20\d\d)\b", text)), None)
    for i, t in enumerate(toks):
        mo = _month_no(t)
        if mo is None:
            continue
        y = year or (today.year if mo <= today.month else today.year - 1)
        name = MONTHS[mo - 1]
        near = [toks[i - 1]] if i else []
        near += toks[i + 1:i + 2]
        for n in near:
            if re.fullmatch(r"\d{1,2}", n):
                try:
                    d = date(y, mo, int(n))
                    return Period(d, d, f"{int(n)}-{name} {y}")
                except ValueError:
                    pass
        a, b = _month_range(y, mo)
        return Period(a, b, f"{name.capitalize()} {y}")

    mt = re.search(r"\b(\d{1,3}) ?(kun|hafta|oy|yil)", text)
    if mt and has("oxirgi", "songgi", "otgan", "ichida"):
        n = int(mt[1]) * {"kun": 1, "hafta": 7, "oy": 30, "yil": 365}[mt[2]]
        return Period(today - timedelta(days=max(n, 1) - 1), today, f"Oxirgi {mt[1]} {mt[2]}")
    if year:
        return Period(date(year, 1, 1), date(year, 12, 31), f"{year}-yil")

    past = has("otgan", "oldingi", "avvalgi")
    if has("bugun"):
        return Period(today, today, "Bugun")
    if has("kecha"):
        d = today - timedelta(days=1)
        return Period(d, d, "Kecha")
    if has("haftalik"):
        return Period(today - timedelta(days=6), today, "Oxirgi 7 kun")
    if has("hafta"):
        a = today - timedelta(days=today.weekday())
        if past:
            return Period(a - timedelta(days=7), a - timedelta(days=1), "O‘tgan hafta")
        return Period(a, today, "Shu hafta")
    if any(re.fullmatch(r"oy(da|dagi|ning|gi|lik|i|ni|chi|dachi)?", t) for t in toks):
        a = today.replace(day=1)
        if past:
            e = a - timedelta(days=1)
            return Period(e.replace(day=1), e, "O‘tgan oy")
        return Period(a, today, "Shu oy")
    if any(re.fullmatch(r"yil(da|dagi|ning|gi|lik|i|chi)?", t) for t in toks):
        if past:
            return Period(date(today.year - 1, 1, 1), date(today.year - 1, 12, 31), f"{today.year - 1}-yil")
        return Period(date(today.year, 1, 1), today, "Shu yil")
    return Period(label="Dastur ishga tushganidan beri")


# ---------------------------------------------------------------- asosiy sinf

class NamunaAI:
    def __init__(self, db: Session, now: datetime | None = None, user: m.User | None = None):
        self.db = db
        self.now = now or m.get_server_now()
        self.today = self.now.date()
        self.user = user  # amal rejalari shu foydalanuvchi nomidan (huquqi bilan) tuziladi

    # --- tushunish
    def ask(self, question: str, previous: str | None = None, conversation_id: str | None = None) -> dict:
        """Yagona kirish nuqtasi: tayyorlash (qisqartmalar, o'rganilgan iboralar) → amal rejasi →
        suhbat kontekstidagi filtr → bir nechta topshiriq → bitta savol → ruxsat tekshiruvi → kontekstni saqlash."""
        self.raw = question
        self.conversation_id = (conversation_id or "default")[:64]
        self.learned_id = None
        self.context_used = False
        text = self._prepare(question)
        ctx = self._load_context()
        self._set_text(text)
        self._last_call = None
        reply = self._plan_action() if self.toks else None
        if reply is None and self.toks:
            reply = self._refine(ctx)
        if reply is None and self.toks:
            reply = self._multi(text)
        if reply is None and self.toks:
            reply = self._answer(text)
        if reply is None and previous and self.p.given:
            # «O'tgan oychi?» — oldingi savol, yangi davr bilan
            period = self.p
            reply = self._answer(self._prepare(previous), period=period, force_period=True)
        if reply is not None and reply.tool is None and reply.navigate:
            reply.tool = "open_section"
        if reply is not None:
            reply = self._check_permission(reply)
        if reply is None:
            reply = Reply("Bu savolni tushunmadim. Savdo, foyda, qarz, ombor, mahsulot, mijoz, xodim, "
                          "xarajat, xarid, buyurtma yoki yetkazish haqida so‘rang.",
                          understood=False, suggestions=self._personal_suggestions())
        elif reply.understood and not reply.action:
            self._save_context(reply)
        out = self._apply_style(reply).as_dict()
        out["context_used"] = self.context_used
        out["learned_id"] = self.learned_id
        return out

    def _set_text(self, text: str, period: Period | None = None, force_period: bool = False) -> None:
        self.text = text
        self.toks = text.split()
        self.p = parse_period(text, self.today)
        if period is not None and (force_period or not self.p.given):
            self.p = period
        self.category = None
        self.size, self.size_ids = None, None
        self.sort, self.sort_ids = None, None
        self.fuzzy = False

    def _answer(self, text: str, period: Period | None = None, force_period: bool = False) -> Reply | None:
        """Bitta savol: qoidalar (aniq so'zlar, keyin harf xatolari bilan), so'ng ma'no bo'yicha (ai_semantic).
        Ma'no faqat qoidalar hech narsa topmaganda yoki «umumiy» javob berganda ishlatiladi."""
        reply = self._rules(text, period, force_period)
        own_period = self.p
        from .ai_semantic import EXACT, STRONG, WEAK, index
        sem = index(self.db).match(text) if self.toks else None
        if sem is None or not sem.confident or normalize(sem.canonical) == text:
            return reply
        weak = reply is None and sem.score >= WEAK and sem.coverage >= 0.6
        strong = (reply is not None and reply.tool in GENERIC_TOOLS and sem.score >= STRONG
                  and sem.tool != reply.tool)
        # Bankdagi parafrazaning o'zi (deyarli so'zma-so'z) — qoidadagi tasodifiy so'zdan («pul») ishonchliroq
        exact = (reply is not None and sem.score >= EXACT and sem.tool != reply.tool and not reply.action
                 and reply.tool in KEYWORD_GUESS_TOOLS)
        if not (weak or strong or exact):
            return reply
        saved = (reply, self._last_call, self.p, self.category, self.size, self.size_ids, self.sort, self.sort_ids)
        alt = self._rules(expand_abbrev(normalize(sem.canonical)), own_period if own_period.given else None,
                          force_period=own_period.given)
        if alt is None or not alt.understood:
            reply, self._last_call, self.p, self.category, self.size, self.size_ids, self.sort, self.sort_ids = saved
            return reply
        alt.interpreted = sem.canonical
        alt.text += f" (Savolingizni «{sem.canonical}» ma’nosida tushundim.)"
        return alt

    def _rules(self, text: str, period: Period | None = None, force_period: bool = False) -> Reply | None:
        """Qoidalar: avval aniq so'zlar, topilmasa harf xatolari bilan («forda» -> «foyda»)."""
        self._set_text(text, period, force_period)
        self._last_call = None
        reply = self._route()
        if reply is None:
            self.fuzzy = True
            reply = self._route()
            self.fuzzy = False
        return reply

    # --- tabiiy til: qisqartmalar va o'rganilgan iboralar
    def _prepare(self, question: str) -> str:
        text = expand_abbrev(normalize(question))
        for ph in self._learned():
            if text == ph.phrase or (len(ph.phrase.split()) >= 2 and f" {ph.phrase} " in f" {text} "):
                self.learned_id = ph.id
                meaning = expand_abbrev(normalize(ph.meaning))
                text = meaning if text == ph.phrase else f" {text} ".replace(f" {ph.phrase} ", f" {meaning} ").strip()
                break
        return text

    def _learned(self) -> list:
        """Faqat admin TASDIQLAGAN iboralar (ai_learned_phrases.status = approved)."""
        if not hasattr(m, "AiLearnedPhrase"):
            return []
        try:
            return list(self.db.scalars(select(m.AiLearnedPhrase).where(m.AiLearnedPhrase.status == "approved")
                                        .order_by(func.length(m.AiLearnedPhrase.phrase).desc())))
        except Exception:  # noqa: BLE001 — jadval hali yaratilmagan bo'lsa ham AI ishlaydi
            self.db.rollback()
            return []

    # --- bir nechta topshiriq: «Bugungi savdoni ko'rsatib, qarzi bor mijozlarni ham chiqar»
    def _multi(self, text: str) -> Reply | None:
        if any(w in text for w in ("grafik", "grafig", "diagramma", "dinamika", "chart")):
            return None
        parts = split_tasks(self.raw)
        if len(parts) < 2:
            return None
        whole = parse_period(text, self.today)
        replies, seen, missed = [], set(), []
        for part in parts[:4]:
            r = self._answer(self._prepare_part(part), period=whole if whole.given else None)
            if r is None or not r.understood:
                missed.append(part)
                continue
            key = (r.tool, repr(self._last_call))
            if key in seen:
                continue
            seen.add(key)
            replies.append((part, r, self._last_call, self.p, self.category, self.size, self.sort))
        if len(replies) < 2:
            return None
        rows, texts = [], []
        for i, (part, r, *_rest) in enumerate(replies, 1):
            texts.append(f"{i}) {r.text}")
            rows.append(row(f"{i}. {part.strip().rstrip('?.!').capitalize()}", ""))
            rows += r.rows
        for part in missed:
            rows.append(row("Tushunilmadi", "", f"«{part.strip()}» — boshqacha yozib ko‘ring"))
        nav = next((r for _, r, *_ in reversed(replies) if r.navigate), None)
        last = replies[-1]
        # Kontekst oxirgi topshiriq bo'yicha saqlanadi
        self._last_call, self.p, self.category, self.size, self.sort = last[2], last[3], last[4], last[5], last[6]
        return Reply("\n".join(texts), (nav or replies[0][1]).section, rows, navigate=nav is not None,
                     suggestions=last[1].suggestions, tool=",".join(r.tool or "?" for _, r, *_ in replies))

    def _prepare_part(self, part: str) -> str:
        return " ".join(t for t in self._prepare(part).split() if t != "ham")

    # --- suhbat konteksti (qisqa xotira)
    def _load_context(self) -> dict | None:
        if self.user is None or not hasattr(m, "AiContext"):
            return None
        try:
            c = self.db.scalar(select(m.AiContext).where(m.AiContext.user_id == self.user.id,
                                                         m.AiContext.conversation_id == self.conversation_id))
        except Exception:  # noqa: BLE001
            self.db.rollback()
            return None
        if c is None or (self.now - c.updated_at) > CONTEXT_TTL:
            return None
        try:
            return json.loads(c.state_json)
        except ValueError:
            return None

    def _save_context(self, reply: Reply) -> None:
        call = getattr(self, "_last_call", None)
        if self.user is None or call is None or call[0] not in REFINABLE or not hasattr(m, "AiContext"):
            return
        state = {"method": call[0], "args": [list(a) if isinstance(a, (set, list, tuple)) else a for a in call[1]],
                 "question": _redact(self.raw), "tool": reply.tool,
                 "period": [self.p.start.isoformat(), self.p.end.isoformat(), self.p.label] if self.p.given else None,
                 "category": self.category, "size": [str(x) for x in self.size] if self.size else None,
                 "sort": self.sort}
        try:
            c = self.db.scalar(select(m.AiContext).where(m.AiContext.user_id == self.user.id,
                                                         m.AiContext.conversation_id == self.conversation_id))
            if c is None:
                c = m.AiContext(user_id=self.user.id, conversation_id=self.conversation_id, state_json="{}")
                self.db.add(c)
            c.state_json = json.dumps(state, ensure_ascii=False)
            c.updated_at = self.now
            self.db.commit()
        except Exception:  # noqa: BLE001 — kontekst yozilmasa ham javob beriladi
            self.db.rollback()

    def _refine(self, ctx: dict | None) -> Reply | None:
        """«Endi faqat 1-sortlarini ko'rsat», «60x60 chi?», «o'tgan oychi?» — oldingi so'rov yangi filtr bilan."""
        if not ctx or ctx.get("method") not in REFINABLE:
            return None
        has = self.has
        if has(*TOPIC_STEMS):
            return None  # o'z mavzusi bor («faqat bugungi qarzlar») — bu yangi savol, oldingi so'rov emas
        category, (size, size_ids), (sort, sort_ids) = self._category(), self._size(), self._sort()
        marker = has(*REFINE_WORDS) or any(t.endswith("chi") for t in self.toks) or len(self.toks) <= 3
        if not marker or not (self.p.given or category or size or sort):
            return None
        if ctx.get("period") and not self.p.given:
            a, b, label = ctx["period"]
            self.p = Period(date.fromisoformat(a), date.fromisoformat(b), label)
        self.category = category or ctx.get("category")
        if size is None and ctx.get("size"):
            a, b = (Decimal(x) for x in ctx["size"])
            size, size_ids = (a, b), self._size_ids(a, b)
        self.size, self.size_ids = size, size_ids
        if sort is None and ctx.get("sort"):
            sort, sort_ids = ctx["sort"], self._sort_ids(ctx["sort"])
        self.sort, self.sort_ids = sort, sort_ids
        self._last_call = None
        reply = getattr(self, ctx["method"])(*[set(a) if isinstance(a, list) else a for a in ctx["args"]])
        if reply is None:
            return None
        self.context_used = True
        bits = [x for x in (self.p.label if self.p.given else None, self.category,
                            self._size_label().strip(" ()") or None) if x]
        reply.text = f"Oldingi so‘rov davomida ({', '.join(bits)}): " + reply.text if bits else reply.text
        return reply

    # --- foydalanuvchi: ruxsat, javob shakli, shaxsiy takliflar
    def _check_permission(self, reply: Reply) -> Reply:
        """AI foydalanuvchi huquqidan ortiq ish qilmaydi: vosita API yo'lining ruxsati bilan tekshiriladi."""
        if self.user is None or not reply.tool:
            return reply
        from .ai_tools import TOOLS, user_can
        denied = [t for t in reply.tool.split(",") if t in TOOLS and not user_can(self.user, TOOLS[t])]
        if not denied:
            return reply
        return Reply(f"Bu ma’lumot sizning rolingiz ({self.user.role}) uchun yopiq: "
                     f"«{TOOLS[denied[0]].title}». Kerak bo‘lsa rahbaringizga murojaat qiling.",
                     tool="permission_denied")

    def _apply_style(self, reply: Reply) -> Reply:
        style = getattr(self, "style", "normal")
        if style == "short" and len(reply.rows) > 5:
            more = len(reply.rows) - 5
            reply.rows = reply.rows[:5] + [row("…", "", f"yana {more} qator — batafsil ko‘rish uchun sozlamalarda "
                                                         "«batafsil» ni tanlang")]
        return reply

    def _personal_suggestions(self) -> list[str]:
        """Foydalanuvchining tez-tez beradigan (tushunilgan) savollari + umumiy misollar."""
        out: list[str] = []
        if self.user is not None:
            try:
                since = self.now - timedelta(days=30)
                out = [q for q, _ in self.db.execute(
                    select(m.AiQuestionLog.question, func.count()).where(
                        m.AiQuestionLog.user_id == self.user.id, m.AiQuestionLog.understood.is_(True),
                        m.AiQuestionLog.created_at >= since)
                    .group_by(m.AiQuestionLog.question).order_by(func.count().desc()).limit(3))]
            except Exception:  # noqa: BLE001
                self.db.rollback()
        return out + [e for e in EXAMPLES if e not in out]

    def has(self, *stems: str) -> bool:
        for t in self.toks:
            for s in stems:
                if t.startswith(s):
                    return True
                if self.fuzzy and len(s) >= 5 and len(t) >= 5 and difflib.SequenceMatcher(None, t[:len(s)], s).ratio() >= 0.8 \
                        and t[0] == s[0]:
                    return True
        return False

    def word(self, *words: str) -> bool:
        return any(t in words for t in self.toks)

    def _section(self) -> str | None:
        for key, stems in SECTION_WORDS:
            if key in SECTIONS and any(_stem_hit(t, s) for t in self.toks for s in stems):
                return key
        return None

    def _route(self) -> Reply | None:
        # 1. Oynaga o'tish
        if any(t in NAV_WORDS - AMBIGUOUS_NAV for t in self.toks) or self._olib_nav():
            sec = self._section()
            if sec:
                return Reply(f"«{SECTIONS[sec]}» oynasini ochyapman.", sec, navigate=True)
            # «olib kelish» oyna ochish emas: «olib» faqat «olib bor / o't / kir» bo'lsa
            if any(t in NAV_WORDS - AMBIGUOUS_NAV for t in self.toks):
                return Reply("Qaysi oynani ochay?", rows=[], suggestions=[f"{v} och" for v in SECTIONS.values()],
                             tool="ask_section")
        if self.word("salom", "assalomu", "assalom", "yordam", "help") and len(self.toks) <= 4:
            return Reply("Assalomu alaykum! Men Namuna AI. Dasturdagi savdo, qarz, ombor, mijoz va boshqa "
                         "ma’lumotlarni aytib beraman, kerakli oynani ochaman.", suggestions=EXAMPLES)
        # Xotira: «eslab qol», «nimani eslab qolding», «... ni unut» (faqat o'z xotirasi)
        mem = self._memory_route()
        if mem:
            return mem
        # O'chirish AI orqali qilinmaydi (nom aytilgan bo'lsa ham)
        if self.has("ochir", "udali"):
            return Reply("AI orqali hech narsa o‘chirilmaydi (mahsulot, mijoz, chek, xodim). Buni tegishli "
                         "bo‘limda ruxsatingiz bo‘lsa o‘zingiz qilasiz. Chekni bekor qilish kerak bo‘lsa: "
                         "«#12 chekni bekor qil, sabab: …» deb yozing.", tool="refused_delete")
        # 2. Aniq chek
        mt = (re.search(r"\b(?:chek|check)\w*(?: raqam\w*)? ?[#№]? ?(\d{1,8})\b(?! ?(?:kun|oy|ta|hafta))", self.text)
              or re.search(r"[#№] ?(\d{1,8})\b", self.text)
              or re.search(r"\b(\d{1,8}) ?(?:raqamli|sonli)? ?chek", self.text))
        if mt:
            return self.receipt(int(mt[1]))
        # 3. Biznes tahlili: muammolar, kunlik hisobot, «nega» savollari (ai_insights) — faqat tavsiya
        insight = self._insight_route()
        # Phase 4: Smart Business Advisor (aniq biznes maslahat savollari)
        if (self.has("advisor")
                or (self.has("biznes") and self.has("maslahat"))
                or (self.has("ehtiyot") and self.has("mijoz"))
                or (self.has("xarajat") and self.has("kamaytir"))
                or ("qaysi mahsulot" in self.text and self.has("ishlab chiqar", "buyurtma"))):
            from .ai_agent import business_advisor
            adv = business_advisor(self.db)
            return Reply(adv["answer"], rows=adv["rows"], tool="business_advisor")
        if insight:
            return insight
        # Biznes bilimlari: birliklarni aylantirish va katalog tarkibi (bazadan jonli)
        biz = self._units_route() or self._catalog_route()
        if biz:
            return biz
        # 3. Dastur haqidagi savollar (bo'limlar, vazifalar, ruxsatlar) — bilimlar bazasidan
        about = self._about_program()
        if about:
            return about
        # 4. Nomi aytilgan mijoz / mahsulot / xodim
        self.category = self._category()
        self.size, self.size_ids = self._size()
        self.sort, self.sort_ids = self._sort()
        named = self._named()
        if named:
            return named
        # 4. Mavzular (aniqroqlari oldinda)
        has, word = self.has, self.word
        most = word("eng", "top") or has("kop")
        if has("mijoz", "klient", "xaridor") and (has("oxirgi", "songgi") or word("yangi")):
            return self.recent_customers()
        if (has("takror", "dublikat") or "ikki marta yozilgan" in self.text) and not has("xarid", "sotib", "savdo"):
            return self.duplicate_customers()
        if has("qisman"):
            return self.partial_payments()
        if has("muddat") and (has("qarz", "nasiya", "otgan", "kechik")):
            return self.overdue_debts()
        if has("tolov") and has("tarix", "royxat"):
            return self.payment_history()
        if has("sotil") and (has("uzoq", "qachondan", "beri") or "kop vaqt" in self.text):
            return self.stale_products()
        # Phase 2: Prognozlash (Predictive AI), Grafiklar (Visual Analytics), Mijoz odatlari
        pred = self._predictive_and_chart_route()
        if pred is not None:
            return pred
        if has("mijoz", "xaridor") and has("odat", "takror"):
            from . import ai_predictive
            res = ai_predictive.customer_buying_habits(self.db, self.p.start, self.p.end, self.p.label)
            return Reply(res["answer"], "customers", res["rows"], tool="customer_habits", chart=res.get("chart"))
        if has("foyda") and (has("mahsulot", "tovar") or word("qaysi") or self.category or self.size):
            return self.product_profit()
        if has("solishtir", "taqqosla"):
            return self.compare()
        if has("oyma") or (has("oylar") or (word("qaysi") and word("oy", "oyda"))):
            return self.by_month()
        if has("kurs", "dollar"):
            return self.currency()
        if has("qarz", "nasiya"):
            if has("taminot", "postavshik", "xarid") or "qarzimiz" in self.text or "biz" in self.toks \
                    or "yetkazib beruvchi" in self.text:
                return self.supplier_debts()
            return self.debts()
        if has("taminot", "postavshik", "xarid") or "yetkazib beruvchi" in self.text or "sotib ol" in self.text:
            return self.purchases()
        if has("yetkaz", "dostavka", "haydovchi", "shofyor"):
            return self.deliveries()
        if has("davomat") or (has("xodim", "ishchi") and has("keldi", "kelgan", "kelmagan", "kech")):
            return self.attendance()
        if has("ishlab", "topshiriq"):
            return self.production()
        if has("qaytar"):
            return self.refunds()
        if has("bekor"):
            return self.cancelled()
        if has("foyda"):
            return self.profit()
        if has("xarajat", "chiqim", "rasxod"):
            return self.expenses()
        if has("kassa", "naqd", "karta", "tolov", "tushum"):
            return self.cash()
        if has("xizmat"):
            return self.services()
        if has("sotilmagan", "sotilmayotgan"):
            return self.unsold()
        if word("kam") or has("tuga", "kamay"):
            if has("sotil"):
                return self.top_products(least=True)
            return self.low_stock()
        if has("ovozli", "ovozda", "ovoz bilan") and not has("savdo", "tushum", "qarz", "ombor", "foyda", "mahsulot"):
            return Reply(
                "Ovozli javobni yoqish uchun kiritish panelidagi ovoz (🔊) yoki mikrofon (🎙) tugmasini bosing — "
                "shunda har bir javob o‘zbek tilida ovozda ham o‘qib beriladi.",
                rows=[row("Ovozli javob", "🔊 tugmasi"), row("Ovozli buyruq", "🎙 tugmasi")],
                tool="voice_help",
            )
        if has("xodim", "ishchi", "kassir", "maosh", "sotuvchi") or (
                has("oylik") and not has("savdo", "foyda", "xarajat", "tushum", "statistika")):
            return self.staff()
        if has("mijoz", "xaridor", "klient"):
            return self.top_customers() if most else self.customers()
        if has("mahsulot", "tovar", "tosh", "kafel") or (most and has("sotil")):
            if has("sotil", "sotuv", "savdo", "sotdik") or most:
                return self.top_products()
            return self.stock() if self.category or has("qoldi", "ombor", "qancha") else self.products()
        if has("ombor", "qoldi", "zaxira", "sklad"):
            return self.stock()
        if has("buyurtma", "zakaz"):
            return self.orders()
        if has("narx"):
            return Reply("Qaysi mahsulotning narxi kerak? Nomini yozing.", "products")
        if self.category or self.size or self.sort:
            return self.top_products() if has("sotil", "sotuv", "savdo", "sotdik") or most else self.stock()
        if word("kim", "kimlar", "nima", "nimalar") and has("oldi", "olgan", "sotdik", "sotil", "xarid"):
            return self.receipts()
        if has("tushdi", "tushgan") or word("pul", "pulimiz", "pullar"):
            return self.cash()
        if has("umumiy", "hisobot", "statistika", "holat", "xulosa", "barcha", "hamma"):
            return self.summary()
        chek_mt = (re.search(r"[#№]\s*(\d{1,8})", self.text)
                   or re.search(r"\b(\d{1,8})\s*(?:-|\s)?(?:chi|raqamli|sonli)?\s*chek", self.text, re.I)
                   or re.search(r"\bchek\w*\s*(?:raqami\s*)?(\d{1,8})\b", self.text, re.I))
        if chek_mt:
            sid = int(next(g for g in chek_mt.groups() if g is not None))
            return self.sale_by_id(sid)
        if has("savdo", "sotuv", "sotil", "sotdik", "daromad", "chek"):
            return self.sales()
        if self._section():
            # Buyruqsiz oyna ochilmaydi: faqat taklif (javobdagi «… oynasini ochish» tugmasi)
            sec = self._section()
            return Reply(f"Bu «{SECTIONS[sec]}» bo‘limiga tegishli. Aniq nima kerakligini yozing yoki oynani "
                         f"pastdagi tugma bilan oching («{SECTIONS[sec]} och» deb yozsangiz ham bo‘ladi).", sec,
                         navigate=False, tool="suggest_section",
                         suggestions=[f"{SECTIONS[sec]} och"])
        if has("jami"):
            return self.summary()
        return None

    # --- biznes tahlili (app/services/ai_insights.py)
    def _insights(self):
        from .ai_insights import Insights
        return Insights(self.db, now=self.now)

    def _predictive_and_chart_route(self) -> Reply | None:
        from . import ai_predictive
        has = self.has
        if has("prognoz", "bashorat") or (has("kelgusi", "keyingi") and has("savdo", "oy", "talab", "zaxira", "pul", "oqim")):
            if has("mavsum"):
                res = ai_predictive.seasonal_demand_analysis(self.db)
                return Reply(res["answer"], "analytics", res["rows"], tool="seasonal_demand", chart=res.get("chart"))
            if has("zaxira", "ombor"):
                res = ai_predictive.forecast_stock_needed(self.db)
                return Reply(res["answer"], "stock", res["rows"], tool="forecast_stock", chart=res.get("chart"))
            if has("pul", "oqim", "kassa", "tushum"):
                res = ai_predictive.forecast_cashflow(self.db)
                return Reply(res["answer"], "finance", res["rows"], tool="forecast_cashflow", chart=res.get("chart"))
            if has("talab", "mahsulot", "tovar"):
                res = ai_predictive.forecast_demand(self.db)
                return Reply(res["answer"], "analytics", res["rows"], tool="forecast_demand", chart=res.get("chart"))
            res = ai_predictive.forecast_sales(self.db)
            return Reply(res["answer"], "analytics", res["rows"], tool="forecast_sales", chart=res.get("chart"))

        if has("mavsum"):
            res = ai_predictive.seasonal_demand_analysis(self.db)
            return Reply(res["answer"], "analytics", res["rows"], tool="seasonal_demand", chart=res.get("chart"))

        if has("grafik", "grafig", "diagramma", "dinamika", "chart"):
            if has("daromad", "xarajat", "chiqim"):
                kind, sec = "income_expense", "finance"
            elif has("ombor", "qoldiq"):
                kind, sec = "warehouse_stock", "stock"
            elif has("qarz", "nasiya"):
                kind, sec = "debt_dynamics", "debts"
            elif has("mahsulot", "reyting", "tovar"):
                kind, sec = "product_ranking", "analytics"
            else:
                kind, sec = "sales_dynamics", "analytics"
            res = ai_predictive.build_visual_chart(self.db, kind, self.p.start, self.p.end, self.p.label)
            return Reply(res["answer"], sec, res["rows"], tool=f"chart_{kind}", chart=res.get("chart"))

        if has("hisobot") and has("haftalik", "oylik", "ombor", "savdo", "moliya", "moliyaviy", "qarz", "qarzdorlik", "ishlab"):
            if has("ombor"):
                return self.stock()
            if has("qarz", "qarzdorlik"):
                return self.debts()
            if has("ishlab"):
                return self.production()
            if has("moliya", "moliyaviy"):
                return self.profit()
            if has("savdo", "haftalik", "oylik"):
                return self.sales()
        return None

    def _insight_route(self) -> Reply | None:
        has, word, t = self.has, self.word, self.text
        # «bugungi hisobot» — avvalgidek umumiy hisobot; batafsil kunlik hisobot alohida so'raladi
        if (has("hisobot") and has("kunlik", "kundalik")) or "kun yakun" in t:
            return self.daily_report()
        why = word("nega", "nimaga", "nimadan") or "nima uchun" in t or has("sabab")
        if why and has("savdo", "sotuv", "sotil", "sotdik"):
            return self.sales_change()
        if has("etibor", "diqqat") and has("mahsulot", "tovar"):
            return self.focus_products()
        if has("qarz", "nasiya") and has("muammo", "tahlil", "xavf"):
            return self.debt_problems()
        if has("foydali") or "eng foydali" in t:
            return self.most_profitable()
        if has("muammo", "ogohlantir", "xavf", "tavsiya", "maslahat", "etibor"):
            return self.insights()
        return None

    def insights(self) -> Reply:
        return self._insights().insights_reply()

    def daily_report(self) -> Reply:
        return self._insights().daily_reply(self.p.start if self.p.given else self.today)

    def sales_change(self) -> Reply:
        return self._insights().why_sales_changed(self.p)

    def focus_products(self) -> Reply:
        return self._insights().focus_products()

    def debt_problems(self) -> Reply:
        return self._insights().debt_problems()

    def most_profitable(self) -> Reply:
        return self._insights().most_profitable(self.p if self.p.given else None)

    # --- xotira (services/ai_memory.py)
    _REMEMBER = re.compile(r"^\s*(?:eslab\s+qol\w*|esda\s+tut\w*|yodda\s+tut\w*|eslab\s+qo[‘'’`]?y\w*)\s*[:,-]?\s*(.*)$",
                           re.I | re.S)

    def _memory_route(self) -> Reply | None:
        from . import ai_memory
        t = self.text
        mt = self._REMEMBER.match(self.raw or "")
        show = any(c in t for c in ("nimani eslab qolding", "nima eslab qolding", "xotirangda nima", "xotirani korsat",
                                    "xotirang", "men haqimda nima bilasan", "eslab qolganlaring"))
        forget = re.search(r"\bunut\w*\b", t) or "xotiradan ochir" in t or "xotirani tozala" in t
        if not (mt or show or forget):
            return None
        if self.user is None:
            return Reply("Xotira faqat tizimga kirgan foydalanuvchi uchun ishlaydi.", tool="memory_show")
        if mt:
            ok, msg = ai_memory.remember(self.db, self.user, mt[1])
            return Reply(msg, tool="memory_save", understood=True)
        if forget:
            what = re.sub(r"\b(ni|larni|ini)?\s*unut\w*\b|xotiradan ochir\w*|xotirani tozala\w*", " ", t)
            n = ai_memory.forget(self.db, self.user, what)
            return Reply(f"{n} ta eslatma o‘chirildi." if n else "Bunday eslatma topilmadi.", tool="memory_forget")
        snap = ai_memory.snapshot(self.db, self.user)
        lt = snap["long_term"]
        rows = [row("ESLATMALAR (siz aytgan)", f"{len(lt['notes'])} ta")]
        rows += [row(x["text"], "", "afzallik" if x["kind"] == "preference" else "eslatma") for x in lt["notes"][:10]]
        rows.append(row("TEZ-TEZ SO‘RAYDIGANLARINGIZ", ""))
        rows += [row(x["question"], f"{x['count']} marta") for x in lt["frequent"]]
        uc = snap["user_context"]
        rows += [row("Javob shakli", {"short": "qisqa", "detailed": "batafsil"}.get(uc["answer_style"], "oddiy")),
                 row("Rolingiz", uc["role"], f"{uc['allowed_tools']} / {uc['total_tools']} vosita ochiq"),
                 row("Oxirgi amallar", f"{len(snap['action_history'])} ta")]
        return Reply("Sizning xotirangiz (faqat sizga ko‘rinadi):", None, rows, tool="memory_show")

    # --- biznes bilimlari (bazadan jonli)
    _UNIT_WORDS = {"pachka": "pachka", "pochka": "pachka", "quti": "pachka", "korobka": "pachka", "kv": "m2",
                   "m2": "m2", "kvadrat": "m2", "metr": "m2", "dona": "dona", "ta": "dona", "plitka": "dona"}

    def _unit_of(self, tok: str) -> str | None:
        for w, u in self._UNIT_WORDS.items():
            if tok == w or (len(w) >= 4 and tok.startswith(w)):
                return u
        return None

    def _units_route(self) -> Reply | None:
        """«5 pachka Krea 044 necha m2?», «60x60 1 pachkada nechta dona?», «10 kv necha pachka?»."""
        t = self.text
        if not re.search(r"\b(necha|nechta|qancha|nechchi)\b", t):
            return None
        toks = self.toks
        units = [(i, self._unit_of(tk)) for i, tk in enumerate(toks) if self._unit_of(tk)]
        if not units:
            return None
        q_idx = next(i for i, tk in enumerate(toks) if tk in ("necha", "nechta", "qancha", "nechchi"))
        src = next(((i, u) for i, u in units if i < q_idx), None)
        dst = next(((i, u) for i, u in units if i > q_idx), None)
        if src is None or dst is None or src[1] == dst[1]:
            return None
        amount = Decimal(1)
        if src[0] > 0 and re.fullmatch(r"\d+(?:\.\d+)?", toks[src[0] - 1]):
            amount = Decimal(toks[src[0] - 1])
        size, size_ids = self._size()
        _, p_ids = self._match(self.db.execute(select(m.Product.id, m.Product.name).where(
            m.Product.is_active.is_(True), m.Product.deleted_at.is_(None))).all())
        ids = set(p_ids) or set(size_ids or ())
        if not ids and self._category():
            cat = self._category()
            ids = {pid for pid, in self.db.execute(select(m.Product.id).where(
                m.Product.category == cat, m.Product.is_active.is_(True), m.Product.deleted_at.is_(None)))}
        if not ids:
            return Reply("Qaysi mahsulot yoki o‘lcham uchun hisoblay? Masalan: «5 pachka Krea 044 necha m2?» yoki "
                         "«60x60 1 pachkada nechta dona?».", tool="convert_units", clarify=True)
        prods = self.db.scalars(select(m.Product).where(m.Product.id.in_(ids)).order_by(m.Product.name)).all()
        rows, results = [], set()
        for p in prods[:8]:
            res = convert_qty(p, amount, src[1], dst[1])
            rows.append(row(p.name, res[0], res[1]))
            results.add(res[0])
        a = qty(amount)
        label = f"{a} {src[1]} → {dst[1]}"
        if len(prods) == 1:
            return Reply(f"{prods[0].name}: {a} {src[1]} = {rows[0]['value']}." + (f" {rows[0]['note']}" if rows[0]["note"] else ""),
                         "products", rows, tool="convert_units")
        if len(results) == 1:
            return Reply(f"{label}: {next(iter(results))} (shu o‘lchamdagi {len(prods)} ta mahsulotda bir xil).",
                         "products", rows, tool="convert_units")
        return Reply(f"{label}: mahsulotlarning pachkasi har xil, shuning uchun har biri alohida. Aniq hisob uchun "
                     "mahsulot nomini ayting.", "products", rows, tool="convert_units")

    _CATALOG_CUES = ("mahsulot turlari", "tovar turlari", "qanday turlar", "qanday mahsulotlar bor", "qanday olcham",
                     "olchamlar", "qanday razmer", "razmerlar", "qanday sort", "sortlar", "qanday birlik",
                     "birliklar", "katalog tarkibi", "qanday kategoriya", "kategoriyalar", "qanday pachka")

    def _catalog_route(self) -> Reply | None:
        if not any(c in self.text for c in self._CATALOG_CUES):
            return None
        return self.catalog_profile()

    def catalog_profile(self) -> Reply:
        """Mahsulotlar tarkibi — bilimlar faylidan emas, har safar bazadan (eskirmaydi)."""
        goods = [p for p in self.db.scalars(select(m.Product).where(m.Product.is_active.is_(True),
                                                                     m.Product.deleted_at.is_(None)))
                 if not self._is_service(p.category, p.name)]
        if not goods:
            return Reply("Dasturda hali mahsulot yo‘q.", "products", tool="get_catalog_profile")
        from collections import Counter as _C
        cats = _C(p.category or "Turi yozilmagan" for p in goods)
        units = _C(p.unit or "?" for p in goods)
        sizes = _C("×".join(qty(x) for x in sorted((_dec(p.tile_length), _dec(p.tile_width)), reverse=True))
                   for p in goods if p.tile_length and p.tile_width)
        sorts = _C(sort_key(p.sort) for p in goods if p.sort)
        other_sort = sorts.pop(None, 0)
        boxes = _C(qty(box_m2_of(p)) for p in goods if (p.unit or "").lower() in ("m2", "m²") and box_m2_of(p) > 0)
        no_box = sum(1 for p in goods if (p.unit or "").lower() in ("m2", "m²") and box_m2_of(p) <= 0)
        rows = [row("TURLARI", "")] + [row(k, f"{v} ta") for k, v in cats.most_common(10)]
        rows += [row("O‘LCHOV BIRLIKLARI", "")] + [row(k, f"{v} ta") for k, v in units.most_common()]
        rows += [row("O‘LCHAMLARI (sm)", "")] + [row(k, f"{v} ta") for k, v in sizes.most_common(8)]
        if sorts or other_sort:
            rows += [row("SORTLARI", "")] + [row(f"{k}-sort", f"{v} ta") for k, v in sorted(sorts.items())]
            if other_sort:
                rows.append(row("Sort maydonida boshqa qiymat", f"{other_sort} ta",
                                "kod yoki rang yozilgan — sort deb hisoblanmaydi"))
        if boxes or no_box:
            rows += [row("1 PACHKA (m2)", "")] + [row(f"{k} m2", f"{v} ta") for k, v in boxes.most_common(5)]
            if no_box:
                rows.append(row("Pachka o‘lchami yo‘q", f"{no_box} ta", "pachka bilan sotishda m2 da kiriting"))
        return Reply(f"Dasturda {len(goods)} xil mahsulot: " + ", ".join(f"{k} — {v}" for k, v in cats.most_common(4))
                     + ".", "products", rows, tool="get_catalog_profile")

    def _domain_help(self, d: dict) -> Reply:
        rows = [row("Qanday ishlaydi", "", x) for x in d["mechanism"]]
        rows.append(row("Ma’lumotlar", "", ", ".join(d["data"])))
        rows.append(row("Manba", "", d["source"]))
        section = next((k for k in d.get("modules", []) if k in SECTIONS), None)
        return Reply(f"{d['title']} bo‘limi shunday ishlaydi:", section, rows, suggestions=d.get("questions", [])[:3])

    def _knowledge_warning(self, reply: Reply) -> Reply:
        """Bilimlar kodga mos bo'lmasa (kod yoki baza o'zgargan) — javob «tekshirilmagan» deb belgilanadi."""
        try:
            from ..ai_knowledge.builder import status
            st = status()
        except Exception:  # noqa: BLE001
            return reply
        if st["status"] != "current":
            reply.rows.insert(0, row("Diqqat", "", f"Bilimlar bazasi koddan keyin yangilanmagan ({st['changes']} ta "
                                                   "o‘zgarish). Bu tavsif eskirgan bo‘lishi mumkin — admin "
                                                   "«bilimlarni yangilash»ni bossin."))
        return reply

    def _olib_nav(self) -> bool:
        toks = self.toks
        return any(t == "olib" and i + 1 < len(toks) and toks[i + 1].startswith(("bor", "ot", "kir", "chiq"))
                   for i, t in enumerate(toks))

    def _plan_action(self) -> Reply | None:
        """Savdo, to'lov, mijozni tahrirlash, chekni bekor qilish — faqat reja (ai_planner)."""
        from .ai_planner import plan
        return plan(self)

    # --- dastur haqida (app/ai_knowledge)
    ROLE_WORDS = {"admin": ("admin", "xojayin"), "boshliq": ("boshliq",), "kassir": ("kassir",),
                  "ishchi": ("ishchi",), "haydovchi": ("haydovchi", "shofyor"),
                  "ish_boshqaruvchi": ("ish boshqaruvchi", "boshqaruvchi"), "studio": ("studio xodim", "monitor"),
                  "master": ("master",)}

    def _about_program(self) -> Reply | None:
        t = self.text
        cue_role = any(c in t for c in ("ruxsat", "huquq", "qila oladi", "nima qila", "nimalar qila", "kira oladi"))
        if any(c in t for c in ("qanday hisoblan", "formulasi", "nimadan hisoblan", "qanday topiladi")):
            return self._metric_help(t)
        cue_module = any(c in t for c in ("nima qiladi", "vazifasi", "qanday ishlaydi", "nimaga kerak",
                                          "nima uchun kerak", "haqida malumot", "tushuntir"))
        cue_list = any(c in t for c in ("bolimlar", "qanday bolim", "nima bolim", "dasturda nimalar",
                                        "modullar", "dastur imkoniyat"))
        if not (cue_role or cue_module or cue_list):
            return None
        from ..ai_knowledge.builder import load
        k = load()
        if cue_role:
            for code, words in self.ROLE_WORDS.items():
                if any(w in t for w in words):
                    return self._role_help(k, code)
        if cue_module:
            best = None
            for d in k.get("domains", []):
                for w in d["words"] + [d["title"]]:
                    w = normalize(w)
                    if w and w in t and (best is None or len(w) > best[0]):
                        best = (len(w), "domain", d)
            for mod in k["modules"]:
                for w in mod["words"]:
                    w = normalize(w)
                    if w in t and (best is None or len(w) > best[0]):
                        best = (len(w), "module", mod)
            if best:
                reply = self._domain_help(best[2]) if best[1] == "domain" else self._module_help(best[2])
                return self._knowledge_warning(reply)
        if cue_list or cue_module:
            return Reply(f"Dasturda {len(k['modules'])} ta asosiy bo‘lim bor. Birortasi haqida so‘rang, "
                         "masalan: «Ombor bo‘limi nima qiladi?»", None,
                         [row(mod["title"], "", mod["purpose"][:140]) for mod in k["modules"]],
                         suggestions=["Ombor bo‘limi nima qiladi?", "Kassir nimalar qila oladi?"])
        return None

    def _metric_help(self, t: str) -> Reply:
        from ..ai_knowledge.builder import load
        metrics = load()["business"]["metrics"]
        best = None
        for x in metrics:
            for w in x["words"]:
                if normalize(w) in t and (best is None or len(w) > best[0]):
                    best = (len(w), x)
        if best:
            return Reply(f"{best[1]['title']}: {best[1]['formula']}.", "finance")
        return Reply("Ko‘rsatkichlar quyidagicha hisoblanadi:", "finance",
                     [row(x["title"], "", x["formula"]) for x in metrics])

    def _module_help(self, mod: dict) -> Reply:
        rows = [row("Vazifasi", "", mod["purpose"])]
        if mod.get("tables"):
            rows.append(row("Ma’lumot jadvallari", f"{len(mod['tables'])} ta", ", ".join(mod["tables"])))
        if mod.get("api"):
            rows.append(row("Server amallari", f"{len(mod['api'])} ta"))
        if mod.get("links"):
            titles = {m2["key"]: m2["title"] for m2 in self._modules()}
            rows.append(row("Bog‘liq bo‘limlar", "", ", ".join(titles.get(x, x) for x in mod["links"])))
        rows += [row("Eslatma", "", n) for n in mod.get("notes", [])]
        section = mod["key"] if mod["key"] in SECTIONS else None
        return Reply(f"{mod['title']}: {mod['purpose']}", section, rows)

    def _modules(self) -> list[dict]:
        from ..ai_knowledge.builder import load
        return load()["modules"]

    def _role_help(self, k: dict, role: str) -> Reply:
        title = next((r["title"] for r in k["roles"] if r["code"] == role), role)
        rows = []
        for mod in k["modules"]:
            routers = set(mod["routers"])
            ok = [a for a in k["api"] if a["module"] in routers and (
                a["access"]["level"] == "login" or role in a["access"]["roles"])]
            if ok:
                rows.append(row(mod["title"], f"{len(ok)} ta amal"))
        note = ("Bu server ruxsatlari. Ilova menyusida qaysi bo‘lim ko‘rinishini master «Ruxsatlar matritsasi»da "
                "alohida sozlaydi.")
        return Reply(f"{title} serverda {len(rows)} ta bo‘lim bilan ishlay oladi. {note}", "users", rows)

    # --- nomlar bo'yicha qidirish
    GENERIC = {"mijoz", "mahsulot", "tovar", "kafel", "tosh", "granit", "marmar", "kerama", "xodim", "admin",
               "kassir", "sort", "qora", "savdo", "ombor", "xizmat", "yangi", "katta", "kichik", "dona",
               "nomsiz", "oddiy", "narx", "qarz", "ishchi", "umumiy", "haydovchi", "usta", "bosh",
               "kim", "eng", "shu", "bor", "jami", "uchun", "qancha", "necha", "qaysi", "bugun", "kecha",
               "hafta", "pul", "kop", "kam", "tolov", "karta", "naqd", "foyda", "hisobot", *MONTHS}

    def _match(self, items: list[tuple[int, str]]) -> tuple[int, list[int]]:
        """Nomi savolda uchragan yozuvlar: (nechta so'z mos, id lar)."""
        best, ids, best_ratio = 0, [], 0.0
        for id_, name in items:
            words = [w for w in normalize(name or "").split() if len(w) >= 3 or w.isdigit()]
            strong = hits = 0
            for w in words:
                if any(t == w or (len(w) >= 3 and not w.isdigit() and t.startswith(w)
                                  and re.fullmatch(self.SUFFIX, t[len(w):])) for t in self.toks):
                    hits += 1
                    strong += not w.isdigit() and w not in self.GENERIC and not SIZE_WORD.fullmatch(w) and not any(
                        w.startswith(s) for _, stems in SECTION_WORDS for s in stems if len(s) >= 4)
            if not strong:
                continue
            ratio = hits / len(words)
            if (hits, ratio) > (best, best_ratio):
                best, best_ratio, ids = hits, ratio, [id_]
            elif (hits, ratio) == (best, best_ratio):
                ids.append(id_)
        return best, ids

    # Egalik va kelishik qo'shimchalari: «Valining», «Valida», «kristaldan»
    SUFFIX = r"(i|si|lar|lari)?(ning|ni|ga|ka|qa|da|dan|dagi|ka|chi|niki)?"

    def _category(self) -> str | None:
        """Savolda aytilgan mahsulot turi: «marmar qancha qoldi» -> Marmar."""
        found = None
        for c in self.db.scalars(select(m.Product.category).where(m.Product.is_active.is_(True)).distinct()):
            words = normalize(c or "").split()
            if words and "xizmat" not in words[0] and all(
                    any(t.startswith(w) and re.fullmatch(self.SUFFIX, t[len(w):]) for t in self.toks) for w in words):
                if found is None or len(c) > len(found):
                    found = c
        return found

    def _size(self) -> tuple[tuple[Decimal, Decimal] | None, set[int] | None]:
        """«120x60», «120×60», «120 ga 60» → shu o'lchamdagi mahsulotlar (tartibi muhim emas: 30x60 = 60x30)."""
        mt = re.search(r"\b(\d{2,3}(?:\.\d)?) ?(?:x|ga|na)? ?(\d{2,3}(?:\.\d)?)\b", self.text)
        if not mt:
            return None, None
        a, b = Decimal(mt[1]), Decimal(mt[2])
        if not (10 <= a <= 400 and 10 <= b <= 400):
            return None, None
        return (a, b), self._size_ids(a, b)

    def _size_ids(self, a: Decimal, b: Decimal) -> set[int]:
        want = sorted((a, b))
        return {pid for pid, l, w in self.db.execute(select(m.Product.id, m.Product.tile_length, m.Product.tile_width)
                                                      .where(m.Product.tile_length.is_not(None)))
                if l and w and sorted((_dec(l), _dec(w))) == want}

    def _sort(self) -> tuple[str | None, set[int] | None]:
        """«1-sort», «1.5 sortlari», «oliy sort» → shu sortdagi mahsulotlar (products.sort)."""
        mt = re.search(r"\b(1\.5|1|2|3|oliy)\s?(?:chi\s)?(?:sort|navli|nav\b)", self.text)
        if not mt:
            return None, None
        return mt[1], self._sort_ids(mt[1])

    def _sort_ids(self, value: str) -> set[int]:
        return {pid for pid, srt in self.db.execute(select(m.Product.id, m.Product.sort).where(m.Product.sort.is_not(None)))
                if sort_key(srt) == value}

    def _named(self) -> Reply | None:
        db = self.db
        c_hits, c_ids = self._match(db.execute(select(m.Customer.id, m.Customer.name)).all())
        p_hits, p_ids = self._match(db.execute(select(m.Product.id, m.Product.name).where(
            m.Product.is_active.is_(True), m.Product.deleted_at.is_(None))).all())
        if self.has("xodim", "ishchi", "maosh") and not self.has("mijoz", "qarz", "nasiya", "xaridor", "mahsulot", "tovar", "kafel", "marmar", "ombor"):
            c_hits, c_ids = 0, []
            p_hits, p_ids = 0, []
        u_hits, u_ids = self._match(db.execute(select(m.User.id, m.User.full_name).where(
            m.User.is_archived.is_(False), m.User.role != "master")).all())
        if self.has("mijoz", "qarz", "nasiya", "xaridor") and c_hits:
            p_hits = u_hits = 0
        elif self.has("xodim", "kassir", "ishchi", "maosh", "sotuvchi") and u_hits:
            c_hits = p_hits = 0
        elif self.has("narx", "qoldi", "ombor", "mahsulot", "tovar") and p_hits:
            c_hits = u_hits = 0
        top = max(c_hits, p_hits, u_hits)
        if not top:
            return None
        if p_hits == top:
            return self.product(p_ids)
        return self.customer(c_ids) if c_hits == top else self.employee(u_ids)

    def _sum(self, col, *conds) -> Decimal:
        return Decimal(self.db.scalar(select(func.coalesce(func.sum(col), 0)).where(*conds)) or 0)

    def _live(self) -> list:
        """Davr ichidagi bekor qilinmagan cheklar."""
        return [m.Sale.status != "cancelled", *self.p.conds(m.Sale.created_at)]

    def _totals(self, p: Period | None = None) -> dict:
        """Moliya bo'limidagi /finance/summary bilan bir xil formulalar."""
        p = p or self.p
        live = [m.Sale.status != "cancelled", *p.conds(m.Sale.created_at)]
        e = p.conds(m.Expense.created_at)
        revenue, cogs = self._sum(m.Sale.total, *live), self._sum(m.Sale.total_cost, *live)
        expenses = self._sum(m.Expense.amount, m.Expense.type == "expense", *e)
        refunds = self._sum(m.Expense.amount, m.Expense.type == "refund", *e)
        paid = self._sum(m.Payment.amount, *p.conds(m.Payment.created_at))
        count = self.db.scalar(select(func.count(m.Sale.id)).where(*live)) or 0
        # Asosiy oyna kabi: shu davr cheklarining to'langan qismi va nasiyaga qolgani
        paid_sales = debt = ZERO
        debt_count = 0
        for total, sale_paid in self.db.execute(select(m.Sale.total, m.Sale.paid).where(*live)):
            total, sale_paid = Decimal(total or 0), Decimal(sale_paid or 0)
            paid_sales += min(sale_paid, total)
            if sale_paid < total:
                debt += total - sale_paid
                debt_count += 1
        # Davrdan oldingi cheklarning qarzi uchun shu davrda kelgan to'lovlar
        old_collected = ZERO
        if p.given:
            old_collected = self._sum(m.Payment.amount, *p.conds(m.Payment.created_at),
                                      m.Payment.sale_id.in_(select(m.Sale.id).where(
                                          m.Sale.created_at < datetime.combine(p.start, time.min))))
        return dict(revenue=revenue, cogs=cogs, expenses=expenses, refunds=refunds, cash=paid - refunds,
                    net=revenue - cogs - expenses, count=count, paid_sales=paid_sales, debt=debt,
                    debt_count=debt_count, old_collected=old_collected)

    def _money_rows(self, t: dict) -> list[dict]:
        """Savdo → to'langan → nasiya → eski qarzlardan → kassaga jami (Asosiy oyna bilan bir xil)."""
        rows = [row("Savdo", som(t["revenue"]), f"{t['count']} ta chek"),
                row("To‘langan (shu cheklardan)", som(t["paid_sales"])),
                row("Nasiyaga qolgan", som(t["debt"]), f"{t['debt_count']} ta chek" if t["debt_count"] else None)]
        if t["old_collected"]:
            rows.append(row("Eski qarzlardan undirildi", som(t["old_collected"]),
                            "oldingi cheklarning qarziga shu davrda to‘langan"))
        if t["refunds"]:
            rows.append(row("Mijozlarga qaytarilgan", "− " + som(t["refunds"])))
        rows.append(row("Kassaga jami tushgan", som(t["cash"]),
                        "shu davrdagi barcha to‘lovlar, qaytarilgan pul ayirilgan"))
        return rows

    def _debt_rows(self) -> list:
        left = func.sum(m.Sale.total - m.Sale.paid)
        return self.db.execute(
            select(m.Sale.customer_id, m.Customer.name, m.Customer.phone, left, func.min(m.Sale.created_at))
            .outerjoin(m.Customer, m.Sale.customer_id == m.Customer.id)
            .where(m.Sale.status != "cancelled", m.Sale.paid < m.Sale.total)
            .group_by(m.Sale.customer_id, m.Customer.name, m.Customer.phone).order_by(left.desc())).all()

    # --- javoblar: umumiy
    def summary(self) -> Reply:
        t = self._totals()
        first = self.db.scalar(select(func.min(m.Sale.created_at)))
        since = f" ({day(first)} dan)" if first and not self.p.given else ""
        debts = self._debt_rows()
        n_prod = self.db.scalar(select(func.count(m.Product.id)).where(
            m.Product.is_active.is_(True), m.Product.deleted_at.is_(None))) or 0
        n_cust = self.db.scalar(select(func.count(m.Customer.id))) or 0
        rows = self._money_rows(t) + [
            row("Tannarx", som(t["cogs"])), row("Yalpi foyda", som(t["revenue"] - t["cogs"])),
            row("Xarajatlar", som(t["expenses"])), row("Sof foyda", som(t["net"]), "xarajatlar ayirilgan"),
            row("Umumiy qarzdorlik (hozir)", som(sum((d[3] for d in debts), ZERO)), f"{len(debts)} ta mijoz"),
            row("Mahsulot turlari", f"{n_prod} ta"), row("Mijozlar", f"{n_cust} ta")]
        return Reply(f"{self.p.label}{since}: savdo {som(t['revenue'])}, shundan to‘langan {som(t['paid_sales'])}, "
                     f"nasiyaga {som(t['debt'])}; kassaga jami {som(t['cash'])} tushgan; sof foyda {som(t['net'])}.",
                     "finance", rows, suggestions=["Eng ko‘p sotilgan mahsulotlar", "Oyma-oy savdo", "Qarzdorlar"])

    def sale_by_id(self, sale_id: int) -> Reply:
        s = self.db.get(m.Sale, sale_id)
        if s is None:
            return Reply(f"#{sale_id} raqamli chek topilmadi.", "sales", tool="get_sale_by_id")
        items = self.db.scalars(select(m.SaleItem).where(m.SaleItem.sale_id == s.id)).all()
        who = s.customer.name if s.customer else "Nomsiz mijoz"
        debt = max(Decimal(s.total or 0) - Decimal(s.paid or 0), Decimal(0))
        status_uz = {"completed": "Yakunlangan", "order": "Buyurtma", "cancelled": "Bekor qilingan"}.get(s.status, s.status)
        rows_out = [
            row("Chek raqami", f"#{s.id}", f"{s.created_at:%d.%m.%Y %H:%M}" if s.created_at else status_uz),
            row("Mijoz", who, status_uz),
            row("Jami summa", som(s.total), f"To‘langan: {som(s.paid)}"),
        ]
        if debt > 0:
            rows_out.append(row("Qarz (nasiya)", som(debt)))
        for it in items[:10]:
            rows_out.append(row(it.product_name, f"{qty(it.quantity, '')} × {som(it.unit_price)}", som(it.line_total)))
        return Reply(
            f"Chek #{s.id} ({who}, {status_uz}): jami {som(s.total)}, to‘langan {som(s.paid)}"
            + (f", qarz {som(debt)}." if debt > 0 else "."),
            "sales",
            rows_out,
            tool="get_sale_by_id",
        )

    def sales(self) -> Reply:
        t = self._totals()
        if not t["count"]:
            return Reply(f"{self.p.label}: savdo yo‘q.", "sales")
        return Reply(f"{self.p.label}: {som(t['revenue'])} savdo ({t['count']} ta chek), shundan to‘langan "
                     f"{som(t['paid_sales'])}, nasiyaga {som(t['debt'])}.", "sales",
                     self._money_rows(t) + [row("O‘rtacha chek", som(t["revenue"] / t["count"]))],
            suggestions=["Eng ko‘p sotilgan mahsulotlar", "O‘tgan oychi?"])

    def profit(self) -> Reply:
        t = self._totals()
        return Reply(f"{self.p.label}: sof foyda {som(t['net'])}.", "finance", [
            row("Savdo", som(t["revenue"])), row("Tannarx", "− " + som(t["cogs"])),
            row("Yalpi foyda", som(t["revenue"] - t["cogs"])), row("Xarajatlar", "− " + som(t["expenses"])),
            row("Sof foyda", som(t["net"]))], suggestions=["Xarajatlar", "O‘tgan oychi?"])

    def compare(self) -> Reply:
        a = self.today.replace(day=1)
        e = a - timedelta(days=1)
        cur = self._totals(Period(a, self.today))
        # Adolatli solishtirish: o'tgan oyning ham xuddi shu kunigacha
        prev = self._totals(Period(e.replace(day=1), e.replace(day=min(self.today.day, e.day))))

        def line(label, k):
            c, o = cur[k], prev[k]
            diff = f"{(c - o) / abs(o) * 100:+.0f}%" if o else "—"
            f = (lambda v: f"{v} ta") if k == "count" else som
            return row(label, f(c), f"o‘tgan oy: {f(o)} ({diff})")
        return Reply(f"Shu oy va o‘tgan oyning birinchi {self.today.day} kuni solishtirildi.", "finance", [
            line("Savdo", "revenue"), line("Cheklar", "count"), line("Xarajatlar", "expenses"),
            line("Sof foyda", "net")])

    def by_month(self) -> Reply:
        data: dict[tuple, list] = defaultdict(lambda: [ZERO, ZERO, 0])
        for dt, total, cost in self.db.execute(
                select(m.Sale.created_at, m.Sale.total, m.Sale.total_cost).where(*self._live())):
            d = data[(dt.year, dt.month)]
            d[0] += total or 0
            d[1] += (total or 0) - (cost or 0)
            d[2] += 1
        if not data:
            return Reply("Hozircha savdo yo‘q.", "finance")
        rows = [row(f"{MONTHS[mo - 1].capitalize()} {y}", som(v[0]), f"{v[2]} ta chek, yalpi foyda {som(v[1])}")
                for (y, mo), v in sorted(data.items(), reverse=True)[:12]]
        (y, mo), v = max(data.items(), key=lambda kv: kv[1][0])
        return Reply(f"Eng ko‘p savdo {MONTHS[mo - 1]} {y} da bo‘lgan: {som(v[0])}.", "finance", rows)

    # --- pul
    def debts(self) -> Reply:
        data = self._debt_rows()
        if not data:
            return Reply("Hozir qarzdor mijoz yo‘q.", "debts")
        total = sum((d[3] for d in data), ZERO)
        rows = [row(name or "Nomsiz mijoz", som(left), f"{phone or 'telefon yo‘q'}, {day(since)} dan beri")
                for _, name, phone, left, since in data[:LIMIT]]
        more = f" Eng kattalari {LIMIT} tasi:" if len(data) > LIMIT else ""
        dup = self._duplicate_groups()
        debtor_ids = {d[0] for d in data}
        if any(debtor_ids & {c.id for c in g} for g in dup):
            rows.append(row("Diqqat", "", "Ba’zi qarzdorlar bir xil telefon bilan bir necha marta yozilgan: "
                                         "«takroriy mijozlar» deb so‘rang."))
        return Reply(f"{len(data)} ta mijozning jami qarzi {som(total)}.{more}", "debts", rows,
                     suggestions=["Muddati o‘tgan qarzlar", "Qisman to‘langan cheklar"])

    def _purchases(self, *conds) -> list:
        from ..routers.stock import _legacy_supplier, _purchase_view
        out = []
        for mv in self.db.scalars(select(m.StockMovement).options(selectinload(m.StockMovement.product)).where(
                m.StockMovement.kind == m.MV_PURCHASE, *conds).order_by(m.StockMovement.id.desc())):
            _, total, _, _, debt = _purchase_view(mv)
            out.append((mv.supplier or _legacy_supplier(mv.note) or "Nomsiz ta’minotchi",
                        total or ZERO, debt or ZERO, mv))
        return out

    def supplier_debts(self) -> Reply:
        by: dict[str, Decimal] = defaultdict(lambda: ZERO)
        for sup, _, debt, _ in self._purchases():
            if debt > 0:
                by[sup] += debt
        if not by:
            return Reply("Ta’minotchilarga qarzimiz yo‘q.", "purchases")
        return Reply(f"Ta’minotchilarga jami qarzimiz {som(sum(by.values(), ZERO))}.", "purchases",
                     [row(k, som(v)) for k, v in sorted(by.items(), key=lambda x: -x[1])[:LIMIT]])

    def purchases(self) -> Reply:
        data = self._purchases(*self.p.conds(m.StockMovement.created_at))
        if not data:
            return Reply(f"{self.p.label}: xarid yo‘q.", "purchases")
        total = sum((x[1] for x in data), ZERO)
        return Reply(f"{self.p.label}: {len(data)} ta xarid, jami {som(total)}. Oxirgilari:", "purchases", [
            row(mv.product.name if mv.product else "—", som(t),
                f"{qty(mv.qty_delta, mv.product.unit if mv.product else None)}, {sup}, {day(mv.created_at)}")
            for sup, t, _, mv in data[:LIMIT]], suggestions=["Ta’minotchilarga qarzimiz"])

    EXPENSE_NAMES = {"salary": "Oylik maosh", "rent": "Ijara", "utilities": "Kommunal", "other": "Boshqa",
                     "transport": "Transport", "tax": "Soliq"}

    def expenses(self) -> Reply:
        s = func.sum(m.Expense.amount)
        data = self.db.execute(select(m.Expense.category, s, func.count()).where(
            m.Expense.type == "expense", *self.p.conds(m.Expense.created_at))
            .group_by(m.Expense.category).order_by(s.desc())).all()
        if not data:
            return Reply(f"{self.p.label}: xarajat yo‘q.", "finance")
        return Reply(f"{self.p.label}: jami xarajat {som(sum((d[1] for d in data), ZERO))}.", "finance",
                     [row(self.EXPENSE_NAMES.get(c, c), som(v), f"{n} ta yozuv") for c, v, n in data[:LIMIT]])

    def cash(self) -> Reply:
        names = {"cash": "Naqd", "naqd": "Naqd", "card": "Karta", "karta": "Karta", "bank": "Bank",
                 "transfer": "Bank"}
        by: dict[str, Decimal] = defaultdict(lambda: ZERO)
        for method, v in self.db.execute(select(m.Payment.method, func.sum(m.Payment.amount)).where(
                *self.p.conds(m.Payment.created_at)).group_by(m.Payment.method)):
            by[names.get((method or "cash").lower(), method)] += v or 0
        t = self._totals()
        rows = [row(k, som(v)) for k, v in sorted(by.items(), key=lambda x: -x[1])]
        rows.append(row("Shu davr cheklaridan", som(t["cash"] + t["refunds"] - t["old_collected"])))
        if t["old_collected"]:
            rows.append(row("Eski qarzlardan undirildi", som(t["old_collected"])))
        if t["refunds"]:
            rows.append(row("Mijozlarga qaytarilgan", "− " + som(t["refunds"])))
        rows.append(row("Nasiyaga qolgan (shu davr cheklari)", som(t["debt"])))
        return Reply(f"{self.p.label}: kassaga jami {som(t['cash'])} tushgan, nasiyaga {som(t['debt'])} qolgan "
                     f"(xarajatlar ayirilmagan).",
                     "finance", rows)

    def refunds(self) -> Reply:
        conds = [m.Expense.type == "refund", *self.p.conds(m.Expense.created_at)]
        total = self._sum(m.Expense.amount, *conds)
        data = self.db.scalars(select(m.Expense).where(*conds).order_by(m.Expense.id.desc()).limit(LIMIT)).all()
        if not data:
            return Reply(f"{self.p.label}: mijozga qaytarilgan pul yo‘q.", "finance")
        return Reply(f"{self.p.label}: mijozlarga jami {som(total)} qaytarilgan.", "finance",
                     [row(e.note or "Qaytarish", som(e.amount), day(e.created_at)) for e in data])

    def currency(self) -> Reply:
        from ..routers.finance import get_currency_rate
        c = get_currency_rate()
        if not c.get("date"):
            return Reply("Markaziy bank kursini hozir olib bo‘lmadi. Birozdan keyin qayta so‘rang.")
        return Reply(f"Markaziy bank kursi: 1 dollar = {som(c['rate'])} ({c['date']}).")

    # --- cheklar
    def _sale_rows(self, sales) -> list[dict]:
        return [row(f"Chek #{s.id} — {s.customer.name if s.customer else 'Nomsiz mijoz'}", som(s.total),
                    f"{day(s.created_at)}, {', '.join(i.product_name for i in s.items[:3])}"
                    + (f" va yana {len(s.items) - 3} xil" if len(s.items) > 3 else "")
                    + (f", qarz {som(s.total - s.paid)}" if s.status != "cancelled" and s.paid < s.total else ""))
                for s in sales]

    def _list_sales(self, *conds) -> tuple[int, Decimal, list]:
        n = self.db.scalar(select(func.count(m.Sale.id)).where(*conds)) or 0
        sales = self.db.scalars(select(m.Sale).options(selectinload(m.Sale.customer), selectinload(m.Sale.items)).where(*conds)
                                .order_by(m.Sale.id.desc()).limit(LIMIT)).all()
        return n, self._sum(m.Sale.total, *conds), sales

    def receipt(self, sid: int) -> Reply:
        s = self.db.get(m.Sale, sid)
        if s is None:
            return Reply(f"#{sid} raqamli chek topilmadi.", "sales")
        status = {"cancelled": "bekor qilingan", "order": "buyurtma", "completed": "yakunlangan"}.get(
            s.status, "qaytarish bo‘lgan" if "return" in s.status else s.status)
        rows = [row(i.product_name, som(i.line_total), f"{qty(i.quantity)} × {som(i.unit_price)}") for i in s.items]
        rows += [row("To‘langan", som(s.paid))]
        if s.status != "cancelled" and s.paid < s.total:
            rows.append(row("Qarz", som(s.total - s.paid)))
        return Reply(f"Chek #{s.id}, {day(s.created_at)}: {s.customer.name if s.customer else 'Nomsiz mijoz'}, "
                     f"{som(s.total)}, {status}.", "sales", rows)

    def receipts(self) -> Reply:
        n, total, sales = self._list_sales(*self._live())
        if not n:
            return Reply(f"{self.p.label}: savdo yo‘q.", "sales")
        return Reply(f"{self.p.label}: {n} ta chek, jami {som(total)}. Oxirgilari:", "sales", self._sale_rows(sales))

    def orders(self) -> Reply:
        n, total, sales = self._list_sales(m.Sale.status == "order", *self.p.conds(m.Sale.created_at))
        if not n:
            return Reply("Topshirilmagan buyurtma yo‘q.", "orders")
        return Reply(f"Topshirilmagan {n} ta buyurtma bor, jami {som(total)}.", "orders", self._sale_rows(sales))

    def cancelled(self) -> Reply:
        n, total, sales = self._list_sales(m.Sale.status == "cancelled", *self.p.conds(m.Sale.created_at))
        if not n:
            return Reply(f"{self.p.label}: bekor qilingan chek yo‘q.", "sales")
        return Reply(f"{self.p.label}: {n} ta chek bekor qilingan, jami {som(total)}.", "sales",
                     self._sale_rows(sales))

    # --- mahsulot va ombor
    def _is_service(self, category, name="") -> bool:
        return "xizmat" in (category or "").lower() or (name or "").lower().startswith(
            ("razmer kesish", "faska ochish", "silliqlash", "chizish"))

    def _goods(self) -> list:
        return [p for p in self.db.scalars(select(m.Product).where(
            m.Product.is_active.is_(True), m.Product.deleted_at.is_(None)).order_by(m.Product.name))
            if not self._is_service(p.category, p.name) and self.category in (None, p.category)
            and (self.size_ids is None or p.id in self.size_ids)
            and (getattr(self, "sort_ids", None) is None or p.id in self.sort_ids)]

    def _sold(self) -> list:
        """(id, nomi, kategoriya, birlik, miqdor, summa) — davrda sotilganlar, summa bo'yicha."""
        s = func.sum(m.SaleItem.line_total)
        return self.db.execute(
            select(m.Product.id, m.Product.name, m.Product.category, m.Product.unit,
                   func.sum(m.SaleItem.quantity), s)
            .join(m.Sale, m.SaleItem.sale_id == m.Sale.id).join(m.Product, m.SaleItem.product_id == m.Product.id)
            .where(*self._live()).group_by(m.Product.id, m.Product.name, m.Product.category, m.Product.unit)
            .order_by(s.desc())).all()

    def top_products(self, least: bool = False) -> Reply:
        data = [d for d in self._sold() if not self._is_service(d[2], d[1]) and self.category in (None, d[2])
                and (self.size_ids is None or d[0] in self.size_ids)
                and (getattr(self, "sort_ids", None) is None or d[0] in self.sort_ids)]
        if not data:
            return Reply(f"{self.p.label}{self._size_label()}: sotilgan mahsulot yo‘q.", "sales")
        prods = {p.id: p for p in self.db.scalars(select(m.Product).where(m.Product.id.in_([d[0] for d in data[:LIMIT]])))}
        if least:
            data = data[::-1]
        kind = (f" ({self.category})" if self.category else "") + self._size_label()
        return Reply(f"{self.p.label}{kind}: summa bo‘yicha eng {'kam' if least else 'ko‘p'} sotilgani — {data[0][1]}, "
                     f"{som(data[0][5])}.", "products",
                     [row(f"{i}. {d[1]}", som(d[5]), qty_full(prods[d[0]], d[4]) if d[0] in prods else qty(d[4], d[3]))
                      for i, d in enumerate(data[:LIMIT], 1)])

    def _size_label(self) -> str:
        bits = []
        if self.size:
            bits.append(f"{qty(self.size[0])}×{qty(self.size[1])}")
        if getattr(self, "sort", None):
            bits.append(f"{self.sort}-sort")
        return f" ({', '.join(bits)})" if bits else ""

    def services(self) -> Reply:
        data = [d for d in self._sold() if self._is_service(d[2], d[1])]
        if not data:
            return Reply(f"{self.p.label}: xizmat sotilmagan.", "finance")
        return Reply(f"{self.p.label}: xizmatlardan {som(sum((d[5] for d in data), ZERO))}.", "finance",
                     [row(d[1], som(d[5]), qty(d[4], d[3])) for d in data[:LIMIT]])

    def unsold(self) -> Reply:
        sold = {d[0] for d in self._sold()}
        data = [p for p in self._goods() if p.id not in sold and (p.stock or 0) > 0]
        data.sort(key=lambda p: -(p.stock * (p.cost_price or 0)))
        if not data:
            return Reply(f"{self.p.label}: ombordagi hamma mahsulotdan sotilgan.", "stock")
        return Reply(f"{self.p.label}: omborda bor, lekin sotilmagan {len(data)} ta mahsulot.", "stock",
                     [row(p.name, qty_full(p, p.stock), f"tannarxi {som(p.stock * (p.cost_price or 0))}")
                      for p in data[:LIMIT]])

    def low_stock(self) -> Reply:
        """Kam qolgan va tugagan tovarlar. Avval oxirgi 30 kunda sotilgani (haqiqatan kerakligi), keyin
        chegaradan pastlari; hech sotilmaydigan tugaganlar oxirida."""
        goods = self._goods()
        limit = {p.id: (_dec(p.min_stock) if p.min_stock is not None else Decimal(15)) for p in goods}
        data = [p for p in goods if _dec(p.stock) <= limit[p.id]]
        if not data:
            return Reply("Kam qolgan mahsulot yo‘q.", "stock")
        since = datetime.combine(self.today - timedelta(days=29), time.min)
        sold = {pid: _dec(q) for pid, q in self.db.execute(
            select(m.SaleItem.product_id, func.sum(m.SaleItem.quantity)).join(m.Sale, m.SaleItem.sale_id == m.Sale.id)
            .where(m.Sale.status != "cancelled", m.Sale.created_at >= since).group_by(m.SaleItem.product_id))}
        out = [p for p in data if _dec(p.stock) <= 0]
        low = [p for p in data if _dec(p.stock) > 0]
        out_sold = sorted((p for p in out if sold.get(p.id)), key=lambda p: -sold[p.id])
        out_idle = [p for p in out if not sold.get(p.id)]
        low.sort(key=lambda p: (_dec(p.stock) / limit[p.id]) if limit[p.id] else Decimal(0))
        ordered = out_sold + low + out_idle
        names: dict[str, int] = defaultdict(int)
        for p in data:
            names[p.name.strip().lower()] += 1

        def label(p):
            if names[p.name.strip().lower()] < 2:
                return p.name
            extra = [x for x in (size_text(p), f"{sort_key(p.sort)}-sort" if sort_key(p.sort) else None, p.category) if x]
            return f"{p.name} ({', '.join(extra) if extra else '#' + str(p.id)})"

        def note(p):
            lim = f"chegara {qty(limit[p.id], p.unit)}" + (" (standart)" if p.min_stock is None else "")
            q = sold.get(p.id)
            return lim + (f"; 30 kunda {qty(q, p.unit)} sotilgan" if q else "; 30 kunda sotilmagan")

        show = 20
        rows = [row(label(p), "tugagan" if _dec(p.stock) <= 0 else qty_full(p, p.stock), note(p))
                for p in ordered[:show]]
        if len(ordered) > show:
            rows.append(row("…", "", f"yana {len(ordered) - show} ta — to‘liq ro‘yxat Ombor oynasida"))
        text = (f"{len(data)} ta mahsulot kam qolgan: {len(out)} tasi tugagan"
                + (f" (shundan {len(out_sold)} tasi oxirgi 30 kunda sotilgan — birinchi navbatda shular)" if out_sold else "")
                + f", {len(low)} tasi chegaradan past.")
        return Reply(text, "stock", rows, suggestions=["Qaysi mahsulotga ko‘proq e’tibor berishimiz kerak?"])

    def stock(self) -> Reply:
        data = [p for p in self._goods() if (p.stock or 0) > 0]
        cost = sum((p.stock * (p.cost_price or 0) for p in data), ZERO)
        price = sum((p.stock * (p.price or 0) for p in data), ZERO)
        top = sorted(data, key=lambda p: -(p.stock * (p.cost_price or 0)))[:LIMIT]
        where = (f"Omborda «{self.category}» bo‘yicha" if self.category else "Omborda") + self._size_label()
        if self.size and not data:
            return Reply(f"Omborda{self._size_label()} o‘lchamdagi mahsulot qolmagan "
                         f"(bu o‘lchamda {len(self.size_ids or ())} xil mahsulot ro‘yxatda).", "stock")
        units: dict[str, Decimal] = defaultdict(lambda: ZERO)
        for p in data:
            units[p.unit or "?"] += _dec(p.stock)
        unit_rows = [row(f"Jami ({u})", qty(v, u)) for u, v in units.items()] if self.size or self.category or getattr(self, "sort", None) else []
        return Reply(f"{where} {len(data)} xil mahsulot bor: tannarxda {som(cost)}, sotuv narxida {som(price)}.",
                     "stock", unit_rows + [row(p.name, qty_full(p, p.stock), som(p.stock * (p.cost_price or 0)))
                                           for p in top],
                     suggestions=["Qaysi tovar kam qoldi?", "Sotilmagan mahsulotlar"])

    def products(self) -> Reply:
        by: dict[str, int] = defaultdict(int)
        goods = self._goods()
        for p in goods:
            by[p.category or "Kategoriyasiz"] += 1
        return Reply(f"Dasturda {len(goods)} xil mahsulot bor.", "products",
                     [row(k, f"{v} ta") for k, v in sorted(by.items(), key=lambda x: -x[1])[:LIMIT]],
                     suggestions=["Eng ko‘p sotilgan mahsulotlar", "Qaysi tovar kam qoldi?"])

    def product(self, ids: list[int]) -> Reply:
        items = self.db.scalars(select(m.Product).where(m.Product.id.in_(ids)).order_by(m.Product.name)).all()
        sold = {d[0]: d for d in self._sold() if d[0] in set(ids)}
        if len(items) > 1:
            return Reply(f"{len(items)} ta mahsulot topildi.", "products",
                         [row(p.name, qty_full(p, p.stock), f"narxi {som(p.price)} / {p.unit}") for p in items[:LIMIT]],
                         suggestions=[p.name for p in items[:4]])
        p = items[0]
        d = sold.get(p.id)
        prof = self._profit_by_product({p.id}).get(p.id)
        rows = [row("Omborda", qty_full(p, p.stock)), row("Sotuv narxi", som(p.price) + f" / {p.unit}"),
                row("Tannarxi", som(p.cost_price) + f" / {p.unit}"),
                row(f"Sotilgan ({self.p.label.lower()})", qty_full(p, d[4] if d else 0), som(d[5] if d else 0))]
        if size_text(p):
            rows.insert(0, row("O‘lchami", size_text(p) + " sm"))
        if prof:
            rows.append(row(f"Foyda ({self.p.label.lower()})", som(prof[2]), f"tannarx {som(prof[1])}"))
        for label, v in (("1-sort narxi", p.price_sort1), ("1.5-sort narxi", p.price_sort1_5),
                         ("2-sort narxi", p.price_sort2)):
            if p.has_sorts and v:
                rows.append(row(label, som(v)))
        return Reply(f"{p.name}: omborda {qty_full(p, p.stock)}, narxi {som(p.price)} / {p.unit}.", "products", rows)

    def _profit_by_product(self, only: set[int] | None = None) -> dict[int, tuple]:
        """{id: (tushum, tannarx, foyda, miqdor)} — sotuv paytidagi tannarx (sale_items.unit_cost) bo'yicha.
        Qaytarishlar qatordan ayirilgan (sales.process_return), bekor qilinganlar hisobga olinmaydi."""
        q = (select(m.SaleItem.product_id, func.sum(m.SaleItem.line_total),
                    func.sum(m.SaleItem.quantity * m.SaleItem.unit_cost), func.sum(m.SaleItem.quantity))
             .join(m.Sale, m.SaleItem.sale_id == m.Sale.id).where(*self._live()).group_by(m.SaleItem.product_id))
        if only is not None:
            q = q.where(m.SaleItem.product_id.in_(only))
        out = {}
        for pid, rev, cost, n in self.db.execute(q):
            rev, cost = _dec(rev), _dec(cost)
            out[pid] = (rev, cost, rev - cost, _dec(n))
        return out

    def product_profit(self) -> Reply:
        goods = {p.id: p for p in self._goods()}
        data = [(goods[pid], *v) for pid, v in self._profit_by_product(set(goods)).items() if pid in goods]
        if not data:
            return Reply(f"{self.p.label}{self._size_label()}: sotilgan mahsulot yo‘q, foyda hisoblanmadi.", "finance")
        data.sort(key=lambda x: -x[3])
        total = sum((x[3] for x in data), ZERO)
        return Reply(f"{self.p.label}{self._size_label()}: mahsulotlardan jami foyda {som(total)} "
                     f"(tushum − sotuv paytidagi tannarx, xarajatlar ayirilmagan). Eng foydalisi — {data[0][0].name}.",
                     "finance", [row(f"{i}. {p.name}", som(prof), f"tushum {som(rev)}, sotildi {qty_full(p, n)}")
                                 for i, (p, rev, cost, prof, n) in enumerate(data[:LIMIT], 1)])

    def stale_products(self) -> Reply:
        last = dict(self.db.execute(select(m.SaleItem.product_id, func.max(m.Sale.created_at))
                                    .join(m.Sale, m.SaleItem.sale_id == m.Sale.id)
                                    .where(m.Sale.status != "cancelled").group_by(m.SaleItem.product_id)).all())
        data = [p for p in self._goods() if _dec(p.stock) > 0]
        if not data:
            return Reply("Omborda mahsulot yo‘q.", "stock")
        far = datetime.combine(date(1900, 1, 1), time.min)
        data.sort(key=lambda p: last.get(p.id) or far)
        never = sum(1 for p in data if p.id not in last)

        def note(p):
            d = last.get(p.id)
            return f"oxirgi sotuv {day(d)} ({(self.today - d.date()).days} kun oldin)" if d else "hech sotilmagan"
        return Reply(f"Omborda bor {len(data)} xil mahsulotdan {never} tasi hech sotilmagan. "
                     "Eng uzoq vaqt sotilmaganlari:", "stock",
                     [row(p.name, qty_full(p, p.stock), note(p)) for p in data[:LIMIT]])

    def partial_payments(self) -> Reply:
        conds = [*self._live(), m.Sale.paid > 0, m.Sale.paid < m.Sale.total]
        sales = self.db.scalars(select(m.Sale).options(selectinload(m.Sale.customer), selectinload(m.Sale.items))
                                .where(*conds).order_by(m.Sale.id.desc())).all()
        if not sales:
            return Reply(f"{self.p.label}: qisman to‘langan chek yo‘q.", "debts")
        total = sum((s.total for s in sales), ZERO)
        paid = sum((s.paid for s in sales), ZERO)
        rows = [row("Cheklar", f"{len(sales)} ta", f"jami {som(total)}"), row("To‘langan qismi", som(paid)),
                row("Qolgan qarz", som(total - paid))] + self._sale_rows(sales[:LIMIT])
        return Reply(f"{self.p.label}: {len(sales)} ta chek qisman to‘langan — {som(paid)} to‘landi, "
                     f"{som(total - paid)} qarz qoldi.", "debts", rows)

    def overdue_debts(self) -> Reply:
        sales = self.db.scalars(select(m.Sale).options(selectinload(m.Sale.customer)).where(
            m.Sale.status != "cancelled", m.Sale.paid < m.Sale.total)).all()
        late, no_due, soon = [], 0, 0
        for s in sales:
            d = due_date(s.note)
            if d is None:
                no_due += 1
            elif d < self.today:
                late.append((s, d))
            elif (d - self.today).days <= 7:
                soon += 1
        late.sort(key=lambda x: x[1])
        total = sum((s.total - s.paid for s, _ in late), ZERO)
        rows = [row(f"Chek #{s.id} — {s.customer.name if s.customer else 'Nomsiz mijoz'}", som(s.total - s.paid),
                    f"muddati {day(d)}, {(self.today - d).days} kun o‘tdi"
                    + (f", {s.customer.phone}" if s.customer and s.customer.phone else ""))
                for s, d in late[:LIMIT]]
        rows += [row("Muddati 7 kun ichida", f"{soon} ta chek"),
                 row("Muddati belgilanmagan nasiyalar", f"{no_due} ta chek",
                     "muddat chekda «Nasiya muddati» sifatida yozilgan bo‘lsagina hisoblanadi")]
        if not late:
            return Reply("Muddati o‘tgan nasiya yo‘q.", "debts", rows)
        return Reply(f"{len(late)} ta chekning nasiya muddati o‘tgan, jami {som(total)}.", "debts", rows)

    PAY_NAMES = {"cash": "Naqd", "naqd": "Naqd", "card": "Karta", "karta": "Karta", "bank": "Bank",
                 "transfer": "Bank"}

    def payment_history(self, customer_id: int | None = None) -> Reply:
        conds = [*self.p.conds(m.Payment.created_at)]
        q = (select(m.Payment, m.Sale).join(m.Sale, m.Payment.sale_id == m.Sale.id)
             .options(selectinload(m.Sale.customer)).where(*conds))
        if customer_id is not None:
            q = q.where(m.Sale.customer_id == customer_id)
        rows_db = self.db.execute(q.order_by(m.Payment.created_at.desc(), m.Payment.id.desc())).all()
        if not rows_db:
            return Reply(f"{self.p.label}: to‘lov topilmadi.", "debts")
        total = sum((pay.amount for pay, _ in rows_db), ZERO)
        return Reply(f"{self.p.label}: {len(rows_db)} ta to‘lov, jami {som(total)}. Oxirgilari:", "debts",
                     [row(f"{day(pay.created_at)} — Chek #{s.id}", som(pay.amount),
                          f"{s.customer.name if s.customer else 'Nomsiz mijoz'}, "
                          f"{self.PAY_NAMES.get((pay.method or 'cash').lower(), pay.method)}")
                      for pay, s in rows_db[:LIMIT]])

    def _duplicate_groups(self) -> list[list]:
        """Telefoni (oxirgi 9 raqam) yoki ismi bir xil bo'lgan mijozlar guruhlari."""
        customers = self.db.scalars(select(m.Customer)).all()
        groups: dict[str, list] = defaultdict(list)
        for c in customers:
            if phone_key(c.phone):
                groups["t" + phone_key(c.phone)].append(c)
        by_name: dict[str, list] = defaultdict(list)
        for c in customers:
            if normalize(c.name):
                by_name[normalize(c.name)].append(c)
        out, seen = [], set()
        for g in list(groups.values()) + list(by_name.values()):
            key = frozenset(c.id for c in g)
            if len(g) > 1 and key not in seen:
                seen.add(key)
                out.append(g)
        return out

    def duplicate_customers(self) -> Reply:
        groups = self._duplicate_groups()
        if not groups:
            return Reply("Takroriy mijoz yozuvlari topilmadi (telefon va ism bo‘yicha tekshirildi).", "customers")
        debts = {d[0]: d[3] for d in self._debt_rows()}
        rows = [row(" / ".join(f"{c.name} (#{c.id})" for c in g), f"{len(g)} ta yozuv",
                    (f"telefon {g[0].phone}" if phone_key(g[0].phone) and len({phone_key(c.phone) for c in g}) == 1
                     else "ismi bir xil")
                    + (f", jami qarz {som(sum((debts.get(c.id, ZERO) for c in g), ZERO))}"
                       if any(c.id in debts for c in g) else ""))
                for g in groups[:LIMIT]]
        return Reply(f"{len(groups)} ta guruhda takroriy mijoz yozuvi bor. Ularning qarzi va xaridlari alohida "
                     "hisoblanmoqda — Mijozlar bo‘limida birlashtirish tavsiya etiladi.", "customers", rows)

    # --- odamlar
    def customer(self, ids: list[int]) -> Reply:
        if len(ids) > 1:
            debts = {d[0]: d[3] for d in self._debt_rows()}
            items = self.db.scalars(select(m.Customer).where(m.Customer.id.in_(ids)).order_by(m.Customer.name)).all()
            items.sort(key=lambda c: -debts.get(c.id, ZERO))
            return Reply(f"{len(items)} ta mijoz topildi. To‘liq ismini yozsangiz, batafsil aytaman.", "customers",
                         [row(c.name, "qarz " + som(debts[c.id]) if c.id in debts else "qarzi yo‘q", c.phone)
                          for c in items[:LIMIT]])
        c = self.db.get(m.Customer, ids[0])
        if self.has("tolov") and self.has("tarix", "royxat", "qachon"):
            res = self.payment_history(customer_id=c.id)
            res.text = f"{c.name}: " + res.text
            return res
        mine = [m.Sale.customer_id == c.id, *self._live()]
        bought = self._sum(m.Sale.total, *mine)
        debt = self._sum(m.Sale.total - m.Sale.paid, m.Sale.customer_id == c.id, m.Sale.status != "cancelled",
                         m.Sale.paid < m.Sale.total)
        n, _, last = self._list_sales(*mine)
        rows = [row("Telefon", c.phone or "yo‘q"), row(f"Xaridi ({self.p.label.lower()})", som(bought), f"{n} ta chek"),
                row("Hozirgi qarzi", som(debt))] + self._sale_rows(last[:5])
        text = f"{c.name}: qarzi {som(debt)}." if debt else f"{c.name}: qarzi yo‘q."
        return Reply(text, "debts" if debt else "customers", rows)

    def recent_customers(self) -> Reply:
        mt = re.search(r"\b(\d{1,3})\s*(ta)?\b", self.text)
        n = min(int(mt[1]), 50) if mt and int(mt[1]) > 0 else LIMIT
        items = self.db.scalars(select(m.Customer).order_by(m.Customer.created_at.desc(), m.Customer.id.desc())
                                .limit(n)).all()
        if not items:
            return Reply("Hali mijoz qo‘shilmagan.", "customers")
        debts = {d[0]: d[3] for d in self._debt_rows()}
        return Reply(f"Oxirgi qo‘shilgan {len(items)} ta mijoz:", "customers",
                     [row(c.name, "qarz " + som(debts[c.id]) if c.id in debts else "qarzi yo‘q",
                          f"{c.phone or 'telefon yo‘q'}, {day(c.created_at)}") for c in items])

    def customers(self) -> Reply:
        total = self.db.scalar(select(func.count(m.Customer.id))) or 0
        rows = [row("Jami mijozlar", f"{total} ta"), row("Qarzdorlar", f"{len(self._debt_rows())} ta")]
        if self.p.given:
            n = self.db.scalar(select(func.count(m.Customer.id)).where(*self.p.conds(m.Customer.created_at))) or 0
            rows.insert(1, row(f"Yangi ({self.p.label.lower()})", f"{n} ta"))
        return Reply(f"Dasturda {total} ta mijoz bor.", "customers", rows, suggestions=["Eng yaxshi mijozlar", "Qarzdorlar"])

    def top_customers(self) -> Reply:
        s = func.sum(m.Sale.total)
        data = self.db.execute(select(m.Customer.name, s, func.count(m.Sale.id)).join(
            m.Customer, m.Sale.customer_id == m.Customer.id).where(*self._live())
            .group_by(m.Customer.id, m.Customer.name).order_by(s.desc()).limit(LIMIT)).all()
        if not data:
            return Reply(f"{self.p.label}: mijozlarga savdo yo‘q.", "customers")
        return Reply(f"{self.p.label}: eng ko‘p xarid qilgan mijoz — {data[0][0]}, {som(data[0][1])}.", "customers",
                     [row(f"{i}. {d[0]}", som(d[1]), f"{d[2]} ta chek") for i, d in enumerate(data, 1)])

    ROLES = {"admin": "Admin", "boshliq": "Boshliq", "kassir": "Kassir", "ishchi": "Ishchi",
             "haydovchi": "Haydovchi", "ish_boshqaruvchi": "Ish boshqaruvchi", "studio": "Reklama Studio"}
    SALARY = {"monthly": "oyiga", "daily": "kuniga", "hourly": "soatiga", "trip": "reysiga"}

    def _staff_list(self) -> list:
        return self.db.scalars(select(m.User).where(m.User.is_archived.is_(False), m.User.is_active.is_(True),
                                                    m.User.role != "master").order_by(m.User.full_name)).all()

    def _cashier(self) -> dict:
        return {uid: (v, n) for uid, v, n in self.db.execute(
            select(m.Sale.cashier_id, func.sum(m.Sale.total), func.count(m.Sale.id)).where(*self._live())
            .group_by(m.Sale.cashier_id))}

    def staff(self) -> Reply:
        people, sold = self._staff_list(), self._cashier()
        if self.has("oylik", "maosh", "ish haq", "hisob") and not self.has("savdo", "sotuv", "sotgan"):
            total_base = sum((Decimal(u.salary or 0) for u in people), Decimal(0))
            paid_salary = self.db.scalar(
                select(func.coalesce(func.sum(m.Expense.amount), 0)).where(
                    m.Expense.type == "expense", m.Expense.category == "salary",
                    *([m.Expense.created_at >= self.p.start, m.Expense.created_at < self.p.end] if self.p.start else []),
                )
            ) or Decimal(0)
            rows_out = [
                row(u.full_name, som(u.salary) if u.salary else "Belgilanmagan",
                    f"{self.ROLES.get(u.role, u.role)} • {self.SALARY.get(u.salary_type, u.salary_type)}")
                for u in people
            ]
            rows_out.append(row("Jami belgilangan oylik", som(total_base), f"{len(people)} ta faol xodim"))
            if paid_salary > 0:
                rows_out.append(row(f"{self.p.label} to‘langan oylik", som(paid_salary)))
            return Reply(
                f"{len(people)} ta faol xodim bo‘yicha jami belgilangan oylik {som(total_base)}"
                + (f"; {self.p.label.lower()} to‘langan oylik {som(paid_salary)}." if paid_salary > 0 else "."),
                "users",
                rows_out,
                tool="get_employees",
            )
        if self.has("savdo", "sotuv", "sotgan", "sotdi", "sotuvchi", "kassir"):
            people = sorted((u for u in people if u.id in sold), key=lambda u: -sold[u.id][0])
            return Reply(f"{self.p.label}: xodimlar bo‘yicha savdo.", "users",
                         [row(u.full_name, som(sold[u.id][0]), f"{sold[u.id][1]} ta chek") for u in people[:LIMIT]])
        return Reply(f"Dasturda {len(people)} ta faol xodim bor.", "users",
                     [row(u.full_name, self.ROLES.get(u.role, u.role),
                          f"{self.SALARY.get(u.salary_type, '')} {som(u.salary)}".strip() if u.salary else None)
                      for u in people])

    def employee(self, ids: list[int]) -> Reply:
        users = [u for u in self._staff_list() if u.id in ids]
        if not users:
            return Reply("Bu xodim hozir faol emas.", "users")
        if len(users) > 1:
            return Reply(f"{len(users)} ta xodim topildi.", "users",
                         [row(u.full_name, self.ROLES.get(u.role, u.role)) for u in users[:LIMIT]])
        u = users[0]
        v, n = self._cashier().get(u.id, (ZERO, 0))
        days = self.db.scalar(select(func.count(m.Attendance.id)).where(
            m.Attendance.user_id == u.id, m.Attendance.status != "absent",
            *([m.Attendance.date >= self.p.start.isoformat(), m.Attendance.date <= self.p.end.isoformat()]
              if self.p.given else []))) or 0
        return Reply(f"{u.full_name} — {self.ROLES.get(u.role, u.role)}. {self.p.label}:", "users", [
            row("Maoshi", som(u.salary) if u.salary else "kiritilmagan", self.SALARY.get(u.salary_type)),
            row("Qilgan savdosi", som(v), f"{n} ta chek"), row("Ishga kelgan kunlari", f"{days} kun")])

    def attendance(self) -> Reply:
        d = self.p.start if self.p.given and self.p.start == self.p.end else self.today
        marks = {a.user_id: a for a in self.db.scalars(select(m.Attendance).where(m.Attendance.date == d.isoformat()))}
        names = {"present": "keldi", "late": "kech keldi", "absent": "kelmadi", "half_day": "yarim kun"}
        people = self._staff_list()
        came = sum(1 for u in people if u.id in marks and marks[u.id].status != "absent")
        return Reply(f"{day(d)}: {len(people)} ta xodimdan {came} tasi kelgan.", "users",
                     [row(u.full_name, names.get(marks[u.id].status, marks[u.id].status) if u.id in marks
                          else "belgilanmagan",
                          marks[u.id].check_in.strftime("%H:%M") if u.id in marks and marks[u.id].check_in else None)
                      for u in people])

    # --- yetkazish va ishlab chiqarish
    def deliveries(self) -> Reply:
        names = {"loading": "yuklanmoqda", "on_the_way": "yo‘lda", "delivered": "yetkazilgan",
                 "cancelled": "bekor qilingan"}
        conds = [m.Delivery.is_deleted.is_(False), *self.p.conds(m.Delivery.created_at)]
        counts = dict(self.db.execute(select(m.Delivery.status, func.count()).where(*conds)
                                      .group_by(m.Delivery.status)).all())
        if not counts:
            return Reply(f"{self.p.label}: yetkazish yo‘q.", "deliveries")
        rows = [row(names.get(k, k).capitalize(), f"{v} ta") for k, v in counts.items()]
        rows += [row(d.recipient_name, names.get(d.status, d.status), f"{d.driver_name}, {d.vehicle_number}")
                 for d in self.db.scalars(select(m.Delivery).where(
                     *conds, m.Delivery.status.in_(("loading", "on_the_way"))).order_by(m.Delivery.id.desc()).limit(LIMIT))]
        return Reply(f"{self.p.label}: {sum(counts.values())} ta yetkazish, hozir yo‘lda "
                     f"{counts.get('on_the_way', 0)} ta.", "deliveries", rows)

    def production(self) -> Reply:
        names = {"open": "bajarilmoqda", "pending_approval": "tasdiq kutmoqda", "done": "tayyor",
                 "rejected": "qaytarilgan"}
        conds = self.p.conds(m.ProductionTask.created_at)
        counts = dict(self.db.execute(select(m.ProductionTask.status, func.count()).where(*conds)
                                      .group_by(m.ProductionTask.status)).all())
        if not counts:
            return Reply(f"{self.p.label}: ishlab chiqarish topshirig‘i yo‘q.", "production")
        waste = self._sum(m.ProductionTask.waste_qty, *conds)
        return Reply(f"{self.p.label}: {sum(counts.values())} ta topshiriq, {counts.get('done', 0)} tasi tayyor.",
                     "production", [row(names.get(k, k).capitalize(), f"{v} ta") for k, v in counts.items()]
                     + [row("Chiqindi", qty(waste))])


# Har bir javobga qaysi vosita (function) ishlatilgani yoziladi: ai_tools.TOOLS bilan bir xil nomlar
_METHOD_TOOLS = {
    "summary": "get_finance_summary", "sales": "get_sales", "receipt": "get_receipt", "receipts": "get_receipts_list",
    "cash": "get_cash_in", "profit": "get_profit", "product_profit": "get_product_profit",
    "compare": "compare_periods", "by_month": "get_sales_by_month", "expenses": "get_expenses",
    "refunds": "get_refunds", "debts": "get_customer_debts", "overdue_debts": "get_overdue_debts",
    "partial_payments": "get_partial_payments", "payment_history": "get_payment_history",
    "supplier_debts": "get_supplier_debts", "purchases": "get_purchases", "stock": "get_warehouse_stock",
    "low_stock": "get_low_stock", "unsold": "get_unsold_products", "stale_products": "get_stale_products",
    "products": "get_products", "product": "get_product", "top_products": "get_top_products",
    "services": "get_services", "customer": "search_customer", "customers": "get_customers",
    "recent_customers": "get_recent_customers", "top_customers": "get_top_customers",
    "duplicate_customers": "find_duplicate_customers", "staff": "get_employees", "employee": "get_employee",
    "attendance": "get_attendance", "orders": "get_orders", "cancelled": "get_cancelled_sales",
    "deliveries": "get_deliveries", "production": "get_production_status", "currency": "get_currency_rate",
    "_about_program": "explain_program", "insights": "get_business_insights", "daily_report": "get_daily_report",
    "sales_change": "explain_sales_change", "focus_products": "get_focus_products",
    "debt_problems": "analyze_debts", "most_profitable": "get_most_profitable",
}


def _tag(fn, tool):
    def wrapper(self, *a, **kw):
        self._depth = getattr(self, "_depth", 0) + 1
        try:
            res = fn(self, *a, **kw)
        finally:
            self._depth -= 1
        if isinstance(res, Reply):
            if res.tool is None:
                res.tool = tool
            if self._depth == 0:
                self._last_call = (fn.__name__, a)  # suhbat konteksti uchun
        return res
    wrapper.__name__ = fn.__name__
    wrapper.__doc__ = fn.__doc__
    return wrapper


for _name, _tool in _METHOD_TOOLS.items():
    setattr(NamunaAI, _name, _tag(getattr(NamunaAI, _name), _tool))
