"""Mahsulot narxi va tannarxi o'zgarishlarini yozib borish."""
from decimal import Decimal

from sqlalchemy.orm import Session

from .. import models as m

TRACKED_FIELDS = ("price", "cost_price", "price_sort1", "price_sort1_5", "price_sort2")


def snapshot(product: m.Product) -> dict:
    return {f: getattr(product, f, None) for f in TRACKED_FIELDS}


def _dec(v):
    if v is None:
        return None
    return Decimal(str(v)).quantize(Decimal("0.01"))


def log_changes(db: Session, product: m.Product, before: dict, user: m.User | None, source: str) -> int:
    """`before` bilan hozirgi qiymatlarni solishtiradi va farqlarni tarixga yozadi."""
    count = 0
    for field, old in before.items():
        new = getattr(product, field, None)
        if _dec(old) == _dec(new):
            continue
        db.add(m.ProductPriceLog(
            product_id=product.id,
            product_name=product.name,
            field=field,
            old_value=_dec(old),
            new_value=_dec(new),
            source=source,
            user_id=user.id if user else None,
            user_name=(user.full_name or user.username) if user else None,
        ))
        count += 1
    return count
