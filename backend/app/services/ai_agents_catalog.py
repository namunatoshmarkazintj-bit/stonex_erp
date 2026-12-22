"""Mutaxassis agentlar (41 ta) — asosiy 9 agent bilan birga jami 50.

Har bir agent mavjud, sinalgan va FAQAT O'QIYDIGAN funksiyaga bog'langan:
  * ask      — Namuna AI savoli (NamunaAI.ask): foydalanuvchi roli bo'yicha ruxsat tekshiriladi;
  * insight  — ai_insights tekshiruvi (muammo, daraja, dalil, tavsiya);
  * predict  — ai_predictive prognozi (taxminiy, ishonchlilik darajasi bilan).
Hech bir agent bazani o'zgartirmaydi (can_mutate=False). Agentni foydalanuvchi, direktor yoki o'z bo'limining
boshlig'i (masalan ombor bo'limi agentlarini «warehouse») chaqira oladi; boshqa bo'lim agentlari chaqira olmaydi.
"""
from __future__ import annotations

from dataclasses import dataclass
from typing import Any

from sqlalchemy.orm import Session

from .. import models as m


@dataclass(frozen=True)
class Specialist:
    name: str
    title: str
    department: str  # bo'lim boshlig'i agent: warehouse | sales | finance | customer | production | operations
    kind: str  # ask | insight | predict
    target: str  # savol, tekshiruv yoki prognoz funksiyasi nomi
    description: str
    keywords: tuple[str, ...] = ()


