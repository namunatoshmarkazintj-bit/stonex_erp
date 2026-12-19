from decimal import Decimal

from sqlalchemy import case, func, insert, select, update
from sqlalchemy.orm import Session
from sqlalchemy.orm.attributes import set_committed_value

from ..models import MV_SALE, StockMovement, Product
from ..units import q3


def get_stock(db: Session, product_id: int) -> Decimal:
    st = db.scalar(select(Product.stock).where(Product.id == product_id))
    if st is not None:
        return q3(st)
    total = db.scalar(
        select(func.coalesce(func.sum(StockMovement.qty_delta), 0)).where(
            StockMovement.product_id == product_id
        )
    )
    return q3(total or 0)


def stock_map(db: Session) -> dict[int, Decimal]:
    rows = db.execute(select(Product.id, Product.stock)).all()
    has_values = any(st is not None for _, st in rows)
    if has_values:
        return {pid: q3(st or 0) for pid, st in rows}
    rows = db.execute(
        select(StockMovement.product_id, func.sum(StockMovement.qty_delta)).group_by(
            StockMovement.product_id
        )
    ).all()
    return {pid: q3(total or 0) for pid, total in rows}


def lock_products(db: Session, product_ids) -> dict[int, Product]:
    """Mahsulotlarni bitta so'rovda qulflab, eng so'nggi holatini o'qiydi.
    id tartibida qulflash bir vaqtdagi savdolarning o'zaro tiqilishini (deadlock) kamaytiradi."""
    stmt = (
        select(Product)
        .where(Product.id.in_(set(product_ids)))
        .order_by(Product.id)
        .with_for_update()
        .execution_options(populate_existing=True)
    )
    return {p.id: p for p in db.scalars(stmt)}


def add_sale_movements(db: Session, lines, *, sale_id: int, user_id: int) -> None:
    """Savdo chiqimlari: (qulflangan mahsulot, miqdor) ro'yxatini 2 ta so'rovda yozadi."""
    totals: dict[int, Decimal] = {}
    products: dict[int, Product] = {}
    rows = []
    for product, qty in lines:
        qty = q3(qty)
        products[product.id] = product
        totals[product.id] = totals.get(product.id, Decimal(0)) + qty
        rows.append(dict(product_id=product.id, qty_delta=-qty, kind=MV_SALE,
                         ref_type="sale", ref_id=sale_id, created_by=user_id))
    db.execute(insert(StockMovement), rows)
    db.execute(
        update(Product)
        .where(Product.id.in_(totals))
        .values(stock=func.coalesce(Product.stock, 0) - case(totals, value=Product.id))
        .execution_options(synchronize_session=False)
    )
    for pid, total in totals.items():
        set_committed_value(products[pid], "stock", q3((products[pid].stock or Decimal(0)) - total))


def add_movement(db: Session, *, product_id, qty_delta, kind, ref_type=None, ref_id=None,
                 note=None, user_id=None) -> StockMovement:
    delta = q3(qty_delta)
    mv = StockMovement(product_id=product_id, qty_delta=delta, kind=kind,
                       ref_type=ref_type, ref_id=ref_id, note=note, created_by=user_id)
    db.add(mv)
    db.execute(
        update(Product)
        .where(Product.id == product_id)
        .values(stock=func.coalesce(Product.stock, 0) + delta)
    )
    return mv
