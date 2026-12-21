"""Namuna AI: avtonom biznes tahlili (4-bosqich).

Bazani FAQAT O'QIYDI. Hech qanday biznes qarori avtomatik bajarilmaydi: bu modul muammolarni topadi,
darajasini belgilaydi va tavsiya beradi. Amal (savdo, to'lov, xarid ...) faqat foydalanuvchi o'zi
qilganda yoki AI rejasini tasdiqlaganda bajariladi (ai_tools.execute).

Atamalar (hech qachon aralashtirilmaydi):
  * Savdo   — bekor qilinmagan cheklar summasi (sales.total), to'langan-to'lanmaganidan qat'i nazar.
  * Tushum  — kassaga haqiqatda kelgan pul: shu davrdagi to'lovlar − mijozga qaytarilgan pul.
  * Yalpi foyda — savdo − sotuv paytidagi tannarx.
  * Sof foyda   — yalpi foyda − xarajatlar.

Prognozlar (masalan «necha kunga yetadi») oxirgi 30 kunlik o'rtacha sotuvdan hisoblanadi va javobda
«taxminiy» deb ko'rsatiladi. Ma'lumot yetarli bo'lmasa xulosa chiqarilmaydi.
"""
from __future__ import annotations

from collections import defaultdict
from dataclasses import dataclass, field
from datetime import date, datetime, time, timedelta
from decimal import Decimal

from sqlalchemy import func, select
from sqlalchemy.orm import Session, selectinload

from .. import models as m
from .namuna_ai import (ZERO, NamunaAI, Period, Reply, _dec, day, due_date, qty, qty_full, row, size_text,
                        som)

SEVERITY_ORDER = {"critical": 0, "warning": 1, "info": 2}
SEVERITY_LABEL = {"critical": "Jiddiy", "warning": "Ogohlantirish", "info": "Ma’lumot"}

# Chegaralar (hammasi shu yerda, javoblarda ham aytiladi)
DEMAND_DAYS = 30          # o'rtacha sotuv shu kunlar bo'yicha
FORECAST_WARN_DAYS = 7    # qoldiq shu kundan kam yetsa — ogohlantirish
FORECAST_INFO_DAYS = 14
DEFAULT_MIN_STOCK = Decimal(15)
DROP_WARN = Decimal(20)   # savdo % ga kamaysa
DROP_CRIT = Decimal(40)
EXPENSE_WARN = Decimal(50)  # xarajat % ga oshsa
EXPENSE_CRIT = Decimal(100)
EXPENSE_MIN_DIFF = Decimal(100_000)  # kichik summalardagi foiz o'zgarishi e'tiborga olinmaydi
OVERDUE_CRIT_DAYS = 30
NO_DUE_OLD_DAYS = 60
DUP_SALE_SECONDS = 300
DUP_PAYMENT_SECONDS = 120
DUP_PURCHASE_SECONDS = 600
WASTE_WARN = Decimal(15)  # ishlab chiqarishda chiqindi % dan oshsa
PENDING_APPROVAL_DAYS = 2
OPEN_TASK_DAYS = 7
MONEY_TOL = Decimal(1)    # so'mni yaxlitlash farqi
QTY_TOL = Decimal("0.001")


@dataclass
class Finding:
    code: str
    severity: str  # critical | warning | info
    title: str
    detail: str
    recommendation: str
    section: str | None = None
    evidence: list[dict] = field(default_factory=list)
    key: str = ""  # bir xil muammo uchun bir xil kalit (ogohlantirish takrorlanmasin)

    def as_dict(self) -> dict:
        return {"code": self.code, "severity": self.severity, "severity_label": SEVERITY_LABEL[self.severity],
                "title": self.title, "detail": self.detail, "recommendation": self.recommendation,
                "section": self.section, "evidence": self.evidence, "key": self.key or self.code}


def _pct(new: Decimal, old: Decimal) -> Decimal | None:
    return (new - old) / old * 100 if old else None


def _pct_text(v: Decimal | None) -> str:
    return "—" if v is None else f"{v:+.0f}%"


def _start(d: date) -> datetime:
    return datetime.combine(d, time.min)


def _end(d: date) -> datetime:
    return datetime.combine(d, time.max)


def _cust(s: m.Sale) -> str:
    return s.customer.name if s.customer else "Nomsiz mijoz"


