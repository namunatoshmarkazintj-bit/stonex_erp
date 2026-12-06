import json
from fastapi import APIRouter, Depends
from pydantic import BaseModel
from sqlalchemy.orm import Session
from sqlalchemy import select

from ..database import get_db
from ..deps import get_current_user, require_roles
from .. import roles
from .. import models as m

router = APIRouter(prefix="/settings", tags=["settings"])

DEFAULT_COMPANY_INFO = {
    "name": "NTJ — NAMUNA TOSH JILO",
    "business_type": "Tabiiy tosh va granit markazi",
    "address": "Namuna MFY, Sokin ko‘cha, 11-uy",
    "phones": [
        "+998 (90) 588-66-99",
        "+998 (50) 588-66-99",
        "+998 (50) 700-06-06",
    ],
}


class CompanyInfoIn(BaseModel):
    name: str = "NTJ — NAMUNA TOSH JILO"
    address: str = "Namuna MFY, Sokin ko‘cha, 11-uy"
    business_type: str = "Tabiiy tosh va granit markazi"
    phones: list[str] = [
        "+998 (90) 588-66-99",
        "+998 (50) 588-66-99",
        "+998 (50) 700-06-06",
    ]


SERVICE_PRICES_KEY = "stone_service_prices"
# Xizmatlar narxini belgilash oynasidagi narxlar (so'm)
SERVICE_PRICE_FIELDS = ("cut", "cut_meter", "cut_m2", "chamfer", "polish_granite", "polish_ceramics", "groove")


class ServicePricesIn(BaseModel):
    prices: dict[str, float]


def _load_service_prices(db: Session) -> dict[str, float]:
    setting = db.scalar(select(m.AppSetting).where(m.AppSetting.key == SERVICE_PRICES_KEY))
    if not setting or not setting.value:
        return {}
    try:
        data = json.loads(setting.value)
        return {k: float(v) for k, v in data.items() if k in SERVICE_PRICE_FIELDS}
    except Exception:
        return {}


@router.get("/service-prices")
def get_service_prices(db: Session = Depends(get_db), _: m.User = Depends(get_current_user)):
    """Kesish, faska, silliqlash va chizish narxlari (bo'sh bo'lsa ilova standart narxlarni ishlatadi)."""
    return {"prices": _load_service_prices(db)}


@router.post("/service-prices")
def update_service_prices(
    data: ServicePricesIn,
    db: Session = Depends(get_db),
    _: m.User = Depends(require_roles(roles.ADMIN)),
):
    """Xizmat narxlarini doimiy saqlash (faqat admin)."""
    from fastapi import HTTPException

    current = _load_service_prices(db)
    for key, value in data.prices.items():
        if key not in SERVICE_PRICE_FIELDS:
            continue
        if value is None or value < 0 or value > 1_000_000_000:
            raise HTTPException(400, f"Noto'g'ri narx: {key}")
        current[key] = round(float(value), 2)
    val = json.dumps(current, ensure_ascii=False)
    setting = db.scalar(select(m.AppSetting).where(m.AppSetting.key == SERVICE_PRICES_KEY))
    if not setting:
        db.add(m.AppSetting(key=SERVICE_PRICES_KEY, value=val))
    else:
        setting.value = val
    db.commit()
    return {"status": "ok", "prices": current}


@router.get("/company")
def get_company_info(db: Session = Depends(get_db)):
    """Korxona nomi, manzili va aloqa telefonlarini olish."""
    setting = db.scalar(select(m.AppSetting).where(m.AppSetting.key == "company_info"))
    if not setting or not setting.value:
        return DEFAULT_COMPANY_INFO
    try:
        return json.loads(setting.value)
    except Exception:
        return DEFAULT_COMPANY_INFO


@router.post("/company")
def update_company_info(
    data: CompanyInfoIn,
    db: Session = Depends(get_db),
    user: m.User = Depends(require_roles(roles.ADMIN)),
):
    """Korxona rekvizitlari va telefon raqamlarini yangilash (faqat admin)."""
    setting = db.scalar(select(m.AppSetting).where(m.AppSetting.key == "company_info"))
    payload = {
        "name": data.name.strip(),
        "address": data.address.strip(),
        "business_type": data.business_type.strip(),
        "phones": [p.strip() for p in data.phones if p.strip()],
    }
    val = json.dumps(payload, ensure_ascii=False)
    if not setting:
        setting = m.AppSetting(key="company_info", value=val)
        db.add(setting)
    else:
        setting.value = val
    db.commit()
    return {"status": "ok", "company": payload}


