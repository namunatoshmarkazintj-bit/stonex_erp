"""Savdo biznes mantiqi (UI va router'dan ajratilgan).

Bitta tranzaksiyada: qoldiq tekshiruvi -> savdo -> ombor chiqimi -> to'lov.
Pul tushumi (Payment) savdo summasidan alohida; bitta to'lov ikki marta hisoblanmaydi.
"""
import re
from datetime import datetime
from decimal import Decimal, ROUND_HALF_UP

from fastapi import HTTPException
from sqlalchemy import func, insert
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from .. import models as m
from ..schemas import SaleIn, SaleFulfillIn
from ..units import dona_to_base, q2, q3
from .stock import add_movement, add_sale_movements, get_stock, lock_products


def is_service_product(product: m.Product | None) -> bool:
    """Xizmat (kesish, faska, silliqlash...) — omborda hisobga olinmaydi."""
    return product is not None and (product.category or "").strip().lower() == "xizmat"


def _is_service_id(db: Session, product_id: int) -> bool:
    return is_service_product(db.get(m.Product, product_id))


def to_base_qty(product: m.Product, quantity: Decimal, unit: str) -> Decimal:
    if unit == "dona":
        try:
            return dona_to_base(quantity, product.dona_m2)
        except ValueError as e:
            raise HTTPException(400, f"{product.name}: {e}")
    if unit == "pachka":
        box_m2 = getattr(product, "box_m2", None)
        if (box_m2 is None or Decimal(str(box_m2)) <= 0) and product.box_pieces and product.tile_length and product.tile_width:
            box_m2 = Decimal(str(product.box_pieces)) * (Decimal(str(product.tile_length)) / Decimal(100)) * (Decimal(str(product.tile_width)) / Decimal(100))
        if box_m2 is None or Decimal(str(box_m2)) <= 0:
            box_m2 = Decimal("1.44")
        return q3(Decimal(str(quantity)) * Decimal(str(box_m2)))
    return q3(quantity)


def is_stone_processed(product_name: str) -> bool:
    """Toshga ishlov berilgan / maxsus razmerda kesilgan mahsulotlarni aniqlash.
    Butun toshlar, kafel/plitka, sortlar ([1-sort]), dona/pachka yoki oddiy xizmatlar
    kesilgan hisoblanmaydi va qaytarib olinishi mumkin.
    Faqat xaridor uchun maxsus kesilgan / ishlov berilgan toshlar qaytarilmaydi.
    """
    if not product_name:
        return False
    lower = product_name.lower()

    # 1. Aniq maxsus kesish / ishlov berish kalit so'zlari
    keywords = [
        "kesishga berildi",
        "kesib berildi",
        "kesilgan tosh",
        "kesilgan kafel",
        "kesilgan plita",
        "maxsus razmer",
        "ishlov berilgan tosh",
    ]
    for kw in keywords:
        if kw in lower:
            return True

    # 2. Qavs ichidagi [maxsus razmer / kesish] parametrlari
    # Misol: [120 sm × 60 sm], [1.2×0.6m (4 dona)], [60x30 kesish]
    # Lekin [1-sort], [1.5-sort], [2-sort], [oliy] hisobga olinmaydi
    import re
    bracket_matches = re.findall(r"\[(.*?)\]", product_name)
    for inside in bracket_matches:
        inside_lower = inside.lower()
        if "sort" in inside_lower:
            continue
        if "kesish" in inside_lower or "kesib" in inside_lower or "kesil" in inside_lower:
            return True
        if re.search(r"\d+(\.\d+)?\s*[×xX*]\s*\d+", inside_lower):
            return True

    return False


def _current_stock(db: Session, product: m.Product) -> Decimal:
    """Qulflangan mahsulot qoldig'i; eski yozuvda qoldiq bo'sh bo'lsa harakatlardan hisoblanadi."""
    return q3(product.stock) if product.stock is not None else get_stock(db, product.id)


def _find_synced_sale(db: Session, offline_id: str) -> m.Sale | None:
    key = db.get(m.SaleSyncKey, offline_id)
    return db.get(m.Sale, key.sale_id) if key else None


def _som(value: Decimal) -> str:
    return f"{int(Decimal(value).quantize(Decimal('1'), rounding=ROUND_HALF_UP)):,}".replace(",", " ")


