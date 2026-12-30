"""AI Reklama Studio: katalog, tayyor mahsulotlar, AI interyer dizayner, galereya, mijozlar va reklama."""
from __future__ import annotations

from .. import brand
import json
import os
import uuid
from decimal import Decimal
from pathlib import Path

from fastapi import APIRouter, Depends, File, HTTPException, Query, UploadFile
from sqlalchemy import select
from sqlalchemy.orm import Session

from .. import models as m
from .. import roles
from ..database import get_db
from ..deps import get_current_user, require_roles
from ..schemas import (
    SaleIn,
    SaleItemIn,
    StudioCatalogItemOut,
    StudioCreateSaleIn,
    StudioDashboardOut,
    StudioDesignOut,
    StudioDesignUpdateIn,
    StudioFinishedProductIn,
    StudioFinishedProductOut,
    StudioGenerateIn,
    StudioPlacementIn,
    StudioPlacementOut,
    StudioProductMetaIn,
    StudioSettingsOut,
)
from ..services.ai_studio import build_professional_prompt, get_ai_provider
from ..services.sales import create_sale
from ..services.stock import stock_map

def _studio_enabled() -> None:
    """Studiya o'chirilgan brendda (Kafel) barcha /studio yo'llari yopiq: tashqi AI xizmatiga hech narsa ketmaydi."""
    if not getattr(brand, "STUDIO_ENABLED", True):
        raise HTTPException(404, "Not Found")


router = APIRouter(prefix="/studio", tags=["studio"], dependencies=[Depends(_studio_enabled)])

STUDIO_UPLOADS = Path(__file__).resolve().parent.parent.parent / "uploads" / "studio"
ALLOWED_FOLDERS = {"products", "rooms", "finished", "posters"}
for _f in ALLOWED_FOLDERS:
    (STUDIO_UPLOADS / _f).mkdir(parents=True, exist_ok=True)

READ_ROLES = (roles.MASTER, roles.ADMIN, roles.HEAD, roles.CASHIER, roles.FOREMAN, roles.WORKER, roles.STUDIO)
DESIGN_ROLES = (roles.MASTER, roles.ADMIN, roles.HEAD, roles.CASHIER, roles.FOREMAN, roles.STUDIO)
CATALOG_ROLES = (roles.MASTER, roles.ADMIN, roles.HEAD, roles.FOREMAN)
SALE_ROLES = (roles.MASTER, roles.ADMIN, roles.HEAD, roles.CASHIER)


def _json_list(raw: str | None) -> list:
    if not raw:
        return []
    try:
        val = json.loads(raw)
        return val if isinstance(val, list) else []
    except Exception:
        return []


def _format_dims(p: m.Product) -> str | None:
    parts = []
    if p.tile_length and p.tile_width:
        l_val = int(p.tile_length) if p.tile_length == int(p.tile_length) else float(p.tile_length)
        w_val = int(p.tile_width) if p.tile_width == int(p.tile_width) else float(p.tile_width)
        parts.append(f"{l_val}x{w_val} sm")
    if p.thickness:
        t_val = int(p.thickness) if p.thickness == int(p.thickness) else float(p.thickness)
        parts.append(f"qalinlik {t_val} sm")
    return " • ".join(parts) if parts else None


def _validate_image(file: UploadFile) -> tuple[bytes, str]:
    data = file.file.read(10 * 1024 * 1024 + 1)
    if len(data) > 10 * 1024 * 1024:
        raise HTTPException(413, "Rasm hajmi 10 MB dan oshmasligi kerak")
    if not data:
        raise HTTPException(400, "Bo'sh fayl yuklandi")
    is_jpg = data.startswith(b"\xff\xd8\xff")
    is_png = data.startswith(b"\x89PNG\r\n\x1a\n")
    is_webp = data[:4] == b"RIFF" and data[8:12] == b"WEBP"
    if not (is_jpg or is_png or is_webp):
        raise HTTPException(400, "Faqat PNG, JPG, JPEG yoki WEBP formatidagi rasm yuklash mumkin")
    ext = ".png" if is_png else (".webp" if is_webp else ".jpg")
    return data, ext


