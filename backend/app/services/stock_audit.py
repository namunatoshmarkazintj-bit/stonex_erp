"""Ombor kirim-chiqim tekshiruvi: bazani FAQAT O'QIYDI, hech narsani o'zgartirmaydi.

Tekshiriladi:
  1. Har mahsulot: kirim (boshlang'ich, xarid, ishlab chiqarish, qaytarish, + tuzatish) va chiqim (savdo,
     xomashyo sarfi, chiqindi, − tuzatish) yig'indisi mahsulotdagi qoldiqqa (products.stock) tengmi.
  2. Har chek: ombor harakatlari chekka mosmi. Qoida (services/sales.py): savdo — chiqim (−), qaytarish va
     bekor qilish — kirim (+), hammasi ref_type='sale', ref_id=chek. Shuning uchun mahsulot bo'yicha
       * bekor qilingan va topshirilmagan buyurtma: yig'indi 0;
       * qolganlari: yig'indi = −(chekdagi hozirgi miqdor).
     Xizmatlar (razmer kesish va h.k.) omborga yozilmaydi — tekshirilmaydi.
  3. Shubhali xaridlar: miqdori 0 yoki manfiy, narxi kiritilmagan, mahsuloti o'chirilgan.
  4. Egasiz harakatlar: mavjud bo'lmagan chekka bog'langan.
  5. Manfiy qoldiq.
"""
from __future__ import annotations

from collections import defaultdict
from decimal import Decimal

from sqlalchemy import func, select
from sqlalchemy.orm import Session

from .. import models as m
from .sales import is_service_product

TOL = Decimal("0.001")
IN_KINDS = (m.MV_OPENING, m.MV_PURCHASE, m.MV_PRODUCTION, m.MV_RETURN)
OUT_KINDS = (m.MV_SALE, m.MV_RAW, m.MV_WASTE)
KIND_NAMES = {m.MV_OPENING: "Boshlang'ich", m.MV_PURCHASE: "Xarid", m.MV_PRODUCTION: "Ishlab chiqarish",
              m.MV_RETURN: "Qaytarish", m.MV_SALE: "Savdo", m.MV_RAW: "Xomashyo sarfi", m.MV_WASTE: "Chiqindi",
              m.MV_ADJUST: "Tuzatish"}


def _d(v) -> Decimal:
    return Decimal(str(v)) if v is not None else Decimal(0)


def _q(v: Decimal) -> str:
    s = f"{v.normalize():f}"
    return s


