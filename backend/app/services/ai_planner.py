"""O'zgartiradigan buyruqlarni rejaga aylantirish (savdo, to'lov, mijozni tahrirlash, chekni bekor qilish).

Bu yerda HECH NARSA bajarilmaydi: faqat tekshiriladi va `ai_actions` ga «pending» reja yoziladi.
Bajarish — foydalanuvchi tasdiqlagach `ai_tools.execute` orqali.
"""
from __future__ import annotations

import re
from datetime import date
from decimal import Decimal

from sqlalchemy import select

from .. import models as m
from . import ai_tools as tools

SELL_RE = re.compile(r"\b(sot|soting|sotgin|sotib ber|sotib bering|sotilsin|savdo qil|savdo qiling|chek yoz|"
                     r"chek yarat|chek och|chek qil)\b")
CANCEL_RE = re.compile(r"\bbekor qil(ing|gin|insin)?\b(?!ingan)")
PAY_RE = re.compile(r"\btolov\w*\b.*\b(qabul|kirit|yoz|qosh|qil)|qarzini toladi|qarzidan toladi|"
                    r"\btoladi\b|qarzini tolab|\btolov qabul")
UPDATE_RE = re.compile(r"\b(ozgartir|ozgartiring|almashtir|yangila|yangilang|tuzat)\w*")
ADD_PROD_RE = re.compile(r"\b(?:yangi\s+(?:mahsulot|tovar)|(?:mahsulot|tovar)\s+(?:qosh|yarat|kirit)\w*)\b")


def plan(ai) -> object | None:
    """NamunaAI dan chaqiriladi. Amal buyrug'i bo'lmasa None (oddiy savol sifatida davom etadi)."""
    if ai.user is None:
        return None
    t = ai.text
    if CANCEL_RE.search(t) and re.search(r"(#|chek)", ai.raw.lower()):
        return _cancel(ai)
    if UPDATE_RE.search(t) and (ai.has("telefon", "raqam", "nomer") or "ismini" in t or "familiya" in t):
        return _update_customer(ai)
    if ADD_PROD_RE.search(t):
        return _add_product(ai)
    if UPDATE_RE.search(t) and ai.has("narx", "tannarx", "mahsulot", "tovar", "nomini"):
        return _update_product(ai)
    if PAY_RE.search(t) and not ai.has("tarix", "royxat"):
        return _payment(ai)
    if SELL_RE.search(t):
        return _sale(ai)
    return None


def _ask(text: str, tool: str):
    from .namuna_ai import Reply
    return Reply(text, tool=tool, clarify=True)


def _deny(ai, tool: tools.Tool):
    from .namuna_ai import Reply
    if not tools.user_can(ai.user, tool):
        return Reply(f"Sizning rolingizga «{tool.title}» amali ruxsat etilmagan.", tool=tool.name)
    return None


def _make(ai, tool_name: str, params: dict, summary: str, rows: list, text: str):
    from .namuna_ai import Reply
    a = tools.create_action(ai.db, ai.user, tool_name, params, summary, ai.raw)
    out = tools.action_out(a)
    return Reply(text, rows=rows, tool=tool_name, action=out)


def _receipt_id(ai) -> int | None:
    mt = (re.search(r"[#№]\s*(\d{1,8})", ai.raw) or re.search(r"\bchek\w*\s*(?:raqami\s*)?(\d{1,8})\b", ai.text)
          or re.search(r"\b(\d{1,8})\s*(?:raqamli|sonli|-)?\s*chek", ai.text))
    return int(mt[1]) if mt else None


def _customer(ai) -> tuple[list[int], str]:
    hits, ids = ai._match(ai.db.execute(select(m.Customer.id, m.Customer.name)).all())
    return (ids if hits else []), ""