def _ensure_not_blocked(c: m.Customer | None, sold_at) -> None:
    """Bloklangan mijozga savdo/buyurtma qilinmaydi. Bloklashdan oldin oflayn qilingan savdo
    keyin yuborilsa qabul qilinadi (aks holda navbatda qolib ketadi)."""
    if c is None or not getattr(c, "is_blocked", False):
        return
    if sold_at is not None and c.blocked_at is not None:
        sold = sold_at.replace(tzinfo=None) if getattr(sold_at, "tzinfo", None) else sold_at
        if sold < c.blocked_at:
            return
    reason = f" Sabab: {c.blocked_reason}" if c.blocked_reason else ""
    raise HTTPException(400, f"«{c.name}» mijozi bloklangan: unga savdo qilib bo'lmaydi.{reason}")


def create_sale(db: Session, cashier: m.User, data: SaleIn) -> m.Sale:
    sync_key: m.SaleSyncKey | None = None
    # Takrorlanishdan himoya: qoldiq tekshiruvidan OLDIN, aks holda saqlangan savdo
    # qayta yuborilganda "omborda yetarli emas" xatosi chiqishi mumkin.
    if data.offline_id:
        sync_key = db.get(m.SaleSyncKey, data.offline_id)
        existing = db.get(m.Sale, sync_key.sale_id) if sync_key else None
        if existing:
            return existing

    reserved: dict[int, Decimal] = {}
    lines: list[tuple[m.Product, Decimal, str | None, Decimal]] = []
    # Narxi oshirilganlar: (mahsulot, miqdor, asl narx, qo'yilgan narx)
    raised: list[tuple[m.Product, Decimal, Decimal, Decimal]] = []
    is_order = (getattr(data, "status", "completed") == "order")

    products = lock_products(db, (it.product_id for it in data.items))
    if data.offline_id:
        # Shu savdoning ikkinchi nusxasi qulfni kutib turgan bo'lsa: birinchisi allaqachon saqlangan.
        # Qulf olingach kalit qayta o'qiladi, aks holda qoldiq qayta tekshirilib "omborda yetarli emas" chiqardi.
        sync_key = db.get(m.SaleSyncKey, data.offline_id, populate_existing=True)
        existing = db.get(m.Sale, sync_key.sale_id) if sync_key else None
        if existing:
            return existing
    for it in data.items:
        product = products.get(it.product_id)
        if product is None or not product.is_active:
            raise HTTPException(404, f"Mahsulot topilmadi (id={it.product_id})")
        qty = to_base_qty(product, it.quantity, it.unit)
        if qty <= 0:
            raise HTTPException(400, f"{product.name}: miqdor 0 dan katta bo'lishi kerak")
        product_res = getattr(product, "reserved_qty", Decimal(0)) or Decimal(0)
        if is_service_product(product):
            pass
        elif is_order:
            available = _current_stock(db, product) - product_res
            if qty > available:
                raise HTTPException(
                    400, f"{product.name}: buyurtma uchun yetarli zaxira yo'q (mavjud: {available} {product.unit})"
                )
            product.reserved_qty = product_res + qty
        else:
            available = _current_stock(db, product) - product_res - reserved.get(product.id, Decimal(0))
            if qty > available:
                raise HTTPException(
                    400, f"{product.name}: omborda yetarli emas (mavjud: {available} {product.unit})"
                )
            reserved[product.id] = reserved.get(product.id, Decimal(0)) + qty

        list_price = product.price
        if it.sort == "1" and product.price_sort1:
            list_price = product.price_sort1
        elif it.sort == "1.5" and product.price_sort1_5:
            list_price = product.price_sort1_5
        elif it.sort == "2" and product.price_sort2:
            list_price = product.price_sort2
        eff_price = q2(it.price) if it.price is not None and it.price > 0 else list_price

        # created_at faqat oflaynda sotib bo'lingan savdoda keladi: uni rad etsak, navbatda qolib ketadi
        if (data.created_at is None and not is_service_product(product)
                and q2(eff_price) < q2(product.cost_price or 0)):
            raise HTTPException(400, f"{product.name}: narx tannarxdan past, sotib bo'lmaydi")

        if it.manual_price is not None and q2(it.manual_price) > q2(list_price):
            raised.append((product, qty, q2(list_price), q2(it.manual_price)))


        lines.append((product, qty, it.custom_name, eff_price))

    service_fee = q2(getattr(data, "service_fee", Decimal(0)) or Decimal(0))
    total = sum((q2(q * pr) for p, q, _, pr in lines), Decimal(0)) + service_fee
    total_cost = sum((q2(q * p.cost_price) for p, q, _, _ in lines), Decimal(0))
    paid_usd = Decimal(str(getattr(data, "paid_usd", None) or 0))
    paid = q2(data.paid_amount)
    if paid_usd <= 0:
        # So'mda to'lovda kasrlar yaxlitlanadi; faqat dollarda kasr saqlanadi
        paid = paid.quantize(Decimal("1"), rounding=ROUND_HALF_UP)
        if paid > total and (paid - total) < Decimal("1"):
            paid = total
        elif Decimal(0) < (total - paid) < Decimal("1"):
            total = paid
    if paid > total:
        paid = total
    debt = total - paid

    customer_id = data.customer_id
    if customer_id is not None and db.get(m.Customer, customer_id) is None:
        raise HTTPException(404, "Mijoz topilmadi")
    if customer_id is None and data.customer_name:
        c = None
        clean_phone = (data.customer_phone or "").strip()
        clean_name = data.customer_name.strip()
        if clean_phone:
            c = db.query(m.Customer).filter(m.Customer.phone == clean_phone).first()
        if not c and clean_name:
            c = db.query(m.Customer).filter(func.lower(m.Customer.name) == clean_name.lower()).first()
        if not c:
            c = m.Customer(
                name=clean_name,
                phone=data.customer_phone,
                passport=data.customer_passport,
                photo_url=data.customer_photo_url,
            )
            db.add(c)
            db.flush()
        else:
            if data.customer_passport and not c.passport:
                c.passport = data.customer_passport
            if data.customer_photo_url and not c.photo_url:
                c.photo_url = data.customer_photo_url
            if data.customer_phone and not c.phone:
                c.phone = data.customer_phone
        customer_id = c.id
    elif customer_id is not None:
        c = db.get(m.Customer, customer_id)
        if c:
            if data.customer_passport:
                c.passport = data.customer_passport
            if data.customer_photo_url:
                c.photo_url = data.customer_photo_url
            if data.customer_phone and not c.phone:
                c.phone = data.customer_phone
    if customer_id is not None:
        _ensure_not_blocked(db.get(m.Customer, customer_id), data.created_at)
    if (debt > 0 or is_order) and customer_id is None:
        raise HTTPException(400, "Buyurtma yoki nasiya uchun mijoz ko'rsatilishi shart")

    sale_status = "order" if is_order else "completed"
    sale = m.Sale(
        customer_id=customer_id,
        cashier_id=cashier.id,
        total=total,
        total_cost=total_cost,
        paid=paid,
        currency_rate=q2(data.currency_rate) if data.currency_rate is not None else None,
        paid_uzs=q2(data.paid_uzs) if data.paid_uzs is not None else paid,
        paid_usd=q2(data.paid_usd) if data.paid_usd is not None else Decimal(0),
        status=sale_status,
        note=data.note,
        created_at=data.created_at if (hasattr(data, 'created_at') and data.created_at) else m.get_server_now(),
    )
    db.add(sale)
    db.flush()
    if data.offline_id:
        if sync_key:  # kalit bor, lekin savdo yo'q (masalan, zaxiradan tiklangan)
            sync_key.sale_id = sale.id
        else:
            db.add(m.SaleSyncKey(offline_id=data.offline_id, sale_id=sale.id))
        try:
            db.flush()
        except IntegrityError:
            # Bir vaqtda kelgan takroriy so'rov: birinchisi saqlangan
            db.rollback()
            existing = _find_synced_sale(db, data.offline_id)
            if existing:
                return existing
            raise

    # Qatorlar bittalab emas, to'plam holida yoziladi: katta chek ham tez saqlanadi
    db.execute(insert(m.SaleItem), [
        dict(sale_id=sale.id, product_id=product.id,
             product_name=custom_name.strip() if (custom_name and custom_name.strip()) else product.name,
             quantity=qty, unit_price=pr, unit_cost=product.cost_price, line_total=q2(qty * pr))
        for product, qty, custom_name, pr in lines
    ])
    if not is_order:
        add_sale_movements(db, [(product, qty) for product, qty, _, _ in lines
                                if not is_service_product(product)],
                           sale_id=sale.id, user_id=cashier.id)
    if paid > 0:
        p_method = getattr(data, "payment_method", "cash") or "cash"
        # Dastlabki to'lov chek bilan bir sanada (oflayn savdo keyin yuborilsa ham o'sha kunga tushadi)
        db.add(m.Payment(sale_id=sale.id, amount=paid, received_by=cashier.id, method=p_method,
                         created_at=sale.created_at))

    # Kassir narxni asl narxdan oshirgan bo'lsa rahbariyatga xabar (chekda ko'rinmaydi)
    for product, qty, old, new in raised:
        db.add(m.Notification(
            title="Mahsulot narxi oshirib sotildi",
            message=(f"{cashier.full_name or cashier.username} «{product.name}» narxini "
                     f"{_som(old)} dan {_som(new)} so‘mga oshirdi: {qty.normalize():f} {product.unit}, "
                     f"jami +{_som((new - old) * qty)} so‘m "
                     f"({'Buyurtma' if is_order else 'Chek'} #{sale.id})."),
            kind=m.NOTIF_PRICE_UP,
        ))

    # Avtomatik bildirishnoma yaratish
    if is_order:
        c_name = data.customer_name or "Mijoz"
        db.add(m.Notification(
            title="Yangi buyurtma qabul qilindi",
            message=f"{c_name} uchun {int(total):,} so‘mlik buyurtma olindi (Buyurtma #{sale.id}). Avans: {int(paid):,} so‘m.".replace(",", " "),
            kind="sale",
        ))
    else:
        db.add(m.Notification(
            title="Yangi savdo amalga oshirildi",
            message=f"Kassir {cashier.full_name} tomonidan {int(total):,} so‘mlik savdo qilindi (Chek #{sale.id}).".replace(",", " "),
            kind="sale",
        ))

        # Kam qolgan tovarlar bo'yicha ogohlantirish
        db.flush()  # savdo xabari ogohlantirishlardan oldin tursin
        warnings = []
        for product, *_ in lines:
            if is_service_product(product):
                continue
            curr_stock = _current_stock(db, product)
            if curr_stock <= Decimal("20"):
                warnings.append(dict(
                    title="Ombor ogohlantirishi: Zaxira kam",
                    message=f"{product.name} qoldig‘i {curr_stock} {product.unit} qoldi. Yangi partiya xaridini rejalashtiring.",
                    kind="warning",
                ))
        if warnings:
            db.execute(insert(m.Notification), warnings)

    # Namuna AI: yangi nasiya va qoldiq chegaradan tushgani haqida rahbariyatga xabar (faqat bildirishnoma)
    from .ai_events import after_sale
    after_sale(db, sale, lines, is_order)

    db.commit()
    db.refresh(sale)
    return sale