def _catalog_item_out(p: m.Product, meta: m.StudioProductMeta | None, qty: Decimal) -> StudioCatalogItemOut:
    return StudioCatalogItemOut(
        product_id=p.id,
        name=p.name,
        sku=p.sku,
        qr_code=p.qr_code,
        category=p.category,
        dimensions=_format_dims(p),
        price=p.price or Decimal(0),
        unit=p.unit,
        color=p.color,
        material_type=(meta.material_type if meta and meta.material_type else p.category),
        short_description=meta.short_description if meta else None,
        stock=qty,
        image_url=p.image_url,
        front_image_url=(meta.front_image_url if meta and meta.front_image_url else p.image_url),
        back_image_url=meta.back_image_url if meta else None,
        side_image_url=meta.side_image_url if meta else None,
        extra_images=[str(x) for x in _json_list(meta.extra_images_json if meta else None)],
    )


def _finished_out(f: m.StudioFinishedProduct) -> StudioFinishedProductOut:
    return StudioFinishedProductOut(
        id=f.id,
        name=f.name,
        category=f.category,
        material_used=f.material_used,
        images=[str(x) for x in _json_list(f.images_json)],
        description=f.description,
        price=f.price or Decimal(0),
        pricing_method=f.pricing_method,
        production_info=f.production_info,
        created_at=f.created_at,
        updated_at=f.updated_at,
    )


def _design_out(d: m.StudioDesign) -> StudioDesignOut:
    raw_places = _json_list(d.placements_json)
    places = [StudioPlacementOut(**p) for p in raw_places if isinstance(p, dict)]
    return StudioDesignOut(
        id=d.id,
        title=d.title,
        room_type=d.room_type,
        original_image_url=d.original_image_url,
        result_image_url=d.result_image_url,
        ad_poster_url=d.ad_poster_url,
        prompt_used=d.prompt_used,
        ai_provider=d.ai_provider,
        ai_status=d.ai_status,
        ai_message=d.ai_message,
        placements=places,
        estimated_total=d.estimated_total or Decimal(0),
        customer_id=d.customer_id,
        customer_name=d.customer_name,
        customer_phone=d.customer_phone,
        notes=d.notes,
        order_status=d.order_status,
        sale_id=d.sale_id,
        created_by_name=d.created_by_name,
        created_at=d.created_at,
        updated_at=d.updated_at,
    )


def _enrich_placements(db: Session, items: list[StudioPlacementIn]) -> tuple[list[dict], Decimal]:
    if not items:
        return [], Decimal(0)
    prod_ids = list({i.product_id for i in items})
    prods = {p.id: p for p in db.scalars(select(m.Product).where(m.Product.id.in_(prod_ids))).all()}
    metas = {
        mt.product_id: mt
        for mt in db.scalars(select(m.StudioProductMeta).where(m.StudioProductMeta.product_id.in_(prod_ids))).all()
    }
    enriched: list[dict] = []
    total = Decimal(0)
    for item in items:
        p = prods.get(item.product_id)
        if p is None:
            raise HTTPException(404, f"Mahsulot topilmadi (ID: {item.product_id})")
        meta = metas.get(p.id)
        qty = item.quantity if item.quantity > 0 else item.area_m2
        unit_price = p.price or Decimal(0)
        subtotal = (unit_price * qty) + (item.extra_service_cost or Decimal(0))
        total += subtotal
        ref_url = (meta.front_image_url if meta and meta.front_image_url else p.image_url) or ""
        enriched.append(
            {
                "product_id": p.id,
                "product_name": p.name,
                "product_code": p.sku or p.qr_code or "",
                "material_type": (meta.material_type if meta and meta.material_type else p.category) or "",
                "color": p.color or "",
                "dimensions": _format_dims(p) or "",
                "zone": item.zone,
                "unit": p.unit,
                "unit_price": float(unit_price),
                "area_m2": float(item.area_m2),
                "quantity": float(qty),
                "extra_service_cost": float(item.extra_service_cost or Decimal(0)),
                "subtotal": float(round(subtotal, 2)),
                "reference_image_url": ref_url,
            }
        )
    return enriched, round(total, 2)