# ---------------------------------------------------------------- savdo
def _sale(ai):
    from .namuna_ai import box_m2_of, qty, qty_full, row, som
    tool = tools.TOOLS["create_sale"]
    denied = _deny(ai, tool)
    if denied:
        return denied
    # mahsulot: nom bo'yicha, o'lcham bilan toraytirish
    ai.category = None
    ai.size, ai.size_ids = ai._size()
    prods = ai.db.execute(select(m.Product.id, m.Product.name).where(
        m.Product.is_active.is_(True), m.Product.deleted_at.is_(None))).all()
    hits, ids = ai._match(prods)
    cand = set(ids) if hits else set()
    if ai.size_ids is not None:
        cand = (cand & ai.size_ids) if cand else set(ai.size_ids)
    if not cand:
        return _ask("Qaysi mahsulotni sotamiz? Nomini yoki o‘lchamini yozing, masalan: «Krea 044 dan 10 kv sot».",
                    tool.name)
    items = ai.db.scalars(select(m.Product).where(m.Product.id.in_(cand)).order_by(m.Product.name)).all()
    items = [p for p in items if not ai._is_service(p.category, p.name)] or items
    if len(items) > 1:
        names = ", ".join(p.name for p in items[:6])
        return _ask(f"{len(items)} ta mahsulot mos keldi: {names}. Qaysi birini sotamiz? Nomini aniq yozing.",
                    tool.name)
    p = items[0]
    # miqdor (o'lcham va pul summasini chalkashtirmaslik uchun ularni olib tashlab)
    raw = ai.raw.lower()
    raw = re.sub(r"\d{2,3}(?:[.,]\d)?\s*[x×*]\s*\d{2,3}(?:[.,]\d)?", " ", raw)
    q = tools.parse_qty(raw)
    if q is None:
        return _ask(f"«{p.name}» dan qancha sotamiz? Masalan: 10 kv, 3 pachka yoki 5 dona.", tool.name)
    amount_q, unit_word = q
    base_unit = (p.unit or "").lower()
    if base_unit in ("m2", "m²"):
        if unit_word == "m2":
            unit, base_qty = "base", amount_q
        elif unit_word == "pachka":
            box = box_m2_of(p)
            if box <= 0:
                return _ask(f"«{p.name}» uchun pachka o‘lchami kiritilmagan. Miqdorni m2 da yozing.", tool.name)
            unit, base_qty = "pachka", amount_q * box
        else:
            if not p.dona_m2 or Decimal(str(p.dona_m2)) <= 0:
                return _ask(f"«{p.name}» dona bilan sotilmaydi (dona o‘lchami yo‘q). Miqdorni m2 da yozing.",
                            tool.name)
            unit, base_qty = "dona", amount_q * Decimal(str(p.dona_m2))
    else:
        if unit_word != "dona" and base_unit == "dona":
            return _ask(f"«{p.name}» dona bilan sotiladi. Necha dona?", tool.name)
        unit, base_qty = "base", amount_q
    base_qty = base_qty.quantize(Decimal("0.001"))
    stock = Decimal(str(p.stock or 0))
    if not ai._is_service(p.category, p.name) and base_qty > stock:
        return _ask(f"Omborda yetarli emas: «{p.name}» dan {qty_full(p, stock)} bor, siz {qty_full(p, base_qty)} "
                    "so‘radingiz. Miqdorni kamaytiring.", tool.name)
    total = (base_qty * Decimal(str(p.price or 0))).quantize(Decimal("1"))
    # mijoz
    cust_ids, _ = _customer(ai)
    if len(cust_ids) > 1:
        names = ", ".join(c.name for c in ai.db.scalars(select(m.Customer).where(m.Customer.id.in_(cust_ids))))
        return _ask(f"Bir nechta mijoz mos keldi: {names}. Qaysi biri? To‘liq ismini yozing.", tool.name)
    customer = ai.db.get(m.Customer, cust_ids[0]) if cust_ids else None
    # to'lov
    t = ai.text
    method = tools.parse_method(t)
    money_text = re.sub(tools.QTY_RE, " ", raw)
    money_text = re.sub(tools.PHONE_RE, " ", money_text)
    money_text = re.sub(r"muddat\w*\s*\d{2}[./]\d{2}[./]\d{4}", " ", money_text)
    paid = tools.parse_amount(money_text)  # aytilgan summa birinchi: «100 ming karta, qolgani nasiya»
    if paid is None:
        if ai.has("nasiya", "qarzga") or "tolamadi" in t:
            paid = Decimal(0)
        else:
            paid = total
    elif ai.has("toliq", "hammasini") and not ai.has("nasiya", "qarz"):
        paid = total
    if paid > total:
        return _ask(f"To‘lov ({som(paid)}) chek summasidan ({som(total)}) ko‘p. To‘g‘ri summani yozing.", tool.name)
    if paid < total and customer is None:
        return _ask(f"Chek {som(total)}, to‘lanmagan qismi {som(total - paid)} nasiyaga qoladi — buning uchun "
                    "mijoz kerak. Mijozning ismini yozing.", tool.name)
    note = None
    due = re.search(r"muddat\w*\s*(\d{2})[./](\d{2})[./](\d{4})", ai.raw.lower())
    if due and paid < total:
        try:
            note = f"[Nasiya muddati: {date(int(due[3]), int(due[2]), int(due[1])).strftime('%d.%m.%Y')}]"
        except ValueError:
            return _ask("Nasiya muddati sanasi noto‘g‘ri. Masalan: muddat 25.12.2026", tool.name)
    sale = {"items": [{"product_id": p.id, "quantity": str(amount_q), "unit": unit}], "paid_amount": str(paid),
            "payment_method": method, "customer_id": customer.id if customer else None, "note": note,
            "status": "completed"}
    unit_label = {"base": p.unit, "pachka": "pachka", "dona": "dona"}[unit]
    rows = [row("Mahsulot", p.name, f"narxi {som(p.price)} / {p.unit}"),
            row("Miqdor", f"{qty(amount_q)} {unit_label}", f"= {qty_full(p, base_qty)}"),
            row("Chek summasi", som(total)),
            row("To‘lanadi", som(paid), {"naqd": "Naqd", "karta": "Karta", "bank": "Bank"}[method]),
            row("Nasiya", som(total - paid), note or None),
            row("Mijoz", customer.name if customer else "Chakana (mijozsiz)", customer.phone if customer else None)]
    summary = (f"Savdo: {p.name} {qty(amount_q)} {unit_label} = {som(total)}; to‘lov {som(paid)} ({method})"
               + (f"; nasiya {som(total - paid)}" if paid < total else "")
               + (f"; mijoz {customer.name}" if customer else "; chakana"))
    return _make(ai, tool.name, {"sale": sale}, summary, rows,
                 "Savdo tayyor. Tekshirib, «Tasdiqlash»ni bosing — shundan keyingina chek yaratiladi.")