def add_payment(db: Session, user: m.User, sale_id: int, amount: Decimal, method: str) -> m.Sale:
    sale = db.get(m.Sale, sale_id, with_for_update=True)
    if sale is None:
        raise HTTPException(404, "Savdo topilmadi")
    if sale.status == "cancelled":
        raise HTTPException(400, "Bekor qilingan chekka to'lov qabul qilinmaydi")
    amount = q2(amount).quantize(Decimal("1"), rounding=ROUND_HALF_UP)
    remaining = max(Decimal(0), sale.total - sale.paid)
    if amount > remaining:
        amount = remaining
    elif Decimal(0) < (remaining - amount) < Decimal("1"):
        amount = remaining
    if amount <= Decimal(0):
        return sale
    db.add(m.Payment(sale_id=sale.id, amount=amount, method=method, received_by=user.id))
    sale.paid = sale.paid + amount

    c_name = sale.customer.name if sale.customer else f"Mijoz (Savdo #{sale.id})"
    db.add(m.Notification(
        title="Qarz to‘lovi qabul qilindi",
        message=f"{c_name} {int(amount):,} so‘m qarzini {method} orqali to‘ladi.".replace(",", " "),
        kind="payment",
    ))

    db.commit()
    db.refresh(sale)
    return sale


def fulfill_order(db: Session, user: m.User, sale_id: int, fulfill_data: SaleFulfillIn | None = None) -> m.Sale:
    """Buyurtmani to'liq savdoga aylantirish (tovarlarni ombordan chiqarish va qabul qiluvchini qayd etish)."""
    sale = db.get(m.Sale, sale_id, with_for_update=True)
    if sale is None:
        raise HTTPException(404, "Buyurtma topilmadi")
    if sale.status == "completed":
        raise HTTPException(400, "Ushbu buyurtma allaqachon topshirilgan")
    if sale.status == "cancelled":
        raise HTTPException(400, "Bekor qilingan buyurtmani topshirib bo'lmaydi")

    # Mahsulotlar AVVAL qulflanadi, keyin qoldiq tekshiriladi: bir vaqtda ikki buyurtma topshirilsa
    # ikkinchisi birinchisi tugashini kutadi va qoldiq manfiyga tushmaydi
    locked = lock_products(db, (it.product_id for it in sale.items))
    need: dict[int, Decimal] = {}
    for it in sale.items:
        if is_service_product(locked.get(it.product_id)):
            continue
        need[it.product_id] = need.get(it.product_id, Decimal(0)) + it.quantity
    for pid, qty in need.items():
        p = locked.get(pid)
        available = _current_stock(db, p) if p is not None else Decimal(0)
        if qty > available:
            name = p.name if p is not None else f"#{pid}"
            raise HTTPException(400, f"{name}: omborda yetarli emas (mavjud: {available})")

    for it in sale.items:
        p = locked.get(it.product_id)
        if p and getattr(p, "reserved_qty", None):
            p.reserved_qty = max(Decimal(0), p.reserved_qty - it.quantity)
        if is_service_product(p):
            continue
        add_movement(db, product_id=it.product_id, qty_delta=-it.quantity, kind=m.MV_SALE,
                     ref_type="sale", ref_id=sale.id, user_id=user.id)

    sale.status = "completed"
    sale.fulfilled_at = m.get_server_now()
    sale.fulfilled_by_name = user.full_name
    if fulfill_data:
        if fulfill_data.received_by_name:
            sale.received_by_name = fulfill_data.received_by_name.strip()
        if fulfill_data.received_by_phone:
            sale.received_by_phone = fulfill_data.received_by_phone.strip()
        if fulfill_data.delivery_type:
            sale.delivery_type = fulfill_data.delivery_type.strip()
        if fulfill_data.receiver_doc_or_car:
            sale.receiver_doc_or_car = fulfill_data.receiver_doc_or_car.strip()
        if fulfill_data.note:
            extra_note = fulfill_data.note.strip()
            sale.note = f"{sale.note} | Topshirish: {extra_note}" if sale.note else extra_note

        if fulfill_data.pay_amount and fulfill_data.pay_amount > 0:
            add_payment(db, user, sale.id, fulfill_data.pay_amount, fulfill_data.pay_method or "cash")

    c_name = sale.customer.name if sale.customer else f"Mijoz #{sale.customer_id}"
    receiver_info = f" (Qabul qildi: {sale.received_by_name})" if sale.received_by_name else ""
    db.add(m.Notification(
        title="Buyurtma topshirildi",
        message=f"{c_name} uchun Buyurtma #{sale.id} tovarlari topshirildi{receiver_info} va ombordan chiqarildi.",
        kind="sale",
    ))

    db.commit()
    db.refresh(sale)
    return sale