SPECIALISTS: list[Specialist] = [
    # --- Ombor bo'limi
    Specialist("low_stock", "Kam qolgan tovarlar agenti", "warehouse", "ask", "Qaysi tovar kam qoldi?",
               "Eng kam miqdordan past va tugagan tovarlar.", ("kam qol", "tugagan")),
    Specialist("stockout_risk", "Tugash xavfi agenti", "warehouse", "insight", "check_stock",
               "Qoldiq necha kunga yetishi (taxminiy) va qayta ishlab chiqarish / xarid tavsiyasi.", ("tugash", "yetadi")),
    Specialist("stock_value", "Ombor qiymati agenti", "warehouse", "ask", "Ombordagi mahsulotlar qiymati",
               "Ombordagi tovarlar tannarxda va sotuv narxida.", ("ombor qiymat",)),
    Specialist("stale_stock", "Turib qolgan tovar agenti", "warehouse", "ask", "Uzoq vaqtdan beri sotilmagan mahsulotlar",
               "Uzoq vaqt sotilmagan, puli omborda turgan tovarlar.", ("turib qol", "uzoq sotilma")),
    Specialist("unsold", "Sotilmagan tovarlar agenti", "warehouse", "ask", "Sotilmagan mahsulotlar",
               "Omborda bor, lekin hech sotilmagan mahsulotlar.", ("sotilmagan",)),
    Specialist("stock_ledger", "Qoldiq nazorati agenti", "warehouse", "insight", "check_stock_ledger",
               "Mahsulot qoldig'i kirim-chiqim tarixiga mosligini tekshiradi.", ("tafovut", "qoldiq farq")),
    Specialist("reorder_planner", "Zaxira rejalashtiruvchi agent", "warehouse", "predict", "forecast_stock_needed",
               "30 kunlik ehtiyoj uchun qancha tovar kerakligi (taxminiy).", ("zaxira reja", "qancha olib kel")),
    Specialist("catalog", "Katalog agenti", "warehouse", "ask", "Qanday mahsulot turlari bor?",
               "Mahsulot turlari, o'lchamlari, sortlari va pachkalari (bazadan jonli).", ("katalog", "mahsulot turlari")),
    Specialist("purchases", "Xaridlar agenti", "warehouse", "ask", "Xaridlar",
               "Ta'minotchilardan qilingan xaridlar.", ("xarid",)),
    Specialist("suppliers", "Ta'minotchilar agenti", "warehouse", "ask", "Ta'minotchiga qarzimiz",
               "Ta'minotchilarga to'lanmagan qarzimiz.", ("taminotchi", "postavshik")),
    # --- Savdo bo'limi
    Specialist("daily_sales", "Kunlik savdo agenti", "sales", "ask", "Bugungi savdo qancha?",
               "Bugungi savdo, to'langan va nasiyaga qolgan qism.", ("bugungi savdo",)),
    Specialist("top_products", "Ommabop tovarlar agenti", "sales", "ask", "Eng ko'p sotilgan mahsulotlar",
               "Eng ko'p sotilgan mahsulotlar (summa bo'yicha).", ("eng kop sotil", "ommabop")),
    Specialist("least_sold", "Kam sotilayotgan tovarlar agenti", "sales", "ask", "Eng kam sotilgan mahsulotlar",
               "Eng kam sotilgan mahsulotlar.", ("kam sotil",)),
    Specialist("sales_trend", "Savdo dinamikasi agenti", "sales", "insight", "check_sales_trend",
               "Savdo pasayishini oldingi davr bilan solishtiradi.", ("dinamika", "pasay")),
    Specialist("sales_why", "Savdo sababi agenti", "sales", "ask", "Nega savdo kamaydi?",
               "Savdo nega o'zgarganini mahsulot va mijozlar bo'yicha ko'rsatadi.", ("nega savdo",)),
    Specialist("orders", "Buyurtmalar agenti", "sales", "ask", "Buyurtmalar",
               "Hali topshirilmagan buyurtmalar.", ("buyurtma", "zakaz")),
    Specialist("cancelled", "Bekor qilingan cheklar agenti", "sales", "ask", "Bekor qilingan cheklar",
               "Bekor qilingan cheklar va sabablari.", ("bekor qilingan",)),
    Specialist("duplicates", "Takroriy amallar agenti", "sales", "insight", "check_duplicates",
               "Ikki marta yozilgan chek, to'lov, xarid va mijozlar.", ("takror", "dublikat")),
    Specialist("demand_forecast", "Talab prognozi agenti", "sales", "predict", "forecast_demand",
               "Mahsulotlarga kelgusi talab (taxminiy).", ("talab", "prognoz")),
    Specialist("seasonal", "Mavsumiylik agenti", "sales", "predict", "seasonal_demand_analysis",
               "Oylar kesimida mavsumiy talab.", ("mavsum",)),
    # --- Moliya bo'limi
    Specialist("cash_in", "Tushum agenti", "finance", "ask", "Bugungi tushum",
               "Kassaga kelgan pul (naqd, karta, bank) — tushum foyda emas.", ("tushum", "kassa")),
    Specialist("profit", "Foyda agenti", "finance", "ask", "Shu oydagi foyda",
               "Shu oydagi yalpi va sof foyda.", ("foyda",)),
    Specialist("product_profit", "Mahsulot foydasi agenti", "finance", "ask", "Qaysi mahsulotlar foydaliroq?",
               "Eng foydali mahsulotlar va marja.", ("foydali", "marja")),
    Specialist("expenses", "Xarajatlar agenti", "finance", "ask", "Xarajatlar",
               "Xarajatlar turlari bo'yicha.", ("xarajat",)),
    Specialist("expense_watch", "Xarajat nazorati agenti", "finance", "insight", "check_expenses",
               "Xarajatning keskin oshishini aniqlaydi.", ("xarajat oshdi", "keskin")),
    Specialist("refunds", "Qaytarilgan pul agenti", "finance", "ask", "Qaytarilgan pullar",
               "Mijozlarga qaytarilgan pul.", ("qaytarilgan", "vozvrat")),
    Specialist("calc_audit", "Hisob-kitob auditori", "finance", "insight", "check_calculations",
               "Chek summasi, to'lov, tannarx va qoldiqdagi hisob xatolari.", ("hisob xato", "audit")),
    Specialist("cashflow", "Pul oqimi agenti", "finance", "predict", "forecast_cashflow",
               "Kelgusi pul oqimi (taxminiy).", ("pul oqimi", "cashflow")),
    Specialist("daily_report", "Kunlik hisobot agenti", "finance", "ask", "Kunlik hisobot",
               "Savdo, tushum, xarajat, foyda, qarz, ombor va ishlab chiqarish — bir kunda.", ("kunlik hisobot",)),
    # --- Mijozlar bo'limi
    Specialist("debtors", "Qarzdorlar agenti", "customer", "ask", "Kim eng ko'p qarzdor?",
               "Qarzdor mijozlar va qarz summasi.", ("qarzdor",)),
    Specialist("overdue", "Muddati o'tgan qarz agenti", "customer", "insight", "check_debts",
               "Muddati o'tgan va muddatsiz eski nasiyalar.", ("muddati otgan",)),
    Specialist("debt_analyst", "Qarzdorlik tahlilchisi", "customer", "ask", "Qarzdorlik bo'yicha qanday muammolar bor?",
               "Qarz yoshi, eng katta qarzdorlar, telefonsiz va muddatsiz qarzlar.", ("qarz tahlil",)),
    Specialist("partial", "Qisman to'lov agenti", "customer", "ask", "Qisman to'langan cheklar",
               "Qisman to'langan cheklar.", ("qisman",)),
    Specialist("top_customers", "Yaxshi mijozlar agenti", "customer", "ask", "Eng yaxshi mijozlar",
               "Eng ko'p xarid qilgan mijozlar.", ("yaxshi mijoz", "doimiy mijoz")),
    Specialist("new_customers", "Yangi mijozlar agenti", "customer", "ask", "Oxirgi mijozlar",
               "Oxirgi qo'shilgan mijozlar.", ("yangi mijoz",)),
    Specialist("duplicate_customers", "Takroriy mijozlar agenti", "customer", "ask", "Takroriy mijozlar bormi",
               "Bir xil telefon yoki ism bilan qayta yozilgan mijozlar.", ("takroriy mijoz",)),
    Specialist("buying_habits", "Xarid odatlari agenti", "customer", "predict", "customer_buying_habits",
               "Mijozlarning xarid qilish odatlari va takroriy xaridlar.", ("odat",)),
    # --- Ishlab chiqarish va operatsiyalar
    Specialist("production_queue", "Ishlab chiqarish nazorati agenti", "production", "insight", "check_production",
               "Tasdiq kutayotgan va uzoq ochiq topshiriqlar, chiqindi ulushi.", ("topshiriq", "chiqindi")),
    Specialist("staff", "Xodimlar agenti", "operations", "ask", "Xodimlar",
               "Xodimlar ro'yxati (faqat rahbarlarga — rol tekshiriladi).", ("xodim",)),
    Specialist("attendance", "Davomat agenti", "operations", "ask", "Bugungi davomat",
               "Bugun kim keldi, kim kelmadi.", ("davomat",)),
    Specialist("deliveries", "Yetkazib berish agenti", "operations", "ask", "Yetkazishlar",
               "Yetkazib berishlar holati (yo'lda, yetkazilgan).", ("yetkaz", "dostavka")),
]