# ---------------------------------------------------------------- to'lov
def _payment(ai):
    from .namuna_ai import row, som
    tool = tools.TOOLS["register_payment"]
    denied = _deny(ai, tool)
    if denied:
        return denied
    # Chek raqamini summadan ajratish: «#12» yoki «chek 12» (lekin «chekka 10 ming» — summa)
    raw = ai.raw.lower()
    raw = re.sub(r"[#№]\s*\d{1,8}", " ", raw) if re.search(r"[#№]\s*\d", raw) else \
        re.sub(r"\bchek\s*(?:raqami\s*)?\d{1,8}\b", " ", raw)
    amount = tools.parse_amount(re.sub(tools.PHONE_RE, " ", raw))
    if amount is None or amount <= 0:
        return _ask("Qancha to‘lov qabul qilamiz? Summani yozing, masalan: «Validan 200 ming qarz to‘lovi qabul qil».",
                    tool.name)
    method = tools.parse_method(ai.text)
    sid = _receipt_id(ai)
    if sid is not None:
        sale = ai.db.get(m.Sale, sid)
        if sale is None:
            return _ask(f"#{sid} raqamli chek topilmadi.", tool.name)
        if sale.status == "cancelled":
            return _ask(f"#{sid} chek bekor qilingan — unga to‘lov qabul qilinmaydi.", tool.name)
        debts = [sale] if sale.total > sale.paid else []
        who = sale.customer.name if sale.customer else f"chek #{sid}"
        if not debts:
            return _ask(f"#{sid} chekning qarzi yo‘q.", tool.name)
    else:
        cust_ids, _ = _customer(ai)
        if not cust_ids:
            return _ask("Kimdan to‘lov? Mijoz ismini yoki chek raqamini (#12) yozing.", tool.name)
        if len(cust_ids) > 1:
            names = ", ".join(c.name for c in ai.db.scalars(select(m.Customer).where(m.Customer.id.in_(cust_ids))))
            return _ask(f"Bir nechta mijoz mos keldi: {names}. Qaysi biri?", tool.name)
        c = ai.db.get(m.Customer, cust_ids[0])
        who = c.name
        debts = ai.db.scalars(select(m.Sale).where(m.Sale.customer_id == c.id, m.Sale.status != "cancelled",
                                                   m.Sale.paid < m.Sale.total).order_by(m.Sale.created_at, m.Sale.id)).all()
        if not debts:
            return _ask(f"{c.name}ning qarzi yo‘q.", tool.name)
    total_debt = sum((s.total - s.paid for s in debts), Decimal(0))
    if amount > total_debt:
        return _ask(f"{who}ning qarzi {som(total_debt)}, siz {som(amount)} yozdingiz. Ortiqcha pul qabul qilinmaydi — "
                    "summani tekshiring.", tool.name)
    parts, left = [], amount
    for s in debts:  # eng eski qarzdan boshlab
        if left <= 0:
            break
        part = min(left, s.total - s.paid)
        parts.append({"sale_id": s.id, "amount": str(part.quantize(Decimal("1")))})
        left -= part
    rows = [row(f"Chek #{x['sale_id']}", som(Decimal(x["amount"])), "eng eski qarzdan boshlab") for x in parts]
    rows += [row("Jami to‘lov", som(amount), {"naqd": "Naqd", "karta": "Karta", "bank": "Bank"}[method]),
             row("Qolgan qarz", som(total_debt - amount))]
    return _make(ai, tool.name, {"parts": parts, "method": method},
                 f"To‘lov: {who} — {som(amount)} ({method})", rows,
                 f"{who}dan {som(amount)} to‘lov qabul qilinadi. Tasdiqlaysizmi?")