DEFAULT_ROLE_PERMISSIONS = {
    "admin": {
        "dashboard": True,
        "pos": True,
        "orders": True,
        "deliveries": True,
        "sales": True,
        "customers": True,
        "debts": True,
        "purchases": True,
        "finance": True,
        "products": True,
        "stock": True,
        "production": True,
        "users": True,
        "view_cost_price": True,
        "delete_products": True,
        "give_discount": True,
    },
    "boshliq": {
        "dashboard": True,
        "pos": True,
        "orders": True,
        "deliveries": True,
        "sales": True,
        "customers": True,
        "debts": True,
        "purchases": True,
        "finance": True,
        "products": True,
        "stock": True,
        "production": True,
        "users": True,
        "view_cost_price": True,
        "delete_products": False,
        "give_discount": True,
    },
    "kassir": {
        "dashboard": False,
        "pos": True,
        "orders": True,
        "deliveries": True,
        "sales": True,
        "customers": True,
        "debts": True,
        "purchases": True,
        "finance": True,
        "products": True,
        "stock": False,
        "production": False,
        "users": False,
        "view_cost_price": False,
        "delete_products": False,
        "give_discount": True,
    },
    "ish_boshqaruvchi": {
        "dashboard": False,
        "pos": False,
        "orders": False,
        "deliveries": False,
        "sales": False,
        "customers": False,
        "debts": False,
        "purchases": False,
        "finance": False,
        "products": False,
        "stock": True,
        "production": True,
        "users": False,
        "view_cost_price": False,
        "delete_products": False,
        "give_discount": False,
    },
    "haydovchi": {
        "dashboard": False,
        "pos": False,
        "orders": True,
        "deliveries": True,
        "sales": False,
        "customers": False,
        "debts": False,
        "purchases": False,
        "finance": False,
        "products": False,
        "stock": False,
        "production": False,
        "users": False,
        "view_cost_price": False,
        "delete_products": False,
        "give_discount": False,
    },
    "ishchi": {
        "dashboard": False,
        "pos": False,
        "orders": False,
        "deliveries": False,
        "sales": False,
        "customers": False,
        "debts": False,
        "purchases": False,
        "finance": False,
        "products": False,
        "stock": False,
        "production": True,
        "users": False,
        "view_cost_price": False,
        "delete_products": False,
        "give_discount": False,
    },
}


@router.get("/permissions")
def get_role_permissions(db: Session = Depends(get_db)):
    """Barcha rollar uchun ruxsatlar matritsasini olish."""
    setting = db.scalar(select(m.AppSetting).where(m.AppSetting.key == "role_permissions"))
    if not setting or not setting.value:
        return DEFAULT_ROLE_PERMISSIONS
    try:
        data = json.loads(setting.value)
        merged = {k: dict(v) for k, v in DEFAULT_ROLE_PERMISSIONS.items()}
        for r, perms in data.items():
            if r in merged:
                merged[r].update(perms)
            else:
                merged[r] = perms
        return merged
    except Exception:
        return DEFAULT_ROLE_PERMISSIONS


class PermissionsIn(BaseModel):
    permissions: dict


@router.post("/permissions")
def update_role_permissions(
    data: PermissionsIn,
    db: Session = Depends(get_db),
    user: m.User = Depends(get_current_user),
):
    """Rollar ruxsatlarini yangilash (faqat Master va Admin)."""
    setting = db.scalar(select(m.AppSetting).where(m.AppSetting.key == "role_permissions"))
    val = json.dumps(data.permissions, ensure_ascii=False)
    if not setting:
        setting = m.AppSetting(key="role_permissions", value=val)
        db.add(setting)
    else:
        setting.value = val
    db.commit()
    return {"status": "ok", "permissions": data.permissions}
