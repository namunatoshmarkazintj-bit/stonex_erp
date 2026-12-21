"""Ma'no bo'yicha qidiruv (semantic search) — tashqi xizmatsiz.

Har bir niyat (intent) uchun bitta asosiy savol va uning turli aytilishlari (parafrazalar) bor. Savol
so'z bo'laklari (harf 3-gramlari) va so'z o'zaklari bo'yicha TF-IDF vektorga aylantiriladi va eng yaqin
parafraza kosinus o'xshashligi bilan topiladi. Shunday qilib «Omborda nima kam?», «Qaysi mahsulot
tugayapti?», «Qayta olib kelish kerak bo'lgan mahsulotlar» — bitta niyat: kam qolgan tovarlar.

Natija faqat yo'naltirish uchun: javob baribir asosiy savolning o'z vositasi bilan, bazadan hisoblanadi.
Admin tasdiqlagan iboralar (ai_learned_phrases) ham bankka qo'shiladi.
"""
from __future__ import annotations

import math
from collections import Counter
from dataclasses import dataclass

from .namuna_ai import expand_abbrev, normalize

# (asosiy savol, vosita, parafrazalar)
INTENTS: list[tuple[str, str, list[str]]] = [
    ("Qaysi tovar kam qoldi?", "get_low_stock", [
        "omborda nima kam", "qaysi mahsulot tugayapti", "qayta olib kelish kerak bolgan mahsulotlar qaysilar",
        "nimani zakaz qilish kerak", "qaysi tovarlar tugab qolyapti", "zaxirasi oz qolgan mahsulotlar",
        "yetmay qolayotgan tovarlar", "nimani sotib olishimiz kerak", "qaysi tovar tugash arafasida",
        "buyurtma berish kerak bolgan tovarlar", "qaysi mollar tugadi", "nima qolmadi omborda",
        "qayta keltirish kerak bolgan tovar", "kamayib ketgan mahsulotlar"]),
    ("Bugungi savdo qancha?", "get_sales", [
        "bugun qancha sotdik", "bugun nechpullik savdo boldi", "bugungi oborot", "bugun qancha savdo qildik",
        "bugun nechta chek boldi", "bugun qancha mol sotildi"]),
    ("Kim eng ko'p qarzdor?", "get_customer_debts", [
        "kimlar pul berishi kerak", "kim bizga qarz", "pulini bermaganlar", "tolamagan mijozlar",
        "kimdan pul olishimiz kerak", "undirilmagan pullar", "qarzini bermagan klientlar", "kimda pulimiz bor"]),
    ("Muddati o'tgan qarzlar", "get_overdue_debts", [
        "vaqtida tolamaganlar", "kechikkan tolovlar", "tolov vaqti otib ketganlar", "muddatida bermaganlar"]),
    ("Bugungi tushum", "get_cash_in", [
        "kassaga qancha pul tushdi", "bugun qolimizga qancha pul keldi", "bugun qancha pul yigildi",
        "kassada qancha pul bor", "bugun qancha pul kirdi"]),
    ("Shu oydagi foyda", "get_profit", [
        "shu oy qancha foyda qildik", "bu oy qancha ishladik", "sof daromadimiz qancha", "bu oy qancha topdik",
        "bu oy foydamiz qancha"]),
    ("Eng ko'p sotilgan mahsulotlar", "get_top_products", [
        "nima yaxshi sotilyapti", "eng xaridorgir tovar", "qaysi tovar kop ketyapti", "ommabop mahsulotlar",
        "eng kop ketadigan mol", "talab yuqori tovarlar"]),
    ("Uzoq vaqtdan beri sotilmagan mahsulotlar", "get_stale_products", [
        "turib qolgan tovarlar", "ketmayotgan mahsulotlar", "omborda yotib qolgan tovarlar", "harakatsiz tovar",
        "sotilmay yotgan mollar", "chang bosib yotgan tovar"]),
    ("Xarajatlar", "get_expenses", [
        "nimaga pul sarfladik", "qayerga pul ketdi", "chiqimlarimiz qancha", "qancha pul sarfladik"]),
    ("Ombordagi mahsulotlar qiymati", "get_warehouse_stock", [
        "omborda qancha pullik tovar bor", "ombordagi mol qiymati", "ombor necha pul turadi",
        "skladdagi tovar summasi"]),
    ("Eng yaxshi mijozlar", "get_top_customers", [
        "eng kop xarid qilgan mijozlar", "doimiy mijozlarimiz", "eng katta xaridorlar", "eng yaxshi klientlar"]),
    ("Muammolar bormi?", "get_business_insights", [
        "nimaga etibor berishim kerak", "biznesda nima xavfli", "qanday kamchiliklar bor", "nima yomon ketyapti",
        "qayerda xato bor", "nimadan ehtiyot bolish kerak"]),
    ("Kunlik hisobot", "get_daily_report", [
        "bugungi kun yakuni", "kun natijalari", "bugun qanday otdi", "bugungi kunning natijasi"]),
    ("Qaysi mahsulotlar foydaliroq?", "get_most_profitable", [
        "qaysi tovardan kop foyda", "qaysi mahsulot kop pul keltiradi", "eng daromadli tovar",
        "qaysi moldan kop yutamiz"]),
    ("Buyurtmalar", "get_orders", [
        "kutilayotgan zakazlar", "hali berilmagan buyurtmalar", "ochiq zakazlar"]),
    ("Xodimlar", "get_employees", [
        "ishchilarim kimlar", "kimlar ishlaydi", "hodimlar royxati", "bizda nechta ishchi bor"]),
    ("Bugungi davomat", "get_attendance", [
        "bugun kim ishga keldi", "bugun kim kelmadi", "ishga kelganlar"]),
    ("Ishlab chiqarish holati", "get_production_status", [
        "sexda nima gap", "kesish ishlari qanday ketyapti", "sexdagi topshiriqlar"]),
    ("Ta'minotchiga qarzimiz", "get_supplier_debts", [
        "biz kimga qarzmiz", "yetkazib beruvchilarga qancha tolashimiz kerak", "postavshiklarga qarzimiz"]),
    ("Qaytarilgan pullar", "get_refunds", [
        "mijozlarga qaytargan pulimiz", "vozvrat qilingan pullar", "qaytarib berilgan pul"]),
]