# ---------------------------------------------------------------- mijozni tahrirlash
def _update_customer(ai):
    from .namuna_ai import row
    tool = tools.TOOLS["update_customer"]
    denied = _deny(ai, tool)
    if denied:
        return denied
    cust_ids, _ = _customer(ai)
    if not cust_ids:
        return _ask("Qaysi mijozni o‘zgartiramiz? Hozirgi ismini yozing.", tool.name)
    if len(cust_ids) > 1:
        names = ", ".join(c.name for c in ai.db.scalars(select(m.Customer).where(m.Customer.id.in_(cust_ids))))
        return _ask(f"Bir nechta mijoz mos keldi: {names}. Qaysi biri?", tool.name)
    c = ai.db.get(m.Customer, cust_ids[0])
    phone = tools.parse_phone(ai.raw)
    nm = re.search(r"ismini\s+[«\"']?(.+?)[»\"']?\s+(?:ga|qilib|deb)\b", ai.raw, re.I)
    new_name = nm[1].strip() if nm else None
    if not phone and not new_name:
        return _ask("Nimani o‘zgartiramiz? Yangi telefonni (+998901234567) yoki «ismini X ga» deb yozing.",
                    tool.name)
    rows = [row("Mijoz", c.name, f"#{c.id}")]
    if phone:
        rows.append(row("Telefon", phone, f"hozir: {c.phone or 'yo‘q'}"))
    if new_name:
        rows.append(row("Ism", new_name, f"hozir: {c.name}"))
    return _make(ai, tool.name, {"customer_id": c.id, "phone": phone, "name": new_name},
                 f"Mijoz #{c.id} {c.name}: " + ", ".join(f"{r['label']} → {r['value']}" for r in rows[1:]),
                 rows, "Mijoz ma’lumoti o‘zgartiriladi. Tasdiqlaysizmi?")