def cancel_order(db: Session, user: m.User, sale_id: int, reason: str | None = None) -> m.Sale:
    """Buyurtma yoki savdoni (chekni) bekor qilish: tovarlar omborga qaytariladi."""
    sale = db.get(m.Sale, sale_id, with_for_update=True)
    if sale is None:
        raise HTTPException(404, "Savdo topilmadi")
    if sale.status == "cancelled":
        raise HTTPException(400, "Ushbu savdo allaqachon bekor qilingan")
    reason = (reason or "").strip()
    reason_txt = f" — sabab: {reason}" if reason else ""
    actor = user.full_name or user.username
    today_str = m.get_server_now().strftime('%d.%m.%Y')

    if sale.status == "order":
        for it in sale.items:
            p = db.get(m.Product, it.product_id, with_for_update=True)
            if p and getattr(p, "reserved_qty", None):
                p.reserved_qty = max(Decimal(0), p.reserved_qty - it.quantity)
        from .refunds import record_refund
        # Avans mijozga qaytariladi: kassadan chiqim bo'lib yoziladi
        record_refund(db, sale, sale.paid or Decimal(0), "cancel", user,
                      f"Buyurtma #{sale.id} bekor qilindi, avans qaytarildi{reason_txt}")
        sale.paid = Decimal(0)
        sale.note = f"{sale.note or ''} [Buyurtma bekor qilindi: {actor} ({today_str}){reason_txt}]".strip()
    else:
        for it in sale.items:
            if it.quantity > Decimal(0) and not _is_service_id(db, it.product_id):
                add_movement(
                    db,
                    product_id=it.product_id,
                    qty_delta=it.quantity,
                    kind=m.MV_RETURN,
                    ref_type="sale",
                    ref_id=sale.id,
                    note=f"Chek #{sale.id} bekor qilindi{reason_txt}"[:255],
                    user_id=user.id,
                )
        from .refunds import record_refund
        # Mijozga qaytarilgan pul kassadan chiqim bo'lib yoziladi; tannarx ham foydadan chiqadi
        record_refund(db, sale, sale.paid or Decimal(0), "cancel", user,
                      f"Chek #{sale.id} bekor qilindi{reason_txt}")
        sale.total = Decimal(0)
        sale.paid = Decimal(0)
        sale.total_cost = Decimal(0)
        cancel_note = f"[Bekor qilindi: {actor} ({today_str}){reason_txt}]"
        sale.note = f"{sale.note or ''} {cancel_note}".strip()
        db.add(m.Notification(
            title="Savdo bekor qilindi",
            message=f"{actor} tomonidan Chek #{sale.id} bekor qilindi{reason_txt}.",
            kind="warning",
        ))

    sale.status = "cancelled"
    db.commit()
    db.refresh(sale)
    return sale