EXACT = 0.85   # deyarli so'zma-so'z parafraza — qoidadan ustun
STRONG = 0.55  # qoida bilan topilgan «umumiy» javobni almashtirish uchun
WEAK = 0.38    # qoidalar hech narsa topmaganda
MARGIN = 0.04  # eng yaqin ikki niyat bir-biriga juda yaqin bo'lsa — ishonchsiz


# Ma'no bermaydigan umumiy so'zlar (savol so'zlari, fe'l yordamchilari): o'xshashlikka qo'shilmaydi
STOP = {"qanday", "qancha", "qanaqa", "nima", "nimaga", "nimani", "nimalar", "qaysi", "qaysilar", "bor", "yoq",
        "kerak", "bilan", "uchun", "yoki", "ham", "shu", "menga", "bizga", "korsat", "korsatib", "chiqar",
        "chiqarib", "ayt", "aytib", "qil", "qilib", "ber", "bering", "edi", "ekan", "royxat", "royxati",
        "royxatini", "iltimos", "endi", "hozir", "qani", "kim", "kimlar", "nechta", "necha", "boldi", "bolgan",
        "gap", "gaplar", "holat", "holati", "boladi"}


def _content(text: str) -> set[str]:
    return {w[:5] for w in expand_abbrev(normalize(text)).split() if len(w) > 2 and w not in STOP}


def _features(text: str) -> Counter:
    t = expand_abbrev(normalize(text))
    f: Counter = Counter()
    for w in t.split():
        if len(w) <= 2 or w in STOP:
            continue
        f["w:" + w[:5]] += 2
        p = f"^{w}$"
        for i in range(len(p) - 2):
            f[p[i:i + 3]] += 1
    return f