# ---------------------------------------------------------------- chekni bekor qilish
def _cancel(ai):
    from .namuna_ai import row, som
    tool = tools.TOOLS["cancel_sale"]
    denied = _deny(ai, tool)
    if denied:
        return denied
    sid = _receipt_id(ai)
    if sid is None:
        return _ask("Qaysi chekni bekor qilamiz? Raqamini yozing: «#12 chekni bekor qil, sabab: …».", tool.name)
    sale = ai.db.get(m.Sale, sid)
    if sale is None:
        return _ask(f"#{sid} raqamli chek topilmadi.", tool.name)
    if sale.status == "cancelled":
        return _ask(f"#{sid} chek allaqachon bekor qilingan.", tool.name)
    mt = re.search(r"sabab\w*\s*[:\-]?\s*(.+)$", ai.raw, re.I | re.S)
    reason = mt[1].strip() if mt else ""
    if len(reason) < 3:
        return _ask(f"#{sid} chekni bekor qilish uchun sababini yozing: «#{sid} chekni bekor qil, sabab: …».",
                    tool.name)
    rows = [row("Chek", f"#{sale.id}", sale.customer.name if sale.customer else "Nomsiz mijoz"),
            row("Summa", som(sale.total), f"to‘langan {som(sale.paid)}"),
            row("Natija", "", "Tovar omborga qaytadi, to‘langan pul mijozga qaytarilgan deb chiqimga yoziladi"),
            row("Sabab", reason)]
    return _make(ai, tool.name, {"sale_id": sale.id, "reason": reason},
                 f"Bekor qilish: chek #{sale.id} ({som(sale.total)}), sabab: {reason}", rows,
                 "DIQQAT: chek bekor qilinadi. Rostdan ham bekor qilasizmi?")


# ---------------------------------------------------------------- mahsulot qo'shish / yangilash
def _add_product(ai):
    from .namuna_ai import row, som
    tool = tools.TOOLS["add_product"]
    denied = _deny(ai, tool)
    if denied:
        return denied
    nm = (re.search(r"(?:yangi\s+(?:mahsulot|tovar)(?:\s+(?:qo['‘’]?sh|yarat|kirit)\w*)?|(?:mahsulot|tovar)\s+(?:qo['‘’]?sh|yarat|kirit)\w*)\s*[:\-]?\s*([^,\n]+)", ai.raw, re.I)
          or re.search(r"[«\"']([^«\"']{2,60})[»\"']", ai.raw))
    name = nm[1].strip(" .,-:") if nm else ""
    name = re.sub(r"\b(narx\w*|tannarx\w*|olcham\w*|qoldiq\w*|birlik\w*)\b.*$", "", name, flags=re.I).strip()
    if len(name) < 2:
        return _ask("Yangi mahsulot nomini yozing, masalan: «Yangi mahsulot qo‘sh: Krea 999, narxi 120000, o‘lchami 60x60».",
                    tool.name)
    price_mt = re.search(r"\bnarx\w*\s*[:\-=]?\s*([\d\s.,]+)(?:\s*(ming|mln|million))?", ai.raw, re.I)
    price = Decimal(0)
    if price_mt:
        num = re.sub(r"[\s,]", "", price_mt[1])
        try:
            price = Decimal(num)
            mult = (price_mt[2] or "").lower()
            if mult == "ming":
                price *= 1000
            elif mult in ("mln", "million"):
                price *= 1_000_000
        except Exception:
            price = Decimal(0)
    if price <= 0:
        price = tools.parse_amount(ai.raw) or Decimal(0)
    if price <= 0:
        return _ask(f"«{name}» mahsuloti uchun sotuv narxini kiriting, masalan: «narxi 120000».", tool.name)
    cost_mt = re.search(r"\btannarx\w*\s*[:\-=]?\s*([\d\s.,]+)", ai.raw, re.I)
    cost_price = Decimal(re.sub(r"[\s,]", "", cost_mt[1])) if cost_mt else Decimal(0)
    sz_mt = re.search(r"(\d{2,3}(?:[.,]\d)?)\s*[x×*]\s*(\d{2,3}(?:[.,]\d)?)", ai.raw, re.I)
    tile_l = Decimal(sz_mt[1].replace(",", ".")) if sz_mt else None
    tile_w = Decimal(sz_mt[2].replace(",", ".")) if sz_mt else None
    unit = "dona" if "dona" in ai.text else ("pachka" if "pachka" in ai.text else "m2")
    stock_mt = re.search(r"\bqoldiq\w*\s*[:\-=]?\s*([\d.,]+)", ai.raw, re.I)
    init_stock = Decimal(stock_mt[1].replace(",", ".")) if stock_mt else Decimal(0)
    product_payload = {
        "name": name[:128],
        "unit": unit,
        "price": str(price),
        "cost_price": str(cost_price),
        "tile_length": str(tile_l) if tile_l else None,
        "tile_width": str(tile_w) if tile_w else None,
        "initial_stock": str(init_stock),
    }
    rows = [
        row("Mahsulot nomi", name),
        row("Narxi", som(price), unit),
    ]
    if cost_price > 0:
        rows.append(row("Tannarxi", som(cost_price)))
    if tile_l and tile_w:
        rows.append(row("O‘lchami", f"{tile_l}×{tile_w} sm"))
    if init_stock > 0:
        rows.append(row("Boshlang‘ich qoldiq", f"{init_stock} {unit}"))
    return _make(ai, tool.name, {"product": product_payload},
                 f"Yangi mahsulot: {name} — {som(price)}/{unit}", rows,
                 f"«{name}» yangi mahsulot sifatida bazaga qo‘shiladi. Tasdiqlaysizmi?")