@router.post("/upload-image")
def upload_studio_image(
    folder: str = Query("rooms"),
    file: UploadFile = File(...),
    _: m.User = Depends(require_roles(*DESIGN_ROLES)),
):
    """Xona, mahsulot (front/back/side), tayyor mahsulot yoki reklama poster rasmini yuklash."""
    if folder not in ALLOWED_FOLDERS:
        raise HTTPException(400, "Noto'g'ri papka turi")
    data, ext = _validate_image(file)
    filename = f"{folder}_{uuid.uuid4().hex[:12]}{ext}"
    dest = STUDIO_UPLOADS / folder / filename
    dest.write_bytes(data)
    return {"image_url": f"/uploads/studio/{folder}/{filename}"}


@router.get("/dashboard", response_model=StudioDashboardOut)
def studio_dashboard(
    db: Session = Depends(get_db),
    _: m.User = Depends(require_roles(*READ_ROLES)),
):
    prods = db.scalars(
        select(m.Product).where(m.Product.is_active == True, m.Product.deleted_at.is_(None))  # noqa: E712
    ).all()
    metas = db.scalars(select(m.StudioProductMeta)).all()
    with_3d = sum(
        1 for mt in metas if mt.front_image_url and mt.back_image_url and mt.side_image_url
    )
    finished_cnt = len(
        db.scalars(select(m.StudioFinishedProduct).where(m.StudioFinishedProduct.is_active == True)).all()  # noqa: E712
    )
    designs = db.scalars(select(m.StudioDesign).order_by(m.StudioDesign.created_at.desc())).all()
    completed_ai = sum(1 for d in designs if d.ai_status == "completed")
    linked_cust = sum(1 for d in designs if d.customer_id is not None or (d.customer_name or "").strip())
    posters_cnt = sum(1 for d in designs if (d.ad_poster_url or "").strip())
    provider = get_ai_provider()
    return StudioDashboardOut(
        catalog_count=len(prods),
        with_3d_views_count=with_3d,
        finished_products_count=finished_cnt,
        designs_count=len(designs),
        completed_ai_count=completed_ai,
        linked_customers_count=linked_cust,
        ad_posters_count=posters_cnt,
        ai_configured=provider.is_configured(),
        recent_designs=[_design_out(d) for d in designs[:6]],
    )


@router.get("/catalog", response_model=list[StudioCatalogItemOut])
def list_studio_catalog(
    q: str | None = None,
    category: str | None = None,
    db: Session = Depends(get_db),
    _: m.User = Depends(require_roles(*READ_ROLES)),
):
    stmt = (
        select(m.Product)
        .where(m.Product.is_active == True, m.Product.deleted_at.is_(None))  # noqa: E712
        .order_by(m.Product.id.desc())
    )
    prods = db.scalars(stmt).all()
    metas = {mt.product_id: mt for mt in db.scalars(select(m.StudioProductMeta)).all()}
    smap = stock_map(db)

    out: list[StudioCatalogItemOut] = []
    q_low = (q or "").strip().lower()
    cat_low = (category or "").strip().lower()
    for p in prods:
        if (p.category or "").strip().lower() == "xizmat":
            continue
        meta = metas.get(p.id)
        item = _catalog_item_out(p, meta, smap.get(p.id, Decimal(0)))
        if cat_low and cat_low != "barchasi" and (item.category or "").lower() != cat_low:
            continue
        if q_low:
            hay = f"{item.name} {item.sku or ''} {item.qr_code or ''} {item.category or ''} {item.color or ''} {item.material_type or ''}".lower()
            if q_low not in hay:
                continue
        out.append(item)
    return out


