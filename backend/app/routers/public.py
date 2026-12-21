"""Mijozlar sayti uchun ochiq katalog: parolsiz va faqat o'qish uchun.

Narx, tannarx, ombor miqdori, ta'minotchi kabi ichki ma'lumotlar bu yerda YO'Q:
faqat nom, kod, tur, o'lcham, rasm va «bor / tugagan» belgisi beriladi.
"""
import json
import time
from decimal import Decimal

from fastapi import APIRouter, Depends, HTTPException, Response
from pydantic import BaseModel
from sqlalchemy import select
from sqlalchemy.orm import Session

from .. import models as m
from ..database import get_db
from ..services.stock import stock_map

router = APIRouter(prefix="/public", tags=["public"])

_HIDDEN_CATEGORIES = {"xizmat", "xizmatlar"}
_CACHE_SECONDS = 60
_cache: dict = {"at": 0.0, "items": None}


class PublicProduct(BaseModel):
    id: int
    name: str
    sku: str | None = None
    category: str | None = None
    color: str | None = None
    unit: str
    thickness: float | None = None
    tile_length: float | None = None
    tile_width: float | None = None
    box_pieces: int | None = None
    box_m2: float | None = None
    description: str | None = None
    image_url: str | None = None
    images: list[str] = []
    in_stock: bool


def _num(v) -> float | None:
    return float(v) if v is not None else None


def _images(p: m.Product, meta) -> list[str]:
    out: list[str] = []
    candidates = [meta.front_image_url if meta else None, p.image_url,
                  meta.back_image_url if meta else None, meta.side_image_url if meta else None]
    if meta and meta.extra_images_json:
        try:
            candidates += [str(x) for x in json.loads(meta.extra_images_json) or []]
        except (ValueError, TypeError):
            pass
    for url in candidates:
        url = (url or "").strip()
        # Faqat server yoki internetdagi rasmlar; telefondagi lokal fayl yo'llari emas
        if url and url not in out and (url.startswith("/uploads/") or url.startswith("https://")):
            out.append(url)
    return out


def _build(db: Session) -> list[PublicProduct]:
    metas = {}
    if hasattr(m, "StudioProductMeta"):
        metas = {x.product_id: x for x in db.scalars(select(m.StudioProductMeta))}
    stocks = stock_map(db)
    items = []
    for p in db.scalars(select(m.Product).where(m.Product.is_active.is_(True), m.Product.deleted_at.is_(None))
                        .order_by(m.Product.name)):
        if (p.category or "").strip().lower() in _HIDDEN_CATEGORIES:
            continue
        meta = metas.get(p.id)
        imgs = _images(p, meta)
        items.append(PublicProduct(
            id=p.id, name=p.name, sku=p.sku, category=p.category, color=p.color, unit=p.unit,
            thickness=_num(p.thickness), tile_length=_num(p.tile_length), tile_width=_num(p.tile_width),
            box_pieces=p.box_pieces, box_m2=_num(p.box_m2),
            description=(meta.short_description if meta else None) or None,
            image_url=imgs[0] if imgs else None, images=imgs,
            in_stock=stocks.get(p.id, Decimal(0)) > 0,
        ))
    return items


def _catalog(db: Session) -> list[PublicProduct]:
    now = time.monotonic()
    if _cache["items"] is None or now - _cache["at"] > _CACHE_SECONDS:
        _cache["items"], _cache["at"] = _build(db), now
    return _cache["items"]


@router.get("/catalog", response_model=list[PublicProduct])
def public_catalog(response: Response, db: Session = Depends(get_db)):
    response.headers["Cache-Control"] = f"public, max-age={_CACHE_SECONDS}"
    return _catalog(db)


@router.get("/catalog/{product_id}", response_model=PublicProduct)
def public_product(product_id: int, response: Response, db: Session = Depends(get_db)):
    response.headers["Cache-Control"] = f"public, max-age={_CACHE_SECONDS}"
    for item in _catalog(db):
        if item.id == product_id:
            return item
    raise HTTPException(404, "Mahsulot topilmadi")