def _update_product(ai):
    from .namuna_ai import row, som
    tool = tools.TOOLS["update_product"]
    denied = _deny(ai, tool)
    if denied:
        return denied
    prods = ai.db.execute(select(m.Product.id, m.Product.name).where(
        m.Product.is_active.is_(True), m.Product.deleted_at.is_(None))).all()
    hits, ids = ai._match(prods)
    if not hits:
        return _ask("Qaysi mahsulotni yangilaymiz? Nomini aniq yozing.", tool.name)
    if len(ids) > 1:
        names = ", ".join(p.name for p in ai.db.scalars(select(m.Product).where(m.Product.id.in_(ids[:6]))))
        return _ask(f"Bir nechta mahsulot mos keldi: {names}. Qaysi biri?", tool.name)
    p = ai.db.get(m.Product, ids[0])
    changes = {}
    rows = [row("Mahsulot", p.name, f"#{p.id}")]
    cost_mt = re.search(r"\btannarx\w*\s*(?:ni)?\s*[:\-=]?\s*([\d\s.,]+)(?:\s*(ming|mln|million))?", ai.raw, re.I)
    if cost_mt:
        val = Decimal(re.sub(r"[\s,]", "", cost_mt[1]))
        mult = (cost_mt[2] or "").lower()
        if mult == "ming":
            val *= 1000
        elif mult in ("mln", "million"):
            val *= 1_000_000
        changes["cost_price"] = str(val)
        rows.append(row("Tannarxi", som(val), f"hozir: {som(p.cost_price)}"))
    price_mt = re.search(r"(?<!tan)\bnarx\w*\s*(?:ni)?\s*[:\-=]?\s*([\d\s.,]+)(?:\s*(ming|mln|million))?", ai.raw, re.I)
    if price_mt:
        val = Decimal(re.sub(r"[\s,]", "", price_mt[1]))
        mult = (price_mt[2] or "").lower()
        if mult == "ming":
            val *= 1000
        elif mult in ("mln", "million"):
            val *= 1_000_000
        changes["price"] = str(val)
        rows.append(row("Sotuv narxi", som(val), f"hozir: {som(p.price)}"))
    if not changes:
        amt = tools.parse_amount(ai.raw)
        if amt and amt > 0:
            changes["price"] = str(amt)
            rows.append(row("Sotuv narxi", som(amt), f"hozir: {som(p.price)}"))
    if not changes:
        return _ask(f"«{p.name}» ning nimasi o‘zgaradi? Masalan: «{p.name} narxini 135000 ga o‘zgartir».", tool.name)
    return _make(ai, tool.name, {"product_id": p.id, "changes": changes},
                 f"Mahsulot #{p.id} {p.name} yangilanishi", rows,
                 f"«{p.name}» ma’lumoti yangilanadi. Tasdiqlaysizmi?")