@router.put("/catalog/{product_id}", response_model=StudioCatalogItemOut)
def update_studio_catalog_meta(
    product_id: int,
    data: StudioProductMetaIn,
    db: Session = Depends(get_db),
    _: m.User = Depends(require_roles(*CATALOG_ROLES)),
):
    p = db.get(m.Product, product_id)
    if p is None or not p.is_active:
        raise HTTPException(404, "Mahsulot topilmadi")
    meta = db.get(m.StudioProductMeta, product_id)
    if meta is None:
        meta = m.StudioProductMeta(product_id=product_id)
        db.add(meta)
    meta.material_type = data.material_type
    meta.short_description = data.short_description
    meta.front_image_url = data.front_image_url
    meta.back_image_url = data.back_image_url
    meta.side_image_url = data.side_image_url
    meta.extra_images_json = json.dumps(data.extra_images, ensure_ascii=False)
    # Agar mahsulotning asosiy rasmi bo'sh bo'lsa, front_image_url bilan ham boyitamiz
    if not p.image_url and data.front_image_url:
        p.image_url = data.front_image_url
    db.commit()
    db.refresh(meta)
    smap = stock_map(db)
    return _catalog_item_out(p, meta, smap.get(p.id, Decimal(0)))


@router.get("/finished", response_model=list[StudioFinishedProductOut])
def list_finished_products(
    category: str | None = None,
    q: str | None = None,
    db: Session = Depends(get_db),
    _: m.User = Depends(require_roles(*READ_ROLES)),
):
    stmt = (
        select(m.StudioFinishedProduct)
        .where(m.StudioFinishedProduct.is_active == True)  # noqa: E712
        .order_by(m.StudioFinishedProduct.id.desc())
    )
    if category and category != "Barchasi":
        stmt = stmt.where(m.StudioFinishedProduct.category == category)
    rows = db.scalars(stmt).all()
    q_low = (q or "").strip().lower()
    if q_low:
        rows = [
            r for r in rows
            if q_low in f"{r.name} {r.category} {r.material_used or ''} {r.description or ''}".lower()
        ]
    return [_finished_out(r) for r in rows]


@router.post("/finished", response_model=StudioFinishedProductOut, status_code=201)
def create_finished_product(
    data: StudioFinishedProductIn,
    db: Session = Depends(get_db),
    user: m.User = Depends(require_roles(*CATALOG_ROLES)),
):
    f = m.StudioFinishedProduct(
        name=data.name.strip(),
        category=data.category.strip(),
        material_used=data.material_used,
        images_json=json.dumps(data.images, ensure_ascii=False),
        description=data.description,
        price=data.price,
        pricing_method=data.pricing_method,
        production_info=data.production_info,
        created_by=user.id,
    )
    db.add(f)
    db.commit()
    db.refresh(f)
    return _finished_out(f)


@router.patch("/finished/{item_id}", response_model=StudioFinishedProductOut)
def update_finished_product(
    item_id: int,
    data: StudioFinishedProductIn,
    db: Session = Depends(get_db),
    _: m.User = Depends(require_roles(*CATALOG_ROLES)),
):
    f = db.get(m.StudioFinishedProduct, item_id)
    if f is None or not f.is_active:
        raise HTTPException(404, "Tayyor mahsulot topilmadi")
    f.name = data.name.strip()
    f.category = data.category.strip()
    f.material_used = data.material_used
    f.images_json = json.dumps(data.images, ensure_ascii=False)
    f.description = data.description
    f.price = data.price
    f.pricing_method = data.pricing_method
    f.production_info = data.production_info
    db.commit()
    db.refresh(f)
    return _finished_out(f)


@router.delete("/finished/{item_id}")
def delete_finished_product(
    item_id: int,
    db: Session = Depends(get_db),
    _: m.User = Depends(require_roles(*CATALOG_ROLES)),
):
    f = db.get(m.StudioFinishedProduct, item_id)
    if f is None:
        raise HTTPException(404, "Tayyor mahsulot topilmadi")
    f.is_active = False
    db.commit()
    return {"status": "ok"}


@router.get("/designs", response_model=list[StudioDesignOut])
def list_designs(
    q: str | None = None,
    room_type: str | None = None,
    order_status: str | None = None,
    customer_id: int | None = None,
    db: Session = Depends(get_db),
    _: m.User = Depends(require_roles(*READ_ROLES)),
):
    stmt = select(m.StudioDesign).order_by(m.StudioDesign.created_at.desc(), m.StudioDesign.id.desc())
    if room_type and room_type != "Barchasi":
        stmt = stmt.where(m.StudioDesign.room_type == room_type)
    if order_status and order_status != "Barchasi":
        stmt = stmt.where(m.StudioDesign.order_status == order_status)
    if customer_id is not None:
        stmt = stmt.where(m.StudioDesign.customer_id == customer_id)
    rows = db.scalars(stmt).all()
    q_low = (q or "").strip().lower()
    if q_low:
        rows = [
            d for d in rows
            if q_low in f"{d.title} {d.room_type} {d.customer_name or ''} {d.customer_phone or ''} {d.placements_json or ''}".lower()
        ]
    return [_design_out(d) for d in rows]