class Insights:
    def __init__(self, db: Session, now: datetime | None = None):
        self.db = db
        self.now = now or m.get_server_now()
        self.today = self.now.date()
        self.ai = NamunaAI(db, now=self.now)
        self.ai.p = Period(label="Dastur ishga tushganidan beri")
        self.ai.category, self.ai.size, self.ai.size_ids = None, None, None
        self._goods_cache: list | None = None
        self._demand_cache: dict | None = None

    # ------------------------------------------------------------ umumiy ma'lumotlar
    def goods(self) -> list[m.Product]:
        if self._goods_cache is None:
            self._goods_cache = [p for p in self.db.scalars(select(m.Product).where(
                m.Product.is_active.is_(True), m.Product.deleted_at.is_(None)).order_by(m.Product.name))
                if not self.ai._is_service(p.category, p.name)]
        return self._goods_cache

    def demand(self) -> dict[int, Decimal]:
        """Oxirgi 30 kunda sotilgan miqdor (bazaviy birlikda), bekor qilinganlarsiz."""
        if self._demand_cache is None:
            since = _start(self.today - timedelta(days=DEMAND_DAYS - 1))
            self._demand_cache = {pid: _dec(q) for pid, q in self.db.execute(
                select(m.SaleItem.product_id, func.sum(m.SaleItem.quantity))
                .join(m.Sale, m.SaleItem.sale_id == m.Sale.id)
                .where(m.Sale.status != "cancelled", m.Sale.created_at >= since)
                .group_by(m.SaleItem.product_id))}
        return self._demand_cache

    def _min_stock(self, p: m.Product) -> Decimal:
        return _dec(p.min_stock) if p.min_stock is not None else DEFAULT_MIN_STOCK

    def _can_produce(self, p: m.Product) -> bool:
        if p.raw_material_id:
            return True
        return bool(self.db.scalar(select(func.count(m.ProductionTask.id)).where(
            m.ProductionTask.product_id == p.id)))

    def _label(self, p: m.Product) -> str:
        s = size_text(p)
        return f"{p.name} ({s})" if s and s not in p.name.replace("x", "×") else p.name

    def stock_forecast(self, p: m.Product) -> tuple[Decimal, Decimal | None]:
        """(kunlik o'rtacha sotuv, necha kunga yetadi). Sotuv bo'lmasa — (0, None)."""
        sold = self.demand().get(p.id, ZERO)
        if sold <= 0:
            return ZERO, None
        avg = sold / DEMAND_DAYS
        return avg, max(_dec(p.stock), ZERO) / avg

    def restock_advice(self, p: m.Product) -> str:
        avg, _ = self.stock_forecast(p)
        need = avg * DEMAND_DAYS - max(_dec(p.stock), ZERO)
        how = "ishlab chiqarishni rejalashtirishni" if self._can_produce(p) else "yangi partiya xaridini"
        txt = f"{how} tavsiya qilaman"
        if need > 0:
            txt += f" (30 kunlik ehtiyoj uchun taxminan {qty_full(p, need)} kerak)"
        if p.raw_material_id:
            raw = self.db.get(m.Product, p.raw_material_id)
            if raw is not None:
                txt += f". Xomashyo «{raw.name}» qoldig‘i: {qty_full(raw, raw.stock)}"
        return txt + "."

    # ------------------------------------------------------------ 1. ombor
    def check_stock(self) -> list[Finding]:
        out, idle_empty = [], []
        for p in self.goods():
            stock = _dec(p.stock)
            avg, days = self.stock_forecast(p)
            label = self._label(p)
            pace = (f"oxirgi {DEMAND_DAYS} kunda kuniga o‘rtacha {qty(avg, p.unit)} sotilgan"
                    if avg > 0 else f"oxirgi {DEMAND_DAYS} kunda sotilmagan")
            if stock < 0:
                continue  # manfiy qoldiq hisob xatosi sifatida alohida ko'rsatiladi
            if stock == 0:
                if avg > 0:
                    out.append(Finding("stock_out", "critical", f"{label} tugadi",
                                       f"Omborda qolmadi; {pace}. Mijoz so‘rasa sotib bo‘lmaydi.",
                                       self.restock_advice(p).capitalize(), "stock",
                                       [row("Qoldiq", qty_full(p, 0)), row("Sotuv tezligi", pace)],
                                       key=f"stock_out:{p.id}"))
                else:
                    idle_empty.append(p)
                continue
            low = stock <= self._min_stock(p)
            if low or (days is not None and days <= FORECAST_INFO_DAYS):
                sev = "warning" if low or days <= FORECAST_WARN_DAYS else "info"
                when = f"taxminan {days:.0f} kunga yetadi" if days is not None else "sotuv yo‘q, prognoz qilinmadi"
                why = f"eng kam miqdor ({qty(self._min_stock(p), p.unit)}) dan past" if low else "tez sotilmoqda"
                out.append(Finding("stock_low", sev, f"{label} qoldig‘i kamaymoqda",
                                   f"Qoldiq {qty_full(p, stock)} — {why}; {pace}, {when} "
                                   f"(taxminiy, oxirgi {DEMAND_DAYS} kunlik o‘rtacha bo‘yicha).",
                                   self.restock_advice(p).capitalize(), "stock",
                                   [row("Qoldiq", qty_full(p, stock)),
                                    row("Eng kam miqdor", qty(self._min_stock(p), p.unit)),
                                    row("Sotuv tezligi", pace), row("Yetadi (taxminan)", when)],
                                   key=f"stock_low:{p.id}"))
        if idle_empty:
            out.append(Finding("stock_empty_idle", "info", f"{len(idle_empty)} xil mahsulot omborda yo‘q",
                               f"Ular oxirgi {DEMAND_DAYS} kunda sotilmagan, shuning uchun shoshilinch emas.",
                               "Kerak bo‘lsa ro‘yxatni ko‘rib chiqing: sotilmaydiganlarini faol emas qilish mumkin "
                               "(buni o‘zingiz qilasiz).", "stock",
                               [row(p.name, qty_full(p, 0)) for p in idle_empty[:10]], key="stock_empty_idle"))
        return out

    # ------------------------------------------------------------ 2. qarzlar
    def debt_sales(self) -> list[m.Sale]:
        return self.db.scalars(select(m.Sale).options(selectinload(m.Sale.customer)).where(
            m.Sale.status != "cancelled", m.Sale.paid < m.Sale.total).order_by(m.Sale.created_at)).all()

    def check_debts(self) -> list[Finding]:
        out = []
        by_cust: dict[object, list] = defaultdict(list)
        no_due_old = []
        for s in self.debt_sales():
            d = due_date(s.note)
            if d is not None and d < self.today:
                by_cust[s.customer_id or f"s{s.id}"].append((s, d))
            elif d is None and (self.today - s.created_at.date()).days > NO_DUE_OLD_DAYS:
                no_due_old.append(s)
        for _, items in sorted(by_cust.items(), key=lambda kv: -sum(s.total - s.paid for s, _ in kv[1])):
            s0 = items[0][0]
            left = sum((s.total - s.paid for s, _ in items), ZERO)
            late = max((self.today - d).days for _, d in items)
            phone = s0.customer.phone if s0.customer and s0.customer.phone else "telefon yozilmagan"
            out.append(Finding(
                "debt_overdue", "critical" if late > OVERDUE_CRIT_DAYS else "warning",
                f"{_cust(s0)}: nasiya muddati o‘tgan",
                f"{len(items)} ta chek, jami {som(left)}; eng ko‘p kechikish {late} kun.",
                f"Mijoz bilan bog‘laning ({phone}) va to‘lov sanasini kelishing. To‘lov kelsa uni kassada "
                f"yoki AI orqali tasdiqlab kiritasiz.", "debts",
                [row(f"Chek #{s.id}", som(s.total - s.paid), f"muddati {day(d)}, {(self.today - d).days} kun o‘tdi")
                 for s, d in items[:10]],
                key=f"debt_overdue:{s0.customer_id or s0.id}"))
        if no_due_old:
            left = sum((s.total - s.paid for s in no_due_old), ZERO)
            out.append(Finding(
                "debt_old_no_due", "warning", f"{len(no_due_old)} ta eski nasiyaning muddati yo‘q",
                f"{NO_DUE_OLD_DAYS} kundan oldin berilgan, muddati belgilanmagan nasiyalar: jami {som(left)}.",
                "Bu mijozlar bilan to‘lov sanasini kelishib, keyingi nasiyalarda muddatni kassada belgilang.",
                "debts", [row(f"Chek #{s.id} — {_cust(s)}", som(s.total - s.paid), f"{day(s.created_at)} dan beri")
                          for s in no_due_old[:10]], key="debt_old_no_due"))
        return out

    # ------------------------------------------------------------ 3. hisob-kitob xatolari
    def check_calculations(self) -> list[Finding]:
        out = []
        sales = self.db.scalars(select(m.Sale).options(selectinload(m.Sale.items), selectinload(m.Sale.payments),
                                                       selectinload(m.Sale.customer))
                                .where(m.Sale.status != "cancelled")).all()
        short, over, cache, cost = [], [], [], []
        for s in sales:
            lines = sum((_dec(i.line_total) for i in s.items), ZERO)
            if lines - _dec(s.total) > MONEY_TOL:
                short.append(row(f"Chek #{s.id}", f"chek {som(s.total)}", f"qatorlar yig‘indisi {som(lines)}"))
            if _dec(s.paid) - _dec(s.total) > MONEY_TOL:
                over.append(row(f"Chek #{s.id} — {_cust(s)}", f"to‘langan {som(s.paid)}", f"chek {som(s.total)}"))
            if s.status in ("completed", "order"):  # qaytarish bo'lmagan cheklarda paid = to'lovlar yig'indisi
                pays = sum((_dec(p.amount) for p in s.payments), ZERO)
                if abs(pays - _dec(s.paid)) > MONEY_TOL:
                    cache.append(row(f"Chek #{s.id}", f"chekda {som(s.paid)}", f"to‘lovlar yig‘indisi {som(pays)}"))
            exp_cost = sum((_dec(i.quantity) * _dec(i.unit_cost) for i in s.items), ZERO)
            if abs(exp_cost - _dec(s.total_cost)) > MONEY_TOL * max(1, len(s.items)):
                cost.append(row(f"Chek #{s.id}", f"tannarx {som(s.total_cost)}", f"qatorlardan {som(exp_cost)}"))
        if short:
            out.append(Finding("calc_total_short", "critical", f"{len(short)} ta chek summasi qatorlardan kam",
                               "Chek summasi undagi mahsulotlar summasidan kichik: savdo va qarz kam ko‘rinadi.",
                               "Bu cheklarni Savdolar bo‘limida ochib tekshiring; kerak bo‘lsa dasturchiga ayting.",
                               "sales", short[:10], key="calc_total_short"))
        if over:
            out.append(Finding("calc_overpaid", "warning", f"{len(over)} ta chekda to‘lov chek summasidan ko‘p",
                               "To‘langan pul chek summasidan oshib ketgan.",
                               "Ortiqcha pul mijozga qaytarilganmi — tekshiring.", "sales", over[:10],
                               key="calc_overpaid"))
        if cache:
            out.append(Finding("calc_paid_mismatch", "warning",
                               f"{len(cache)} ta chekda to‘langan summa to‘lovlar ro‘yxatiga mos emas",
                               "Chekdagi «to‘langan» va to‘lovlar yozuvlari yig‘indisi farq qiladi.",
                               "Chek tarixini tekshiring; farq qarz hisobiga ta’sir qiladi.", "sales", cache[:10],
                               key="calc_paid_mismatch"))
        if cost:
            out.append(Finding("calc_cost_mismatch", "info", f"{len(cost)} ta chekda tannarx qatorlarga mos emas",
                               "Chek tannarxi qatorlardagi tannarxlar yig‘indisidan farq qiladi; foyda biroz "
                               "noto‘g‘ri chiqishi mumkin.", "Tekshirib ko‘ring.", "sales", cost[:10],
                               key="calc_cost_mismatch"))
        neg = [p for p in self.goods() if _dec(p.stock) < 0]
        if neg:
            out.append(Finding("calc_negative_stock", "critical", f"{len(neg)} ta mahsulot qoldig‘i manfiy",
                               "Qoldiq 0 dan past bo‘lishi mumkin emas: kirim yozilmagan yoki ortiqcha chiqim bor.",
                               "Ombor bo‘limida shu mahsulotlarni sanab, tuzatish kiriting.", "stock",
                               [row(p.name, qty_full(p, p.stock)) for p in neg[:10]], key="calc_negative_stock"))
        # Tannarxdan arzon sotish va tannarxi 0 bo'lgan mahsulotlar (foydani buzadi)
        since = _start(self.today - timedelta(days=DEMAND_DAYS - 1))
        items = self.db.execute(
            select(m.SaleItem, m.Sale.id).join(m.Sale, m.SaleItem.sale_id == m.Sale.id)
            .where(m.Sale.status != "cancelled", m.Sale.created_at >= since, m.SaleItem.quantity > 0)).all()
        goods = {p.id: p for p in self.goods()}
        below, no_cost = [], {}
        for it, sid in items:
            if it.product_id not in goods:
                continue
            if _dec(it.unit_cost) <= 0:
                no_cost[it.product_id] = goods[it.product_id]
            elif _dec(it.unit_price) < _dec(it.unit_cost):
                below.append(row(f"Chek #{sid} — {it.product_name}", f"narx {som(it.unit_price)}",
                                 f"tannarx {som(it.unit_cost)}, zarar {som((_dec(it.unit_cost) - _dec(it.unit_price)) * _dec(it.quantity))}"))
        if below:
            out.append(Finding("calc_below_cost", "warning", f"Oxirgi {DEMAND_DAYS} kunda {len(below)} marta tannarxdan arzon sotilgan",
                               "Sotuv narxi tannarxdan past bo‘lgan qatorlar bor — bu zarar.",
                               "Narxlarni va chegirmalarni tekshiring.", "sales", below[:10], key="calc_below_cost"))
        if no_cost:
            out.append(Finding("calc_no_cost", "warning", f"{len(no_cost)} xil mahsulot tannarxsiz sotilgan",
                               "Tannarxi 0 bo‘lgani uchun bu sotuvlarning foydasi oshib ko‘rinadi.",
                               "Mahsulotlar bo‘limida tannarxni kiriting.", "products",
                               [row(p.name, "tannarx 0") for p in list(no_cost.values())[:10]], key="calc_no_cost"))
        return out

    # ------------------------------------------------------------ 4. takroriy amallar
    def check_duplicates(self) -> list[Finding]:
        out = []
        since = _start(self.today - timedelta(days=DEMAND_DAYS - 1))
        sales = self.db.scalars(select(m.Sale).options(selectinload(m.Sale.items), selectinload(m.Sale.customer))
                                .where(m.Sale.status != "cancelled", m.Sale.created_at >= since)
                                .order_by(m.Sale.created_at)).all()
        last: dict[tuple, m.Sale] = {}
        pairs = []
        for s in sales:
            sig = (s.customer_id, s.cashier_id, _dec(s.total),
                   tuple(sorted((i.product_id, _dec(i.quantity)) for i in s.items)))
            prev = last.get(sig)
            if prev and (s.created_at - prev.created_at).total_seconds() <= DUP_SALE_SECONDS:
                pairs.append((prev, s))
            last[sig] = s
        if pairs:
            out.append(Finding("dup_sales", "warning", f"{len(pairs)} ta chek takroriy bo‘lishi mumkin",
                               f"Bir xil mijoz, kassir, mahsulotlar va summa {DUP_SALE_SECONDS // 60} daqiqa ichida "
                               "ikki marta yozilgan.",
                               "Cheklarni ochib tekshiring. Takror bo‘lsa, ortiqchasini bekor qiling (AI orqali "
                               "bekor qilsangiz ham tasdig‘ingiz va sabab so‘raladi).", "sales",
                               [row(f"Chek #{a.id} va #{b.id} — {_cust(b)}", som(b.total),
                                    f"{a.created_at:%d.%m.%Y %H:%M} / {b.created_at:%H:%M}") for a, b in pairs[:10]],
                               key="dup_sales:" + ",".join(str(b.id) for _, b in pairs)))
        pays = self.db.scalars(select(m.Payment).where(m.Payment.created_at >= since)
                               .order_by(m.Payment.created_at)).all()
        lastp: dict[tuple, m.Payment] = {}
        ppairs = []
        for p in pays:
            sig = (p.sale_id, _dec(p.amount))
            prev = lastp.get(sig)
            if prev and (p.created_at - prev.created_at).total_seconds() <= DUP_PAYMENT_SECONDS:
                ppairs.append((prev, p))
            lastp[sig] = p
        if ppairs:
            out.append(Finding("dup_payments", "warning", f"{len(ppairs)} ta to‘lov ikki marta yozilgan bo‘lishi mumkin",
                               f"Bir chekka bir xil summa {DUP_PAYMENT_SECONDS // 60} daqiqa ichida ikki marta kiritilgan.",
                               "Kassadagi pul bilan solishtiring.", "debts",
                               [row(f"Chek #{b.sale_id}", som(b.amount), f"{a.created_at:%d.%m.%Y %H:%M} / {b.created_at:%H:%M}")
                                for a, b in ppairs[:10]],
                               key="dup_payments:" + ",".join(str(b.id) for _, b in ppairs)))
        purchases = self.db.scalars(select(m.StockMovement).options(selectinload(m.StockMovement.product)).where(
            m.StockMovement.kind == m.MV_PURCHASE, m.StockMovement.created_at >= since)
            .order_by(m.StockMovement.created_at)).all()
        lastm: dict[tuple, m.StockMovement] = {}
        mpairs = []
        for mv in purchases:
            sig = (mv.product_id, _dec(mv.qty_delta), _dec(mv.unit_cost), (mv.supplier or "").strip().lower())
            prev = lastm.get(sig)
            if prev and (mv.created_at - prev.created_at).total_seconds() <= DUP_PURCHASE_SECONDS:
                mpairs.append((prev, mv))
            lastm[sig] = mv
        if mpairs:
            out.append(Finding("dup_purchases", "warning", f"{len(mpairs)} ta xarid ikki marta yozilgan bo‘lishi mumkin",
                               f"Bir xil mahsulot, miqdor va narx {DUP_PURCHASE_SECONDS // 60} daqiqa ichida ikki marta kirim qilingan.",
                               "Xaridlar bo‘limida tekshiring: takror bo‘lsa qoldiq ortiqcha ko‘rinadi.", "purchases",
                               [row(b.product.name if b.product else f"#{b.product_id}", qty_full(b.product, b.qty_delta)
                                    if b.product else qty(b.qty_delta), f"{a.created_at:%d.%m.%Y %H:%M} / {b.created_at:%H:%M}")
                                for a, b in mpairs[:10]],
                               key="dup_purchases:" + ",".join(str(b.id) for _, b in mpairs)))
        groups = self.ai._duplicate_groups()
        if groups:
            out.append(Finding("dup_customers", "info", f"{len(groups)} guruh takroriy mijoz yozuvi",
                               "Bir xil telefon yoki ism bilan bir necha mijoz yozilgan: qarz va tarix bo‘linib ketadi.",
                               "Mijozlar bo‘limida birlashtiring yoki ismini aniqlashtiring.", "customers",
                               [row(", ".join(c.name for c in g[:3]), f"{len(g)} ta yozuv") for g in groups[:10]],
                               key="dup_customers"))
        return out

    # ------------------------------------------------------------ 5. qoldiq nomuvofiqligi
    def check_stock_ledger(self) -> list[Finding]:
        sums = {pid: _dec(v) for pid, v in self.db.execute(
            select(m.StockMovement.product_id, func.sum(m.StockMovement.qty_delta)).group_by(m.StockMovement.product_id))}
        bad = [(p, sums.get(p.id, ZERO)) for p in self.goods()
               if p.stock is not None and abs(_dec(p.stock) - sums.get(p.id, ZERO)) > QTY_TOL]
        if not bad:
            return []
        return [Finding("stock_mismatch", "warning", f"{len(bad)} ta mahsulot qoldig‘i harakatlar tarixiga mos emas",
                        "Mahsulotdagi qoldiq kirim-chiqimlar yig‘indisidan farq qiladi.",
                        "Shu mahsulotlarni omborda sanab, farqni Ombor bo‘limida «tuzatish» bilan yozing.", "stock",
                        [row(p.name, f"qoldiq {qty(p.stock, p.unit)}", f"harakatlar bo‘yicha {qty(v, p.unit)}")
                         for p, v in bad[:10]], key="stock_mismatch")]

    # ------------------------------------------------------------ 6. savdo dinamikasi
    def _revenue(self, a: date, b: date) -> tuple[Decimal, int]:
        conds = [m.Sale.status != "cancelled", m.Sale.created_at >= _start(a), m.Sale.created_at <= _end(b)]
        rev = _dec(self.db.scalar(select(func.coalesce(func.sum(m.Sale.total), 0)).where(*conds)))
        return rev, self.db.scalar(select(func.count(m.Sale.id)).where(*conds)) or 0

    def check_sales_trend(self) -> list[Finding]:
        out = []
        windows = [("week", "Oxirgi 7 kun", self.today - timedelta(days=6), self.today,
                    self.today - timedelta(days=13), self.today - timedelta(days=7), 3)]
        if self.today.day >= 7:
            first = self.today.replace(day=1)
            pe = first - timedelta(days=1)
            windows.append(("month", f"Shu oyning {self.today.day} kuni", first, self.today, pe.replace(day=1),
                            pe.replace(day=min(self.today.day, pe.day)), 5))
        for code, label, a, b, pa, pb, min_count in windows:
            cur, n = self._revenue(a, b)
            prev, pn = self._revenue(pa, pb)
            if pn < min_count or prev <= 0:
                continue  # oldingi davrda ma'lumot kam — xulosa chiqarilmaydi
            ch = _pct(cur, prev)
            if ch is None or ch > -DROP_WARN:
                continue
            out.append(Finding(
                f"sales_drop_{code}", "critical" if ch <= -DROP_CRIT else "warning", f"Savdo kamaydi ({label.lower()})",
                f"{label}: {som(cur)} ({n} ta chek); oldingi shunday davr ({day(pa)} – {day(pb)}): {som(prev)} "
                f"({pn} ta chek). O‘zgarish {_pct_text(ch)}.",
                "Sababini ko‘rish uchun «Nega savdo kamaydi?» deb so‘rang: qaysi mahsulot va mijozlarda "
                "kamayganini ko‘rsataman.", "finance",
                [row(label, som(cur), f"{n} ta chek"), row("Oldingi davr", som(prev), f"{pn} ta chek"),
                 row("O‘zgarish", _pct_text(ch))], key=f"sales_drop_{code}:{a.isoformat()}"))
        return out

    # ------------------------------------------------------------ 7. xarajatlar
    def _expenses_by_cat(self, a: date, b: date) -> dict[str, Decimal]:
        return {c: _dec(v) for c, v in self.db.execute(
            select(m.Expense.category, func.sum(m.Expense.amount)).where(
                m.Expense.type == "expense", m.Expense.created_at >= _start(a), m.Expense.created_at <= _end(b))
            .group_by(m.Expense.category))}

    def check_expenses(self) -> list[Finding]:
        a, b = self.today - timedelta(days=29), self.today
        pa, pb = self.today - timedelta(days=59), self.today - timedelta(days=30)
        cur, prev = self._expenses_by_cat(a, b), self._expenses_by_cat(pa, pb)
        if not prev:
            return []  # oldingi 30 kunda xarajat yozilmagan — solishtirib bo'lmaydi
        names = NamunaAI.EXPENSE_NAMES if hasattr(NamunaAI, "EXPENSE_NAMES") else {}
        out = []
        rows_all = []
        for cat in sorted(set(cur) | set(prev), key=lambda c: -(cur.get(c, ZERO) - prev.get(c, ZERO))):
            c, o = cur.get(cat, ZERO), prev.get(cat, ZERO)
            ch = _pct(c, o)
            if o > 0 and c - o >= EXPENSE_MIN_DIFF and ch is not None and ch >= EXPENSE_WARN:
                rows_all.append((cat, c, o, ch))
        for cat, c, o, ch in rows_all:
            nm = names.get(cat, cat)
            out.append(Finding("expense_spike", "critical" if ch >= EXPENSE_CRIT else "warning",
                               f"«{nm}» xarajati keskin oshdi",
                               f"Oxirgi 30 kun: {som(c)}; oldingi 30 kun: {som(o)} ({_pct_text(ch)}).",
                               "Bu xarajat yozuvlarini Moliya bo‘limida ko‘rib chiqing: bir martalikmi yoki doimiymi.",
                               "finance", [row("Oxirgi 30 kun", som(c)), row("Oldingi 30 kun", som(o)),
                                           row("O‘zgarish", _pct_text(ch))], key=f"expense_spike:{cat}:{a.isoformat()}"))
        tc, tp = sum(cur.values(), ZERO), sum(prev.values(), ZERO)
        ch = _pct(tc, tp)
        if ch is not None and ch >= EXPENSE_WARN and tc - tp >= EXPENSE_MIN_DIFF and not out:
            out.append(Finding("expense_spike_total", "warning", "Umumiy xarajatlar keskin oshdi",
                               f"Oxirgi 30 kun: {som(tc)}; oldingi 30 kun: {som(tp)} ({_pct_text(ch)}).",
                               "Xarajatlarni turlari bo‘yicha ko‘rib chiqing.", "finance", key=f"expense_total:{a.isoformat()}"))
        return out

    # ------------------------------------------------------------ 8. ishlab chiqarish
    def check_production(self) -> list[Finding]:
        out = []
        tasks = self.db.scalars(select(m.ProductionTask).options(selectinload(m.ProductionTask.product))
                                .where(m.ProductionTask.status.in_(("open", "pending_approval")))).all()
        waiting = [t for t in tasks if t.status == "pending_approval"
                   and (self.now - t.created_at).days >= PENDING_APPROVAL_DAYS]
        stuck = [t for t in tasks if t.status == "open" and (self.now - t.created_at).days >= OPEN_TASK_DAYS]
        if waiting:
            out.append(Finding("prod_waiting", "warning", f"{len(waiting)} ta ishlab chiqarish natijasi tasdiq kutmoqda",
                               f"{PENDING_APPROVAL_DAYS} kundan ko‘p tasdiqlanmagan: tayyor mahsulot omborga kirmagan.",
                               "Ishlab chiqarish bo‘limida tekshirib tasdiqlang yoki qaytaring.", "production",
                               [row(f"#{t.id} {t.product.name if t.product else ''}", qty(t.produced_qty),
                                    f"{day(t.created_at)} dan") for t in waiting[:10]], key="prod_waiting"))
        if stuck:
            out.append(Finding("prod_stuck", "info", f"{len(stuck)} ta topshiriq {OPEN_TASK_DAYS} kundan beri ochiq",
                               "Bajarilmagan yoki natijasi kiritilmagan topshiriqlar.",
                               "Ishchilardan holatini so‘rang.", "production",
                               [row(f"#{t.id} {t.product.name if t.product else ''}", qty(t.planned_qty),
                                    f"{day(t.created_at)} dan") for t in stuck[:10]], key="prod_stuck"))
        since = _start(self.today - timedelta(days=DEMAND_DAYS - 1))
        prod, waste = (_dec(v) for v in self.db.execute(
            select(func.coalesce(func.sum(m.ProductionTask.produced_qty), 0),
                   func.coalesce(func.sum(m.ProductionTask.waste_qty), 0))
            .where(m.ProductionTask.status == "done", m.ProductionTask.created_at >= since)).one())
        if prod + waste > 0:
            ratio = waste / (prod + waste) * 100
            if ratio > WASTE_WARN:
                out.append(Finding("prod_waste", "warning", f"Ishlab chiqarishda chiqindi ko‘p: {ratio:.0f}%",
                                   f"Oxirgi {DEMAND_DAYS} kun: tayyor {qty(prod)}, chiqindi {qty(waste)}.",
                                   "Qaysi topshiriqlarda chiqindi ko‘pligini ko‘rib, sababini aniqlang.", "production",
                                   key=f"prod_waste:{self.today.isoformat()}"))
        return out

    # ------------------------------------------------------------ hammasi
    def findings(self) -> list[Finding]:
        out: list[Finding] = []
        for check in (self.check_stock, self.check_debts, self.check_calculations, self.check_duplicates,
                      self.check_stock_ledger, self.check_sales_trend, self.check_expenses, self.check_production):
            out += check()
        out.sort(key=lambda f: SEVERITY_ORDER[f.severity])
        return out

    def report(self) -> dict:
        fs = self.findings()
        counts = {k: sum(1 for f in fs if f.severity == k) for k in SEVERITY_ORDER}
        return {"generated_at": self.now.isoformat(timespec="seconds"), "counts": counts,
                "findings": [f.as_dict() for f in fs],
                "note": "AI faqat tahlil qiladi va tavsiya beradi; hech qanday amalni o‘zi bajarmaydi."}

    def insights_reply(self) -> Reply:
        fs = self.findings()
        if not fs:
            return Reply("Hozir jiddiy muammo topilmadi: ombor, qarzlar, hisob-kitob, takroriy yozuvlar, savdo "
                         "dinamikasi, xarajatlar va ishlab chiqarish tekshirildi.", "dashboard")
        c = {k: sum(1 for f in fs if f.severity == k) for k in SEVERITY_ORDER}
        rows = []
        for f in fs[:12]:
            rows.append(row(f"[{SEVERITY_LABEL[f.severity]}] {f.title}", "", f"{f.detail} Tavsiya: {f.recommendation}"))
        more = f" Birinchi 12 tasi ko‘rsatildi." if len(fs) > 12 else ""
        return Reply(f"{len(fs)} ta masala topildi: {c['critical']} ta jiddiy, {c['warning']} ta ogohlantirish, "
                     f"{c['info']} ta ma’lumot.{more} Men faqat tavsiya beraman — qarorni siz qabul qilasiz.",
                     fs[0].section, rows,
                     suggestions=["Kunlik hisobot", "Qarzdorlik bo‘yicha qanday muammolar bor?",
                                  "Qaysi mahsulotga ko‘proq e’tibor berishimiz kerak?"])

    # ------------------------------------------------------------ kunlik hisobot
    def daily_report(self, d: date | None = None) -> dict:
        d = d or self.today
        t = self.ai._totals(Period(d, d, day(d)))
        gross = t["revenue"] - t["cogs"]
        new_customers = self.db.scalar(select(func.count(m.Customer.id)).where(
            m.Customer.created_at >= _start(d), m.Customer.created_at <= _end(d))) or 0
        debts = self.debt_sales()
        debt_total = sum((s.total - s.paid for s in debts), ZERO)
        overdue = [s for s in debts if (dd := due_date(s.note)) is not None and dd < d]
        goods = self.goods()
        out_n = sum(1 for p in goods if _dec(p.stock) <= 0 and self.demand().get(p.id, ZERO) > 0)
        low_n = sum(1 for p in goods if 0 < _dec(p.stock) <= self._min_stock(p))
        stock_cost = sum((_dec(p.stock) * _dec(p.cost_price) for p in goods if _dec(p.stock) > 0), ZERO)
        done = self.db.scalars(select(m.ProductionTask).options(selectinload(m.ProductionTask.product)).where(
            m.ProductionTask.status == "done",
            func.coalesce(m.ProductionTask.approved_at, m.ProductionTask.created_at) >= _start(d),
            func.coalesce(m.ProductionTask.approved_at, m.ProductionTask.created_at) <= _end(d))).all()
        by_unit: dict[str, Decimal] = defaultdict(lambda: ZERO)
        for task in done:
            by_unit[(task.product.unit if task.product else "?")] += _dec(task.produced_qty)
        waste = sum((_dec(task.waste_qty) for task in done), ZERO)
        pending = self.db.scalar(select(func.count(m.ProductionTask.id)).where(
            m.ProductionTask.status == "pending_approval")) or 0
        sections = [
            ("Savdo", [row("Savdo", som(t["revenue"]), f"{t['count']} ta chek"),
                       row("Shundan to‘langan", som(t["paid_sales"])),
                       row("Nasiyaga qolgan", som(t["debt"]), f"{t['debt_count']} ta chek" if t["debt_count"] else None)]),
            ("Tushum (kassaga kelgan pul)", [
                row("Shu kungi cheklardan", som(t["cash"] + t["refunds"] - t["old_collected"])),
                row("Eski qarzlardan undirildi", som(t["old_collected"])),
                row("Mijozlarga qaytarilgan", "− " + som(t["refunds"])),
                row("Jami tushum", som(t["cash"]))]),
            ("Xarajat va foyda", [
                row("Tannarx", som(t["cogs"])), row("Yalpi foyda", som(gross), "savdo − tannarx"),
                row("Xarajatlar", som(t["expenses"])), row("Sof foyda", som(t["net"]), "yalpi foyda − xarajatlar")]),
            ("Mijozlar va qarzlar", [
                row("Yangi mijozlar", f"{new_customers} ta"),
                row("Umumiy qarzdorlik (hozir)", som(debt_total), f"{len(debts)} ta chek"),
                row("Muddati o‘tgan nasiyalar", f"{len(overdue)} ta chek",
                    som(sum((s.total - s.paid for s in overdue), ZERO)))]),
            ("Ombor", [row("Tugagan (sotilayotgan) mahsulotlar", f"{out_n} ta"),
                       row("Eng kam miqdordan past", f"{low_n} ta"),
                       row("Ombor qiymati (tannarxda)", som(stock_cost))]),
            ("Ishlab chiqarish", [row("Tayyor bo‘lgan topshiriqlar", f"{len(done)} ta")]
             + [row(f"Ishlab chiqarildi ({u})", qty(v, u)) for u, v in by_unit.items()]
             + [row("Chiqindi", qty(waste)), row("Tasdiq kutayotganlar", f"{pending} ta")]),
        ]
        method = [
            "Savdo — shu kuni yozilgan, bekor qilinmagan cheklar summasi (to‘langan-to‘lanmaganidan qat’i nazar).",
            "Tushum — shu kuni kassaga kelgan barcha to‘lovlar (eski qarzlar uchun ham) minus mijozga qaytarilgan pul. "
            "Tushum foyda emas.",
            "Yalpi foyda — savdo minus sotuv paytidagi tannarx.",
            "Sof foyda — yalpi foyda minus shu kungi xarajatlar. Nasiyaga sotilgan tovar foydasi ham shu yerda: "
            "pul hali kelmagan bo‘lsa ham.",
            "Ombor va qarz ko‘rsatkichlari — hisobot olingan paytdagi holat.",
        ]
        text = (f"{day(d)}: savdo {som(t['revenue'])} ({t['count']} ta chek), tushum {som(t['cash'])}, "
                f"xarajat {som(t['expenses'])}, sof foyda {som(t['net'])}.")
        return {"date": d.isoformat(), "text": text,
                "sections": [{"title": s, "rows": r} for s, r in sections], "methodology": method,
                "figures": {k: str(v) for k, v in t.items()} | {"gross_profit": str(gross),
                                                              "new_customers": new_customers,
                                                              "debt_total": str(debt_total)}}

    def daily_reply(self, d: date | None = None) -> Reply:
        rep = self.daily_report(d)
        rows = []
        for s in rep["sections"]:
            rows.append(row(s["title"].upper(), ""))
            rows += s["rows"]
        rows.append(row("QANDAY HISOBLANDI", ""))
        rows += [row("•", "", txt) for txt in rep["methodology"]]
        return Reply(rep["text"], "finance", rows,
                     suggestions=["Muammolar bormi?", "Kechagi hisobot", "Nega savdo kamaydi?"])

    # ------------------------------------------------------------ chuqur javoblar
    def _sales_by(self, a: date, b: date) -> tuple[dict, dict]:
        conds = [m.Sale.status != "cancelled", m.Sale.created_at >= _start(a), m.Sale.created_at <= _end(b)]
        prods = {pid: (name, _dec(v)) for pid, name, v in self.db.execute(
            select(m.SaleItem.product_id, func.max(m.SaleItem.product_name), func.sum(m.SaleItem.line_total))
            .join(m.Sale, m.SaleItem.sale_id == m.Sale.id).where(*conds).group_by(m.SaleItem.product_id))}
        custs = {cid: (name or "Nomsiz mijoz", _dec(v)) for cid, name, v in self.db.execute(
            select(m.Sale.customer_id, func.max(m.Customer.name), func.sum(m.Sale.total))
            .outerjoin(m.Customer, m.Sale.customer_id == m.Customer.id).where(*conds).group_by(m.Sale.customer_id))}
        return prods, custs

    def why_sales_changed(self, period: Period | None = None) -> Reply:
        if period is not None and period.given and period.label in ("Shu hafta", "Oxirgi 7 kun", "O‘tgan hafta"):
            a, b = self.today - timedelta(days=6), self.today
            pa, pb = a - timedelta(days=7), a - timedelta(days=1)
            label, plabel = "Oxirgi 7 kun", "oldingi 7 kun"
        else:
            a, b = self.today.replace(day=1), self.today
            pe = a - timedelta(days=1)
            pa, pb = pe.replace(day=1), pe.replace(day=min(self.today.day, pe.day))
            label, plabel = f"Shu oyning {self.today.day} kuni", f"o‘tgan oyning shu {self.today.day} kuni"
        cur, n = self._revenue(a, b)
        prev, pn = self._revenue(pa, pb)
        if pn == 0 or prev <= 0:
            return Reply(f"Solishtirish uchun ma’lumot yetarli emas: {plabel} ({day(pa)} – {day(pb)}) savdo yozilmagan. "
                         f"{label}: {som(cur)} ({n} ta chek).", "finance")
        ch = _pct(cur, prev)
        avg, pavg = (cur / n if n else ZERO), prev / pn
        rows = [row(label, som(cur), f"{n} ta chek, o‘rtacha chek {som(avg)}"),
                row(plabel.capitalize(), som(prev), f"{pn} ta chek, o‘rtacha chek {som(pavg)}"),
                row("O‘zgarish", _pct_text(ch), f"{som(cur - prev)}")]
        if cur >= prev:
            return Reply(f"Savdo kamaymagan: {label.lower()} {som(cur)}, {plabel} {som(prev)} ({_pct_text(ch)}).",
                         "finance", rows)
        # Farq: cheklar soni va o'rtacha chek
        count_eff = (n - pn) * pavg
        avg_eff = (avg - pavg) * n
        rows.append(row("Cheklar soni ta’siri", som(count_eff), f"{n - pn:+d} ta chek × o‘tgan o‘rtacha chek"))
        rows.append(row("O‘rtacha chek ta’siri", som(avg_eff), "o‘rtacha chek farqi × hozirgi cheklar soni"))
        pc, cc = self._sales_by(a, b)
        pp, pcu = self._sales_by(pa, pb)
        pdiff = sorted(((pp.get(k, (None, ZERO))[0] or pc.get(k, ("?",))[0], pc.get(k, (None, ZERO))[1] - pp.get(k, (None, ZERO))[1])
                        for k in set(pc) | set(pp)), key=lambda x: x[1])
        cdiff = sorted(((pcu.get(k, (None, ZERO))[0] or cc.get(k, ("?",))[0], cc.get(k, (None, ZERO))[1] - pcu.get(k, (None, ZERO))[1])
                        for k in set(cc) | set(pcu)), key=lambda x: x[1])
        rows.append(row("ENG KO‘P KAMAYGAN MAHSULOTLAR", ""))
        rows += [row(nm, som(v)) for nm, v in pdiff[:5] if v < 0]
        rows.append(row("XARIDI KAMAYGAN MIJOZLAR", ""))
        rows += [row(nm, som(v)) for nm, v in cdiff[:5] if v < 0]
        main = "cheklar soni kamaygani" if abs(count_eff) >= abs(avg_eff) else "o‘rtacha chek kichiklashgani"
        top = next((nm for nm, v in pdiff if v < 0), None)
        txt = (f"{label} savdo {som(cur)}, {plabel} {som(prev)} edi ({_pct_text(ch)}). Raqamlar bo‘yicha asosiy "
               f"farq — {main}" + (f"; eng ko‘p kamaygani «{top}»" if top else "") + ". "
               "Eslatma: dastur faqat o‘zidagi yozuvlarni ko‘radi — mavsum, narxlar, raqobat kabi tashqi "
               "sabablarni bilmaydi, ularni siz baholaysiz.")
        return Reply(txt, "finance", rows, suggestions=["Qaysi mahsulotga ko‘proq e’tibor berishimiz kerak?"])

    def focus_products(self) -> Reply:
        goods = self.goods()
        gmap = {p.id: p for p in goods}
        rows, n = [], 0
        urgent = []
        for p in goods:
            avg, days = self.stock_forecast(p)
            if avg > 0 and (days is None or days <= FORECAST_INFO_DAYS):
                urgent.append((days or ZERO, p, avg))
        urgent.sort(key=lambda x: x[0])
        if urgent:
            rows.append(row("TEZ SOTILYAPTI, QOLDIG‘I OZ", ""))
            for days, p, avg in urgent[:5]:
                rows.append(row(self._label(p), qty_full(p, p.stock),
                                f"kuniga ≈ {qty(avg, p.unit)} sotiladi, ≈ {days:.0f} kunga yetadi (taxminiy). "
                                + self.restock_advice(p)))
            n += len(urgent)
        prof = self.ai._profit_by_product(set(gmap)) if gmap else {}
        since90 = self.today - timedelta(days=89)
        self.ai.p = Period(since90, self.today, "Oxirgi 90 kun")
        prof90 = self.ai._profit_by_product(set(gmap)) if gmap else {}
        self.ai.p = Period(label="Dastur ishga tushganidan beri")
        best = sorted(((gmap[k], v) for k, v in prof90.items() if k in gmap and v[0] > 0 and v[1] > 0),
                      key=lambda x: -x[1][2])[:5]
        if best:
            rows.append(row("ENG KO‘P FOYDA KELTIRAYOTGANLAR (oxirgi 90 kun)", ""))
            for p, (rev, cost, pr, q) in best:
                rows.append(row(self._label(p), som(pr), f"marja {pr / rev * 100:.0f}%, sotildi {qty_full(p, q)}"
                                + ("; qoldig‘i kam" if _dec(p.stock) <= self._min_stock(p) else "")))
        last = dict(self.db.execute(select(m.SaleItem.product_id, func.max(m.Sale.created_at))
                                    .join(m.Sale, m.SaleItem.sale_id == m.Sale.id)
                                    .where(m.Sale.status != "cancelled").group_by(m.SaleItem.product_id)).all())
        frozen = []
        for p in goods:
            if _dec(p.stock) <= 0:
                continue
            ls = last.get(p.id)
            if ls is None or (self.today - ls.date()).days > 60:
                frozen.append((_dec(p.stock) * _dec(p.cost_price), p, ls))
        frozen.sort(key=lambda x: -x[0])
        if frozen:
            rows.append(row("PULI OMBORDA TURIB QOLGAN (60 kundan beri sotilmagan)", ""))
            for v, p, ls in frozen[:5]:
                rows.append(row(self._label(p), som(v), f"{qty_full(p, p.stock)}, oxirgi sotuv {day(ls) if ls else 'yo‘q'}"))
        no_cost = [p for p in goods if _dec(p.cost_price) <= 0 and p.id in prof]
        if no_cost:
            rows.append(row("DIQQAT", "", f"{len(no_cost)} xil sotilgan mahsulotning tannarxi 0 — ularning foydasi "
                                            "ishonchsiz: " + ", ".join(p.name for p in no_cost[:5])))
        if not rows:
            return Reply("Tavsiya berish uchun ma’lumot yetarli emas: so‘nggi sotuvlar va qoldiqlar topilmadi.", "products")
        parts = []
        if urgent:
            parts.append(f"{len(urgent)} ta tez sotilayotgan mahsulotning qoldig‘i 2 haftaga ham yetmasligi mumkin")
        if best:
            parts.append(f"eng ko‘p foyda keltirayotgani — {best[0][0].name}")
        if frozen:
            parts.append(f"{len(frozen)} xil mahsulotda {som(sum((x[0] for x in frozen), ZERO))} pul turib qolgan")
        return Reply("Ma’lumotlarga ko‘ra: " + "; ".join(parts) + ". Qaror sizda — men faqat raqamlarni ko‘rsataman.",
                     "products", rows, suggestions=["Qaysi mahsulotlar foydaliroq?", "Qaysi tovar kam qoldi?"])

    def debt_problems(self) -> Reply:
        debts = self.debt_sales()
        if not debts:
            return Reply("Hozir qarzdorlik yo‘q.", "debts")
        total = sum((s.total - s.paid for s in debts), ZERO)
        buckets = [("0–30 kun", 0, 30), ("31–60 kun", 31, 60), ("61–90 kun", 61, 90), ("90 kundan ko‘p", 91, 10 ** 6)]
        rows = [row("Jami qarz", som(total), f"{len(debts)} ta chek")]
        rows.append(row("QARZ YOSHI (chek sanasidan)", ""))
        for label, lo, hi in buckets:
            part = [s for s in debts if lo <= (self.today - s.created_at.date()).days <= hi]
            if part:
                v = sum((s.total - s.paid for s in part), ZERO)
                rows.append(row(label, som(v), f"{len(part)} ta chek, {v / total * 100:.0f}%"))
        overdue = [(s, d) for s in debts if (d := due_date(s.note)) is not None and d < self.today]
        no_due = [s for s in debts if due_date(s.note) is None]
        rows.append(row("Muddati o‘tgan", som(sum((s.total - s.paid for s, _ in overdue), ZERO)), f"{len(overdue)} ta chek"))
        rows.append(row("Muddati belgilanmagan", som(sum((s.total - s.paid for s in no_due), ZERO)), f"{len(no_due)} ta chek"))
        by: dict[object, list] = defaultdict(lambda: [None, ZERO])
        for s in debts:
            e = by[s.customer_id]
            e[0] = s.customer
            e[1] += s.total - s.paid
        top = sorted(by.values(), key=lambda x: -x[1])[:3]
        share = sum((v for _, v in top), ZERO) / total * 100
        rows.append(row("ENG KATTA 3 QARZDOR", "", f"jami qarzning {share:.0f}%"))
        rows += [row(c.name if c else "Nomsiz mijoz", som(v), (c.phone if c and c.phone else "telefon yozilmagan"))
                 for c, v in top]
        no_phone = [s for s in debts if not (s.customer and s.customer.phone)]
        problems = []
        if overdue:
            problems.append(f"{len({s.customer_id for s, _ in overdue})} ta mijozning to‘lov muddati o‘tgan")
        if no_due:
            problems.append(f"{len(no_due)} ta nasiyaga muddat belgilanmagan")
        if no_phone:
            problems.append(f"{len(no_phone)} ta qarzli chekda mijoz telefoni yo‘q")
            rows.append(row("Telefonsiz qarzlar", som(sum((s.total - s.paid for s in no_phone), ZERO)), f"{len(no_phone)} ta chek"))
        if share >= 50 and len(by) > 3:
            problems.append(f"qarzning {share:.0f}% i 3 ta mijozda")
        dup = self.ai._duplicate_groups()
        ids = {s.customer_id for s in debts}
        dup_debtors = [g for g in dup if ids & {c.id for c in g}]
        if dup_debtors:
            problems.append(f"{len(dup_debtors)} qarzdor bir necha marta yozilgan (qarzi bo‘linib ketgan)")
        old = sum(1 for s in debts if (self.today - s.created_at.date()).days > 90)
        if old:
            problems.append(f"{old} ta qarz 90 kundan eski")
        txt = f"Jami qarz {som(total)}. " + ("Muammolar: " + "; ".join(problems) + "." if problems
                                             else "Jiddiy muammo ko‘rinmadi.")
        if overdue:
            txt += " Tavsiya: muddati o‘tganlar bilan bog‘lanib, to‘lov sanasini kelishing."
        return Reply(txt, "debts", rows, suggestions=["Muddati o‘tgan qarzlar", "Takroriy mijozlar"])

    def most_profitable(self, period: Period | None = None) -> Reply:
        goods = {p.id: p for p in self.goods()}
        if period is not None:
            self.ai.p = period
        label = self.ai.p.label
        data = [(goods[k], *v) for k, v in self.ai._profit_by_product(set(goods)).items() if k in goods]
        self.ai.p = Period(label="Dastur ishga tushganidan beri")
        if not data:
            return Reply(f"{label}: sotuv yo‘q, foyda hisoblanmadi.", "finance")
        reliable = [x for x in data if x[2] > 0]
        unreliable = [x for x in data if x[2] <= 0]
        if not reliable:
            return Reply("Sotilgan mahsulotlarning tannarxi kiritilmagan — foydani ishonchli hisoblab bo‘lmaydi.",
                         "finance", [row(p.name, "tannarx 0") for p, *_ in unreliable[:10]])
        by_profit = sorted(reliable, key=lambda x: -x[3])
        rows = [row("FOYDA SUMMASI BO‘YICHA", "")]
        rows += [row(f"{i}. {self.ai_label(p)}", som(pr), f"marja {pr / rev * 100:.0f}%, tushum {som(rev)}")
                 for i, (p, rev, cost, pr, q) in enumerate(by_profit[:7], 1)]
        by_margin = sorted((x for x in reliable if x[1] > 0), key=lambda x: -(x[3] / x[1]))
        rows.append(row("MARJA BO‘YICHA (har 100 so‘m savdodan foyda)", ""))
        rows += [row(self.ai_label(p), f"{pr / rev * 100:.0f}%", f"foyda {som(pr)}") for p, rev, cost, pr, q in by_margin[:5]]
        losers = [x for x in reliable if x[3] < 0]
        if losers:
            rows.append(row("ZARARGA SOTILGANLAR", ""))
            rows += [row(self.ai_label(p), som(pr)) for p, rev, cost, pr, q in losers[:5]]
        if unreliable:
            rows.append(row("DIQQAT", "", f"{len(unreliable)} xil mahsulot tannarxsiz sotilgan, ular hisobga "
                                            "olinmadi: " + ", ".join(p.name for p, *_ in unreliable[:5])))
        p0, rev0, _, pr0, _ = by_profit[0]
        pm = by_margin[0]
        return Reply(f"{label}: eng ko‘p foyda keltirgan — {p0.name} ({som(pr0)}, marja {pr0 / rev0 * 100:.0f}%); "
                     f"marjasi eng yuqori — {pm[0].name} ({pm[3] / pm[1] * 100:.0f}%). Foyda = savdo − sotuv "
                     f"paytidagi tannarx (xarajatlar ayirilmagan).", "finance", rows)

    def ai_label(self, p: m.Product) -> str:
        return self._label(p)