@dataclass
class Match:
    canonical: str
    tool: str
    score: float
    second: float
    example: str
    shared: int = 0  # mos kelgan mazmunli so'z o'zaklari
    coverage: float = 0.0  # savoldagi mazmunli so'zlarning qanchasi mos keldi

    @property
    def confident(self) -> bool:
        return self.shared >= 1 and self.score - self.second >= MARGIN


class SemanticIndex:
    def __init__(self, extra: list[tuple[str, str, list[str]]] | None = None):
        self.docs: list[tuple[str, str, str, Counter]] = []
        for canonical, tool, paras in INTENTS + (extra or []):
            for p in [canonical] + paras:
                self.docs.append((canonical, tool, p, _features(p)))
        df: Counter = Counter()
        for *_, f in self.docs:
            df.update(set(f))
        n = len(self.docs)
        self.idf = {k: math.log((n + 1) / (v + 1)) + 1 for k, v in df.items()}
        self.vecs = [self._vec(f) for *_, f in self.docs]

    def _vec(self, f: Counter) -> dict:
        v = {k: c * self.idf.get(k, math.log(len(self.docs) + 1) + 1) for k, c in f.items()}
        norm = math.sqrt(sum(x * x for x in v.values())) or 1.0
        return {k: x / norm for k, x in v.items()}

    def match(self, text: str) -> Match | None:
        q = self._vec(_features(text))
        if not q:
            return None
        best: dict[str, tuple[float, str, str]] = {}
        for (canonical, tool, example, _), v in zip(self.docs, self.vecs):
            s = sum(x * v.get(k, 0.0) for k, x in q.items())
            if s > best.get(canonical, (0.0,))[0]:
                best[canonical] = (s, tool, example)
        ranked = sorted(best.items(), key=lambda kv: -kv[1][0])
        if not ranked:
            return None
        (canonical, (score, tool, example)) = ranked[0]
        second = ranked[1][1][0] if len(ranked) > 1 else 0.0
        q_words = _content(text)
        shared = len(q_words & _content(example)) + sum(
            1 for a in q_words for b in _content(example) if a != b and min(len(a), len(b)) >= 4
            and (a.startswith(b[:4]) or b.startswith(a[:4])))
        coverage = min(1.0, shared / len(q_words)) if q_words else 0.0
        return Match(canonical, tool, round(score, 3), round(second, 3), example, shared, round(coverage, 2))

    def scores(self, text: str) -> dict[str, float]:
        """Har bir niyatga yaqinlik (ma'no «izi»)."""
        q = self._vec(_features(text))
        out: dict[str, float] = {}
        for (canonical, _, _, _), v in zip(self.docs, self.vecs):
            sc = sum(x * v.get(k, 0.0) for k, x in q.items())
            out[canonical] = max(out.get(canonical, 0.0), sc)
        return out


_default: SemanticIndex | None = None


def index(db=None) -> SemanticIndex:
    """Asosiy bank (+ admin tasdiqlagan iboralar). Iboralar o'zgarsa qayta quriladi."""
    global _default
    extra = []
    if db is not None:
        try:
            from sqlalchemy import select

            from .. import models as m
            for ph in db.scalars(select(m.AiLearnedPhrase).where(m.AiLearnedPhrase.status == "approved")):
                extra.append((ph.meaning, "", [ph.phrase]))
        except Exception:  # noqa: BLE001
            db.rollback()
    if extra:
        return SemanticIndex(extra)
    if _default is None:
        _default = SemanticIndex()
    return _default


def similar(a: str, b: str) -> float:
    """Ikki savol ma'nosi qanchalik yaqin (0..1): so'zlari boshqa bo'lsa ham bir xil niyatga yaqin bo'lsa —
    yaqin («Omborda nima kam?» ≈ «Qaysi mahsulot tugayapti?»)."""
    idx = index()
    sa, sb = idx.scores(a), idx.scores(b)
    dot = sum(sa[k] * sb.get(k, 0.0) for k in sa)
    na = math.sqrt(sum(x * x for x in sa.values())) or 1.0
    nb = math.sqrt(sum(x * x for x in sb.values())) or 1.0
    return dot / (na * nb)