@router.post("/designs/generate", response_model=StudioDesignOut, status_code=201)
def generate_design(
    data: StudioGenerateIn,
    db: Session = Depends(get_db),
    user: m.User = Depends(require_roles(*DESIGN_ROLES)),
):
    if not data.original_image_url.strip():
        raise HTTPException(400, "Xonaning rasmini yuklash shart")
    enriched, est_total = _enrich_placements(db, data.placements)
    prompt = build_professional_prompt(data.room_type, enriched, data.notes)
    provider = get_ai_provider()
    ai_res = provider.generate_interior(
        room_image_url=data.original_image_url,
        room_type=data.room_type,
        placements=enriched,
        prompt=prompt,
    )

    cust_name = data.customer_name
    cust_phone = data.customer_phone
    if data.customer_id is not None:
        cust = db.get(m.Customer, data.customer_id)
        if cust:
            cust_name = cust_name or cust.name
            cust_phone = cust_phone or cust.phone

    title = (data.title or "").strip() or f"{data.room_type} — {enriched[0]['product_name'] if enriched else 'AI Dizayn'}"
    design = m.StudioDesign(
        title=title[:160],
        room_type=data.room_type,
        original_image_url=data.original_image_url.strip(),
        result_image_url=ai_res.result_image_url,
        prompt_used=ai_res.prompt_used,
        ai_provider=ai_res.provider,
        ai_status=ai_res.status,
        ai_message=ai_res.message,
        placements_json=json.dumps(enriched, ensure_ascii=False),
        estimated_total=est_total,
        customer_id=data.customer_id,
        customer_name=cust_name,
        customer_phone=cust_phone,
        notes=data.notes,
        order_status="new",
        created_by=user.id,
        created_by_name=user.full_name or user.username,
    )
    db.add(design)
    db.commit()
    db.refresh(design)
    return _design_out(design)


@router.post("/designs/{design_id}/regenerate", response_model=StudioDesignOut)
def regenerate_design(
    design_id: int,
    db: Session = Depends(get_db),
    _: m.User = Depends(require_roles(*DESIGN_ROLES)),
):
    design = db.get(m.StudioDesign, design_id)
    if design is None:
        raise HTTPException(404, "Dizayn topilmadi")
    placements = _json_list(design.placements_json)
    prompt = build_professional_prompt(design.room_type, placements, design.notes)
    provider = get_ai_provider()
    ai_res = provider.generate_interior(
        room_image_url=design.original_image_url,
        room_type=design.room_type,
        placements=placements,
        prompt=prompt,
    )
    design.prompt_used = ai_res.prompt_used
    design.ai_provider = ai_res.provider
    design.ai_status = ai_res.status
    design.ai_message = ai_res.message
    if ai_res.result_image_url:
        design.result_image_url = ai_res.result_image_url
    db.commit()
    db.refresh(design)
    return _design_out(design)


@router.patch("/designs/{design_id}", response_model=StudioDesignOut)
def update_design(
    design_id: int,
    data: StudioDesignUpdateIn,
    db: Session = Depends(get_db),
    _: m.User = Depends(require_roles(*DESIGN_ROLES)),
):
    design = db.get(m.StudioDesign, design_id)
    if design is None:
        raise HTTPException(404, "Dizayn topilmadi")
    if data.title is not None and data.title.strip():
        design.title = data.title.strip()[:160]
    if data.customer_id is not None:
        design.customer_id = data.customer_id
        cust = db.get(m.Customer, data.customer_id)
        if cust:
            design.customer_name = data.customer_name or cust.name
            design.customer_phone = data.customer_phone or cust.phone
    if data.customer_name is not None:
        design.customer_name = data.customer_name
    if data.customer_phone is not None:
        design.customer_phone = data.customer_phone
    if data.notes is not None:
        design.notes = data.notes
    if data.order_status is not None:
        design.order_status = data.order_status
    if data.ad_poster_url is not None:
        design.ad_poster_url = data.ad_poster_url
    if data.placements is not None:
        enriched, est_total = _enrich_placements(db, data.placements)
        design.placements_json = json.dumps(enriched, ensure_ascii=False)
        design.estimated_total = est_total
    db.commit()
    db.refresh(design)
    return _design_out(design)