def restore_cancelled(db: Session, user: m.User, sale_id: int) -> m.Sale:
    """Xato bekor qilingan chek yoki buyurtmani tiklash (bekor qilishning teskarisi).

    Chek: summa qatorlardan, to'langan summa to'lovlardan tiklanadi va tovarlar ombordan qayta ayiriladi.
    Buyurtma: "order" holatiga qaytadi va tovarlar qayta zaxiraga olinadi.
    """
    import re

    sale = db.get(m.Sale, sale_id, with_for_update=True)
    if sale is None:
        raise HTTPException(404, "Savdo topilmadi")
    if sale.status != "cancelled":
        raise HTTPException(400, "Faqat bekor qilingan chekni tiklash mumkin")

    note = sale.note or ""
    was_order = "[Buyurtma bekor qilindi" in note or "[Bekor qilindi:" not in note
    actor = user.full_name or user.username
    today_str = m.get_server_now().strftime('%d.%m.%Y')

    # Qoldiqni tekshirish (xizmatlar omborda hisobga olinmaydi)
    need: dict[int, Decimal] = {}
    for it in sale.items:
        if it.quantity > 0 and not _is_service_id(db, it.product_id):
            need[it.product_id] = need.get(it.product_id, Decimal(0)) + it.quantity
    short = []
    for pid, qty in sorted(need.items()):
        p = db.get(m.Product, pid, with_for_update=True)
        if p is None:
            continue
        available = get_stock(db, pid) - (getattr(p, "reserved_qty", None) or Decimal(0))
        if qty > available:
            short.append(f"{p.name} (kerak {qty}, mavjud {available} {p.unit})")
    if short:
        raise HTTPException(400, "Omborda yetarli emas, tiklab bo'lmaydi: " + ", ".join(short[:5]))

    if was_order:
        for pid, qty in need.items():
            p = db.get(m.Product, pid)
            p.reserved_qty = (getattr(p, "reserved_qty", None) or Decimal(0)) + qty
        from .refunds import remove_cancel_refunds
        remove_cancel_refunds(db, sale.id)
        sale.paid = q2(sum((pm.amount or Decimal(0) for pm in sale.payments), Decimal(0)))
        sale.status = "order"
    else:
        for it in sale.items:
            if it.product_id in need and it.quantity > 0:
                add_movement(db, product_id=it.product_id, qty_delta=-it.quantity, kind=m.MV_SALE,
                             ref_type="sale", ref_id=sale.id, user_id=user.id,
                             note=f"Chek #{sale.id} tiklandi")
        items_total = sum((it.line_total or Decimal(0) for it in sale.items), Decimal(0))
        from .refunds import returned_cash
        # Bekor qilishdan oldingi qisman qaytarishda mijozga berilgan pul to'lovlardan ayiriladi,
        # aks holda tiklangan chek summasi qaytgan tovar narxiga oshib ketadi
        paid_total = max(Decimal(0), sum((pm.amount or Decimal(0) for pm in sale.payments), Decimal(0))
                         - returned_cash(db, sale.id))
        # Xizmat haqi alohida saqlanmaydi: to'lovlar qatorlardan ko'p bo'lsa, summa to'lovlar bo'yicha olinadi
        sale.total = q2(max(items_total, paid_total))
        sale.paid = q2(paid_total)
        sale.total_cost = q2(sum(((it.unit_cost or Decimal(0)) * (it.quantity or Decimal(0))
                                  for it in sale.items), Decimal(0)))
        from .refunds import remove_cancel_refunds
        remove_cancel_refunds(db, sale.id)
        sale.status = "completed"

    cleaned = re.sub(r"\s*\[(Buyurtma bekor qilindi|Bekor qilindi):[^\]]*\]", "", note).strip()
    restore_tag = f"[Tiklandi: {actor} ({today_str})]"
    sale.note = (f"{cleaned} {restore_tag}".strip())[-255:]
    db.add(m.Notification(
        title="Chek tiklandi",
        message=f"{actor} Chek #{sale.id} ni qayta tikladi (bekor qilish bekor qilindi).",
        kind="warning",
    ))
    db.commit()
    db.refresh(sale)
    return sale


