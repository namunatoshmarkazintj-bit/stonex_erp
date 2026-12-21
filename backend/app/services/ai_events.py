"""Namuna AI proaktiv ogohlantirishlari (4-bosqich).

Faqat BILDIRISHNOMA yozadi (notifications, kind="ai_alert") — hech qanday biznes amalini bajarmaydi.
Bu xabarlarni faqat rahbariyat (master, admin, boshliq) ko'radi: routers/notifications._hidden_kinds.

  * after_sale  — savdo saqlanayotganda: yangi nasiya; qoldiq eng kam miqdordan pastga tushdi yoki tugadi.
  * daily_scan  — kuniga bir marta (birinchi so'rovda): ai_insights topgan jiddiy muammolar va qisqa xulosa.
Bir xil muammo bo'yicha xabar qayta yozilmaydi (kalitlar app_settings da saqlanadi).
"""
from __future__ import annotations

import json
import logging
from datetime import datetime
from decimal import Decimal

from sqlalchemy.orm import Session

from .. import models as m

log = logging.getLogger(__name__)

NOTIF_AI = m.NOTIF_AI
SCAN_KEY = "ai_scan_date"
SEEN_KEY = "ai_alert_keys"
MAX_SEEN = 500


def _som(v) -> str:
    return f"{int(round(Decimal(v or 0))):,}".replace(",", " ") + " so‘m"


def _qty(v, unit) -> str:
    s = f"{Decimal(v or 0):,.2f}".replace(",", " ").rstrip("0").rstrip(".")
    return f"{s} {unit or ''}".strip()


def _seen(db: Session) -> list[str]:
    s = db.get(m.AppSetting, SEEN_KEY)
    try:
        return json.loads(s.value) if s else []
    except ValueError:
        return []


def _remember(db: Session, keys: list[str]) -> None:
    s = db.get(m.AppSetting, SEEN_KEY)
    value = json.dumps(keys[-MAX_SEEN:])
    if s is None:
        db.add(m.AppSetting(key=SEEN_KEY, value=value))
    else:
        s.value = value


def _notify(db: Session, title: str, message: str) -> None:
    db.add(m.Notification(title=title[:128], message=message, kind=NOTIF_AI))


def after_sale(db: Session, sale: m.Sale, lines: list, is_order: bool) -> None:
    """create_sale ichida, commit dan oldin chaqiriladi. Xato bo'lsa savdoga ta'sir qilmaydi."""
    try:
        from .ai_panel import alerts_on
        if not alerts_on(db):
            return
        _after_sale(db, sale, lines, is_order)  # faqat db.add: flush/commit create_sale ning o'zida
    except Exception:  # noqa: BLE001 — ogohlantirish savdoni hech qachon to'xtatmasin
        log.exception("AI ogohlantirishi yozilmadi (chek #%s)", getattr(sale, "id", "?"))


def _after_sale(db: Session, sale: m.Sale, lines: list, is_order: bool) -> None:
    from .namuna_ai import due_date
    from .sales import is_service_product

    if is_order:
        return  # buyurtma ombordan chiqmaydi va qarz hisoblanmaydi (avans)
    total, paid = Decimal(sale.total or 0), Decimal(sale.paid or 0)
    if paid < total:
        who = sale.customer.name if sale.customer else "Nomsiz mijoz"
        due = due_date(sale.note)
        _notify(db, "Namuna AI: yangi nasiya",
                f"{who}: Chek #{sale.id}, {_som(total - paid)} nasiyaga qoldi "
                f"(chek {_som(total)}, to‘langan {_som(paid)}). "
                + (f"To‘lov muddati {due:%d.%m.%Y}." if due else
                   "To‘lov muddati belgilanmagan — mijoz bilan sanani kelishish tavsiya qilinadi."))
    seen = set()
    for product, q, *_ in lines:
        if product.id in seen or is_service_product(product):
            continue
        seen.add(product.id)
        sold = sum((Decimal(x[1]) for x in lines if x[0].id == product.id), Decimal(0))
        new = Decimal(product.stock or 0)  # add_sale_movements qoldiqni allaqachon kamaytirgan
        old = new + sold
        limit = Decimal(product.min_stock) if product.min_stock is not None else Decimal(15)
        if new <= 0 < old:
            _notify(db, f"Namuna AI: {product.name} tugadi",
                    f"Chek #{sale.id} dan keyin «{product.name}» omborda qolmadi ({_qty(new, product.unit)}). "
                    "Qayta ishlab chiqarish yoki xaridni rejalashtirish tavsiya qilinadi.")
        elif 0 < new <= limit < old:
            _notify(db, f"Namuna AI: {product.name} kam qoldi",
                    f"«{product.name}» qoldig‘i {_qty(new, product.unit)} — eng kam miqdor "
                    f"({_qty(limit, product.unit)}) dan pastga tushdi (Chek #{sale.id}). "
                    "Qayta ishlab chiqarish yoki xaridni rejalashtirish tavsiya qilinadi.")


def daily_scan(db: Session, now: datetime | None = None, force: bool = False) -> int:
    """Kuniga bir marta: jiddiy muammolar va qisqa xulosa bildirishnomaga yoziladi. Yozilgan xabarlar sonini qaytaradi."""
    from .ai_insights import Insights

    now = now or m.get_server_now()
    today = now.date().isoformat()
    mark = db.get(m.AppSetting, SCAN_KEY)
    if mark is not None and mark.value == today and not force:
        return 0
    from .ai_panel import alerts_on
    if not alerts_on(db):
        return 0
    # Avval belgi qo'yiladi: bir vaqtda kelgan ikkinchi so'rov tekshiruvni takrorlamaydi
    if mark is None:
        db.add(m.AppSetting(key=SCAN_KEY, value=today))
    else:
        mark.value = today
    db.commit()
    try:
        findings = Insights(db, now=now).findings()
        seen = _seen(db)
        written = 0
        for f in findings:
            if f.severity != "critical" or f.key in seen:
                continue
            _notify(db, f"Namuna AI: {f.title}", f"{f.detail} Tavsiya: {f.recommendation}")
            seen.append(f.key)
            written += 1
        crit = sum(1 for f in findings if f.severity == "critical")
        warn = sum(1 for f in findings if f.severity == "warning")
        if crit or warn:
            _notify(db, "Namuna AI: kunlik tekshiruv",
                    f"{crit} ta jiddiy va {warn} ta ogohlantirish topildi. Batafsil: Namuna AI'da "
                    "«Muammolar bormi?» deb so‘rang.")
            written += 1
        _remember(db, seen)
        db.commit()
        return written
    except Exception:  # noqa: BLE001
        db.rollback()
        log.exception("Namuna AI kunlik tekshiruvi bajarilmadi")
        return 0