@router.delete("/designs/{design_id}")
def delete_design(
    design_id: int,
    db: Session = Depends(get_db),
    _: m.User = Depends(require_roles(*CATALOG_ROLES)),
):
    design = db.get(m.StudioDesign, design_id)
    if design is None:
        raise HTTPException(404, "Dizayn topilmadi")
    db.delete(design)
    db.commit()
    return {"status": "ok"}


@router.post("/designs/{design_id}/create-sale", response_model=StudioDesignOut)
def create_sale_from_design(
    design_id: int,
    data: StudioCreateSaleIn,
    db: Session = Depends(get_db),
    user: m.User = Depends(require_roles(*SALE_ROLES)),
):
    design = db.get(m.StudioDesign, design_id)
    if design is None:
        raise HTTPException(404, "Dizayn topilmadi")
    if design.sale_id is not None:
        raise HTTPException(400, f"Bu dizayn uchun sotuv allaqachon yaratilgan (#{design.sale_id})")
    placements = _json_list(design.placements_json)
    if not placements:
        raise HTTPException(400, "Sotuv yaratish uchun dizaynda kamida 1 ta mahsulot tanlangan bo'lishi kerak")

    sale_items: list[SaleItemIn] = []
    for p in placements:
        qty = Decimal(str(p.get("quantity") or p.get("area_m2") or 1))
        if qty <= 0:
            qty = Decimal(1)
        sale_items.append(
            SaleItemIn(
                product_id=int(p["product_id"]),
                quantity=qty,
                unit_price=Decimal(str(p.get("unit_price") or 0)),
                cut_spec=f"AI Dizayn #{design.id} ({p.get('zone', '')})",
            )
        )

    sale_in = SaleIn(
        customer_id=design.customer_id,
        items=sale_items,
        paid_amount=data.paid,
        payment_method=data.payment_method,
        note=data.note or f"AI Reklama Studio dizayni #{design.id}: {design.title}",
        status="order",
    )
    sale = create_sale(db, user, sale_in)
    design.sale_id = sale.id
    design.order_status = "ordered"
    db.commit()
    db.refresh(design)
    return _design_out(design)


@router.get("/settings", response_model=StudioSettingsOut)
def get_studio_settings(
    db: Session = Depends(get_db),
    _: m.User = Depends(require_roles(*READ_ROLES)),
):
    provider = get_ai_provider()
    phone_row = db.get(m.AppSetting, "studio_company_phone")
    name_row = db.get(m.AppSetting, "studio_company_name")
    return StudioSettingsOut(
        ai_configured=provider.is_configured(),
        ai_provider=provider.name,
        ai_model=os.getenv("GEMINI_IMAGE_MODEL", "gemini-2.5-flash-image"),
        company_phone=phone_row.value if phone_row else "+998 90 000 00 00",
        company_name=name_row.value if name_row else brand.COMPANY_SHORT,
    )


@router.put("/settings", response_model=StudioSettingsOut)
def update_studio_settings(
    company_name: str = Query(brand.COMPANY_SHORT),
    company_phone: str = Query("+998 90 000 00 00"),
    db: Session = Depends(get_db),
    _: m.User = Depends(require_roles(*CATALOG_ROLES)),
):
    for k, v in (("studio_company_name", company_name.strip()), ("studio_company_phone", company_phone.strip())):
        row = db.get(m.AppSetting, k)
        if row is None:
            db.add(m.AppSetting(key=k, value=v))
        else:
            row.value = v
    db.commit()
    return get_studio_settings(db=db, _=_)