def return_days(note: str | None) -> int:
    """Chekda chop etilgan qaytarish muddati: izohdagi "[Qaytarish: N kun]", bo'lmasa 14 kun."""
    found = re.search(r"\[Qaytarish:\s*(\d+)\s*kun\]", note or "", re.IGNORECASE)
    days = int(found.group(1)) if found else 0
    return min(days, 365) if days > 0 else 14


def process_return(db: Session, user: m.User, sale_id: int, return_items: list, reason: str | None = None, force: bool = False) -> m.Sale:
    """Chek bo'yicha mahsulotni qaytarib olish (Vozvrat).
    Qoidalar:
    1. Muddat chekda belgilangan kun soni (oxirgi kunning oxirigacha qabul qilinadi).
    2. Toshga ishlov berilgan / kesilgan toshlar qaytarilmaydi (faqat butun holatdagilar olinadi).
    """
    sale = db.get(m.Sale, sale_id, with_for_update=True)
    if sale is None:
        raise HTTPException(404, "Savdo topilmadi")

    # 1. Chekda belgilangan muddat tekshiruvi (chekdagi "... gacha" sanasi bilan bir xil)
    created_at = sale.created_at or m.get_server_now()
    diff_days = (m.get_server_now().date() - created_at.date()).days
    limit_days = return_days(sale.note)
    if diff_days > limit_days:
        raise HTTPException(
            400,
            f"Mahsulotni qaytarish muddati ({limit_days} kun) o‘tgan! Savdo bundan {diff_days} kun oldin qilingan.",
        )

    if sale.status in ("cancelled", "returned"):
        raise HTTPException(400, "Ushbu savdo allaqachon bekor qilingan yoki to‘liq qaytarilgan")
    if sale.status == "order":
        # Buyurtma tovari hali ombordan chiqmagan: "qaytarish" omborga yo'q tovar qo'shib yuborardi
        raise HTTPException(400, "Buyurtma hali topshirilmagan: qaytarish emas, bekor qilishdan foydalaning")

    # Bir mahsulot chekda bir necha qatorda bo'lishi mumkin (har xil sort yoki narx)
    sale_item_map: dict[int, list] = {}
    for item in sale.items:
        sale_item_map.setdefault(item.product_id, []).append(item)
    total_refund = Decimal(0)
    total_cost_refund = Decimal(0)

    for ret in return_items:
        p_id = getattr(ret, "product_id", None) or (ret.get("product_id") if isinstance(ret, dict) else None)
        raw_qty = getattr(ret, "quantity", None) or (ret.get("quantity", 0) if isinstance(ret, dict) else 0)
        qty = Decimal(str(raw_qty))
        if qty <= Decimal(0):
            continue

        if p_id not in sale_item_map:
            raise HTTPException(400, f"Mahsulot (ID: {p_id}) ushbu chekda topilmadi")
        line = getattr(ret, "line", None) if not isinstance(ret, dict) else ret.get("line")
        if line is not None:
            if line >= len(sale.items) or sale.items[line].product_id != p_id:
                raise HTTPException(400, f"Chekda {line + 1}-qator bu mahsulotga tegishli emas")
            s_items = [sale.items[line]]
        else:
            s_items = [it for it in sale_item_map[p_id] if it.quantity > 0]
        sold_qty = sum((it.quantity for it in s_items), Decimal(0))

        # 2. Toshga ishlov berilgan / kesilgan tosh tekshiruvi
        for it in s_items:
            if is_stone_processed(it.product_name) and not force:
                raise HTTPException(
                    400,
                    f"'{it.product_name}' maxsus razmerda kesib/ishlov berilgan! Kesilgan kafellar qaytarib olinmaydi.",
                )

        if qty > sold_qty:
            raise HTTPException(
                400,
                f"Qaytarish miqdori ({qty}) sotilgan miqdordan ({sold_qty}) ko‘p bo‘lishi mumkin emas",
            )

        # Omborga qaytarish (MV_RETURN = 'return'); xizmat omborga qaytmaydi
        if not _is_service_id(db, p_id):
            add_movement(
                db,
                product_id=p_id,
                qty_delta=qty,
                kind=m.MV_RETURN,
                ref_type="sale",
                ref_id=sale.id,
                note=f"Chek #{sale.id} dan qaytarildi (Vozvrat): {qty} ta. {reason or ''}".strip(),
                user_id=user.id,
            )

        # Miqdor qatorlarga chekdagi tartibda taqsimlanadi
        left = qty
        for s_item in s_items:
            if left <= 0:
                break
            take = min(left, s_item.quantity)
            total_refund += take * s_item.unit_price
            s_item.quantity -= take
            s_item.line_total = s_item.quantity * s_item.unit_price
            # Qaytgan tovar tannarxi ham savdo tannarxidan chiqariladi, aks holda foyda kam ko'rinadi
            total_cost_refund += q2(take * (s_item.unit_cost or Decimal(0)))
            left -= take

    if total_refund <= Decimal(0):
        raise HTTPException(400, "Qaytarish uchun kamida bitta mahsulot miqdori tanlanishi kerak")

    # 3. Moliyaviy hisob-kitob (Nasiya va Kassa qaytarilishi)
    remaining_debt = sale.debt
    debt_reduced = min(remaining_debt, total_refund)
    cash_refund = total_refund - debt_reduced

    if cash_refund > 0:
        from .refunds import record_refund
        record_refund(db, sale, cash_refund, "return", user,
                      f"Chek #{sale.id} dan mahsulot qaytarildi{(': ' + reason) if reason else ''}")

    sale.total = max(Decimal(0), sale.total - total_refund)
    sale.total_cost = max(Decimal(0), (sale.total_cost or Decimal(0)) - total_cost_refund)
    sale.paid = max(Decimal(0), sale.paid - cash_refund)

    all_returned = all(item.quantity <= Decimal(0) for item in sale.items)
    if all_returned or sale.total <= Decimal(0):
        sale.status = "returned"
    else:
        sale.status = "partially_returned"

    today_str = m.get_server_now().strftime('%d.%m.%Y')
    return_note = f"[Qaytarildi: {total_refund:,.0f} so'm ({today_str})]"
    sale.note = f"{sale.note or ''} {return_note}".strip()

    db.commit()
    db.refresh(sale)
    return sale