BY_NAME = {s.name: s for s in SPECIALISTS}
assert len(SPECIALISTS) == 41 and len(BY_NAME) == 41


def run(db: Session, user: m.User | None, spec: Specialist) -> dict[str, Any]:
    """Agentni ishga tushiradi (faqat o'qish). Natija: summary, rows, findings yoki prognoz."""
    if spec.kind == "ask":
        from .namuna_ai import NamunaAI
        out = NamunaAI(db, user=user).ask(spec.target, conversation_id=f"agent:{spec.name}")
        return {"summary": out["answer"], "rows": out["rows"][:20], "tool": out["tool"],
                "understood": out["understood"], "section": out["section"]}
    if spec.kind == "insight":
        from .ai_insights import Insights
        findings = [f.as_dict() for f in getattr(Insights(db), spec.target)()]
        crit = sum(1 for f in findings if f["severity"] == "critical")
        summary = (f"{len(findings)} ta masala topildi ({crit} ta jiddiy)." if findings
                   else "Bu yo'nalishda muammo topilmadi.")
        return {"summary": summary, "findings": findings[:20]}
    if spec.kind == "predict":
        from . import ai_predictive as pr
        fn = getattr(pr, spec.target)
        res = fn(db, None, None, "Dastur ishga tushganidan beri") if spec.target == "customer_buying_habits" else fn(db)
        return {"summary": res.get("answer") or res.get("summary") or "", "rows": (res.get("rows") or [])[:20],
                "refused": bool(res.get("refused"))}
    raise ValueError(f"Noma'lum agent turi: {spec.kind}")