def audit(db: Session, max_items: int = 200) -> dict:
    products = {p.id: p for p in db.scalars(select(m.Product))}

    # 1. Mahsulot bo'yicha kirim/chiqim
    by_kind: dict[int, dict[str, Decimal]] = defaultdict(lambda: defaultdict(Decimal))
    for pid, kind, total in db.execute(
            select(m.StockMovement.product_id, m.StockMovement.kind, func.sum(m.StockMovement.qty_delta))
            .group_by(m.StockMovement.product_id, m.StockMovement.kind)):
        by_kind[pid][kind] += _d(total)

    rows, stock_mismatch, negative = [], [], []
    for pid, p in sorted(products.items(), key=lambda kv: kv[1].name.lower()):
        if is_service_product(p):
            continue
        k = by_kind.get(pid, {})
        adj = k.get(m.MV_ADJUST, Decimal(0))
        kirim = sum((k.get(x, Decimal(0)) for x in IN_KINDS), Decimal(0)) + max(adj, Decimal(0))
        chiqim = -sum((k.get(x, Decimal(0)) for x in OUT_KINDS), Decimal(0)) - min(adj, Decimal(0))
        computed = kirim - chiqim
        recorded = _d(p.stock)
        if not k and recorded == 0:
            continue
        row = {"product_id": pid, "name": p.name, "unit": p.unit, "active": bool(p.is_active and not p.deleted_at),
               "kirim": _q(kirim), "chiqim": _q(chiqim), "hisoblangan": _q(computed), "qoldiq": _q(recorded),
               "farq": _q(recorded - computed),
               "turlar": {KIND_NAMES.get(kind, kind): _q(v) for kind, v in sorted(k.items()) if v}}
        rows.append(row)
        if abs(recorded - computed) > TOL:
            stock_mismatch.append(row)
        if recorded < 0:
            negative.append(row)

    # 2. Cheklar va ombor harakatlari
    mv_by_sale: dict[int, dict[int, Decimal]] = defaultdict(lambda: defaultdict(Decimal))
    for sid, pid, total in db.execute(
            select(m.StockMovement.ref_id, m.StockMovement.product_id, func.sum(m.StockMovement.qty_delta))
            .where(m.StockMovement.ref_type == "sale", m.StockMovement.ref_id.is_not(None))
            .group_by(m.StockMovement.ref_id, m.StockMovement.product_id)):
        mv_by_sale[sid][pid] += _d(total)
    sales = {s.id: s for s in db.scalars(select(m.Sale))}
    items_by_sale: dict[int, dict[int, Decimal]] = defaultdict(lambda: defaultdict(Decimal))
    for sid, pid, q in db.execute(select(m.SaleItem.sale_id, m.SaleItem.product_id, m.SaleItem.quantity)):
        items_by_sale[sid][pid] += _d(q)

    sale_mismatch = []
    for sid, s in sales.items():
        items = items_by_sale.get(sid, {})
        mvs = mv_by_sale.get(sid, {})
        zero = s.status in ("cancelled", "order")
        for pid in set(items) | set(mvs):
            p = products.get(pid)
            if p is not None and is_service_product(p):
                continue
            expected = Decimal(0) if zero else -items.get(pid, Decimal(0))
            actual = mvs.get(pid, Decimal(0))
            if abs(expected - actual) > TOL:
                sale_mismatch.append({
                    "sale_id": sid, "status": s.status, "product_id": pid,
                    "name": p.name if p else f"#{pid}", "unit": p.unit if p else "",
                    "chekda": _q(items.get(pid, Decimal(0))),
                    "ombordan_chiqqan": _q(-actual), "kutilgan": _q(-expected),
                    "date": s.created_at.isoformat() if s.created_at else None,
                })
    orphans = [{"sale_id": sid, "product_id": pid, "qty": _q(q)}
               for sid, per in mv_by_sale.items() if sid not in sales for pid, q in per.items()]

    # 3. Shubhali xaridlar
    suspicious = []
    for mv in db.scalars(select(m.StockMovement).where(m.StockMovement.kind == m.MV_PURCHASE)
                         .order_by(m.StockMovement.id.desc())):
        p = products.get(mv.product_id)
        why = []
        if _d(mv.qty_delta) <= 0:
            why.append("miqdori 0 yoki manfiy")
        if mv.unit_cost is None or _d(mv.unit_cost) <= 0:
            why.append("xarid narxi kiritilmagan")
        if p is None:
            why.append("mahsulot bazada yo'q")
        elif p.deleted_at is not None or not p.is_active:
            why.append("mahsulot o'chirilgan")
        if why:
            suspicious.append({"movement_id": mv.id, "name": p.name if p else f"#{mv.product_id}",
                               "qty": _q(_d(mv.qty_delta)), "unit": p.unit if p else "",
                               "supplier": mv.supplier, "date": mv.created_at.isoformat() if mv.created_at else None,
                               "sabab": ", ".join(why)})

    ok = not (stock_mismatch or sale_mismatch or orphans or negative)
    summary = {
        "mahsulotlar": len(rows),
        "qoldiq_farqi": len(stock_mismatch), "chek_farqi": len(sale_mismatch), "egasiz_harakat": len(orphans),
        "shubhali_xarid": len(suspicious), "manfiy_qoldiq": len(negative), "hammasi_togri": ok,
    }
    return {
        "summary": summary,
        "stock_mismatch": stock_mismatch[:max_items],
        "sale_mismatch": sale_mismatch[:max_items],
        "orphan_movements": orphans[:max_items],
        "suspicious_purchases": suspicious[:max_items],
        "negative_stock": negative[:max_items],
        "products": rows,
        "note": "Miqdorlar har mahsulotning o'z birligida (m2, dona, kg); turli birliklar qo'shilmaydi.",
    }
