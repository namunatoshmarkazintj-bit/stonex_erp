"""Namuna Tosh Jilo ERP — Visual AI, OCR va Product Visual Intelligence (Phase 3)."""
from __future__ import annotations

from .. import brand
import base64
import io
import json
import os
import re
from decimal import Decimal
from pathlib import Path
from typing import Any

import httpx
from PIL import Image
from sqlalchemy import select
from sqlalchemy.orm import Session

from .. import models as m
from . import ai_tools as tools
from .namuna_ai import box_m2_of, qty_full, row, som


def norm(s: str) -> str:
    s = (s or "").lower()
    for ch in ("'", "‘", "’", "ʻ", "ʼ", "`"):
        s = s.replace(ch, "")
    return re.sub(r"\s+", " ", s).strip()
from .stock import stock_map

DOC_TYPES = {
    "product": "Mahsulot / kafel / marmar rasmi",
    "receipt": "Chek",
    "invoice": "Hisob-faktura",
    "payment": "To'lov hujjati",
    "warehouse": "Ombor hujjati",
    "label": "Mahsulot yorlig'i",
}

_COLOR_PALETTE = [
    ("oq", (240, 240, 240)),
    ("qora", (30, 30, 30)),
    ("kulrang", (140, 140, 140)),
    ("bej", (220, 200, 170)),
    ("jigarrang", (130, 85, 50)),
    ("oltin", (200, 165, 75)),
    ("ko'k", (60, 100, 170)),
    ("yashil", (65, 135, 85)),
]


def _gemini_key() -> str:
    return (os.getenv("GEMINI_API_KEY") or os.getenv("GOOGLE_API_KEY") or "").strip()


def _detect_mime(filename: str, data: bytes) -> str:
    ext = Path(filename or "").suffix.lower()
    if ext in (".jpg", ".jpeg"):
        return "image/jpeg"
    if ext == ".webp":
        return "image/webp"
    if data[:8] == b"\x89PNG\r\n\x1a\n":
        return "image/png"
    if data[:3] == b"\xff\xd8\xff":
        return "image/jpeg"
    if data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        return "image/webp"
    return "image/png"


def _analyze_image_bytes(data: bytes) -> dict[str, Any]:
    """Rasmning texnik va vizual xususiyatlarini (o'lcham, dominant rang, gistogramma) aniqlaydi."""
    try:
        img = Image.open(io.BytesIO(data)).convert("RGB")
        w, h = img.size
        small = img.resize((32, 32))
        pixels = list(small.getdata())
        avg_r = sum(p[0] for p in pixels) // len(pixels)
        avg_g = sum(p[1] for p in pixels) // len(pixels)
        avg_b = sum(p[2] for p in pixels) // len(pixels)
        best_color = min(
            _COLOR_PALETTE,
            key=lambda c: (c[1][0] - avg_r) ** 2 + (c[1][1] - avg_g) ** 2 + (c[1][2] - avg_b) ** 2,
        )[0]
        return {
            "width": w,
            "height": h,
            "dominant_color": best_color,
            "avg_rgb": [avg_r, avg_g, avg_b],
            "aspect": round(w / max(h, 1), 2),
        }
    except Exception:
        return {"width": 0, "height": 0, "dominant_color": None, "avg_rgb": None, "aspect": None}


def _call_gemini_vision(data: bytes, mime: str, question: str, doc_hint: str | None) -> dict[str, Any] | None:
    key = _gemini_key()
    if not key:
        return None
    prompt = (
        f"Siz {brand.COMPANY_SHORT} ERP (kafel, marmar, qurilish materiallari) tizimining Visual AI va OCR yordamchisisiz.\n"
        "Yuklangan rasmni tahlil qiling va FAQAT JSON formatda javob bering:\n"
        "{\n"
        '  "doc_type": "product | receipt | invoice | payment | warehouse | label",\n'
        '  "summary": "O\'zbek tilida qisqa tushunarli xulosa",\n'
        '  "ocr_text": "Rasmdagi matnlar (agar bo\'lsa)",\n'
        '  "detected_product_name": "Mahsulot nomi yoki null",\n'
        '  "detected_sku": "Kod/SKU yoki null",\n'
        '  "detected_size": "Masalan 60x60 yoki 120x60 yoki null",\n'
        '  "detected_color": "Rangi (masalan oq, kulrang, qora, bej) yoki null",\n'
        '  "total_amount": "Chek/hujjat summasi (raqam) yoki null",\n'
        '  "confidence": 0.0,\n'
        '  "answer": "Foydalanuvchi savoliga qisqa javob (o\'zbek tilida)"\n'
        "}\n"
    )
    if doc_hint:
        prompt += f"\nHujjat turi bo'yicha ishora: {doc_hint}."
    if question:
        prompt += f"\nFoydalanuvchi savoli: {question}"

    b64 = base64.b64encode(data).decode("ascii")
    payload = {
        "contents": [{
            "parts": [
                {"text": prompt},
                {"inline_data": {"mime_type": mime, "data": b64}},
            ]
        }],
        "generationConfig": {"temperature": 0.1, "responseMimeType": "application/json"},
    }
    url = f"https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent?key={key}"
    try:
        with httpx.Client(timeout=25.0) as client:
            resp = client.post(url, json=payload)
        if resp.status_code != 200:
            return None
        body = resp.json()
        txt = body["candidates"][0]["content"]["parts"][0]["text"]
        return json.loads(txt)
    except Exception:
        return None


def _match_products(
    db: Session,
    *,
    filename: str = "",
    question: str = "",
    ocr_text: str = "",
    detected_name: str | None = None,
    detected_sku: str | None = None,
    detected_size: str | None = None,
    detected_color: str | None = None,
) -> list[tuple[m.Product, float, str]]:
    """ERP katalogidan rasm va matn ishoralari bo'yicha o'xshash mahsulotlarni topadi."""
    products = db.scalars(
        select(m.Product).where(m.Product.is_active.is_(True), m.Product.deleted_at.is_(None))
    ).all()
    if not products:
        return []

    search_blob = norm(" ".join(filter(None, [filename, question, ocr_text, detected_name or "", detected_sku or ""])))
    size_mt = re.search(r"(\d{2,3}(?:[.,]\d)?)\s*[x×*]\s*(\d{2,3}(?:[.,]\d)?)",
                        " ".join(filter(None, [detected_size or "", filename, question, ocr_text])))
    req_size = (Decimal(size_mt[1].replace(",", ".")), Decimal(size_mt[2].replace(",", "."))) if size_mt else None
    req_color = norm(detected_color or "")

    scored: list[tuple[m.Product, float, str]] = []
    for p in products:
        score = 0.0
        reasons: list[str] = []
        p_name = norm(p.name)
        p_sku = norm(p.sku or "")

        if detected_sku and p_sku and norm(detected_sku) == p_sku:
            score += 0.95
            reasons.append("kod (SKU) mos")
        elif p_sku and len(p_sku) >= 3 and p_sku in search_blob:
            score += 0.85
            reasons.append("kod topildi")

        tokens = [t for t in re.findall(r"[a-z0-9]{2,}", p_name) if t not in ("sort", "kafel", "marmar")]
        if tokens:
            matched_tokens = sum(1 for t in tokens if t in search_blob)
            if matched_tokens:
                ratio = matched_tokens / len(tokens)
                score += 0.65 * ratio
                reasons.append(f"nomi ({matched_tokens}/{len(tokens)})")

        if req_size and p.tile_length and p.tile_width:
            if ({p.tile_length, p.tile_width} == {req_size[0], req_size[1]}):
                score += 0.25
                reasons.append(f"o'lchami {req_size[0]}×{req_size[1]}")

        if req_color and p.color and req_color in norm(p.color):
            score += 0.20
            reasons.append(f"rangi ({p.color})")

        if score >= 0.20:
            scored.append((p, min(round(score, 2), 0.99), ", ".join(reasons)))

    scored.sort(key=lambda x: x[1], reverse=True)
    return scored[:6]


def analyze_image(
    db: Session,
    user: m.User | None,
    *,
    image_bytes: bytes,
    filename: str = "upload.png",
    question: str = "",
    doc_hint: str | None = None,
) -> dict[str, Any]:
    """Rasm/hujjatni tahlil qiladi, ERP mahsulotlari bilan solishtiradi va multimodal javob beradi."""
    mime = _detect_mime(filename, image_bytes)
    img_info = _analyze_image_bytes(image_bytes)
    gemini_data = _call_gemini_vision(image_bytes, mime, question, doc_hint)
    api_configured = bool(_gemini_key())

    doc_type = (gemini_data or {}).get("doc_type") or doc_hint or "product"
    if doc_type not in DOC_TYPES:
        doc_type = "product"

    # Agar hujjat turi savol/fayl nomidan aniq bo'lsa (offline rejim uchun ham)
    q_norm = norm(question + " " + filename)
    if not gemini_data and not doc_hint:
        if any(w in q_norm for w in ("tolov", "payment", "oplata")):
            doc_type = "payment"
        elif any(w in q_norm for w in ("chek", "receipt", "kvitansiya")):
            doc_type = "receipt"
        elif any(w in q_norm for w in ("faktura", "invoice", "nakladnoy")):
            doc_type = "invoice"
        elif any(w in q_norm for w in ("kirim", "chiqim", "warehouse")) or ("ombor" in q_norm and "hujjat" in q_norm):
            doc_type = "warehouse"
        elif any(w in q_norm for w in ("yorliq", "label", "etiketka", "shtrix")):
            doc_type = "label"

    detected_name = (gemini_data or {}).get("detected_product_name")
    detected_sku = (gemini_data or {}).get("detected_sku")
    detected_size = (gemini_data or {}).get("detected_size")
    detected_color = (gemini_data or {}).get("detected_color") or img_info.get("dominant_color")
    ocr_text = (gemini_data or {}).get("ocr_text") or ""
    confidence = float((gemini_data or {}).get("confidence") or 0.0)

    matches = _match_products(
        db,
        filename=filename,
        question=question,
        ocr_text=ocr_text,
        detected_name=detected_name,
        detected_sku=detected_sku,
        detected_size=detected_size,
        detected_color=detected_color,
    )

    smap = stock_map(db) if matches else {}
    studio_views: dict[int, list[str]] = {}
    if matches:
        metas = db.scalars(
            select(m.StudioProductMeta).where(m.StudioProductMeta.product_id.in_([p.id for p, _, _ in matches]))
        ).all()
        for meta in metas:
            views = []
            if meta.front_image_url:
                views.append("FRONT")
            if meta.back_image_url:
                views.append("BACK")
            if meta.side_image_url:
                views.append("SIDE")
            studio_views[meta.product_id] = views

    rows: list[dict[str, str]] = [
        row("Hujjat turi", DOC_TYPES.get(doc_type, doc_type)),
        row("Rasm o'lchami", f"{img_info['width']}×{img_info['height']} px",
            f"dominant rang: {img_info['dominant_color'] or 'aniqlanmadi'}"),
    ]
    if ocr_text:
        rows.append(row("OCR matni", ocr_text[:180]))
    if detected_size:
        rows.append(row("Aniqlangan o'lcham", str(detected_size)))

    matched_list = []
    for p, score, reason in matches:
        st = smap.get(p.id, Decimal(0))
        bm2 = box_m2_of(p)
        views = studio_views.get(p.id, [])
        view_note = f" | Ko'rinishlar: {', '.join(views)}" if views else ""
        rows.append(row(
            f"Mos mahsulot: {p.name}",
            qty_full(p, st),
            f"Narx: {som(p.price)} | O'xshashlik: {int(score * 100)}% ({reason}){view_note}",
        ))
        matched_list.append({
            "product_id": p.id,
            "name": p.name,
            "sku": p.sku,
            "category": p.category,
            "price": str(p.price),
            "stock": str(st),
            "unit": p.unit,
            "similarity": score,
            "reason": reason,
            "views": views,
        })

    # Savolga va natijaga qarab javob matni
    lines: list[str] = []
    if gemini_data and gemini_data.get("summary"):
        lines.append(gemini_data["summary"])
    elif not api_configured:
        lines.append(
            f"Rasm lokal tahlil qilindi ({DOC_TYPES.get(doc_type, doc_type)}, "
            f"dominant rang: {img_info['dominant_color'] or 'noma’lum'})."
        )
        lines.append("Eslatma: GEMINI_API_KEY sozlanmaganligi sababli to'liq OCR va chuqur rasm tahlili demo rejimda ishlamoqda.")

    if matches:
        top_p, top_score, _ = matches[0]
        top_st = smap.get(top_p.id, Decimal(0))
        bm2 = box_m2_of(top_p)
        if any(w in q_norm for w in ("ombor", "bormi", "qoldiq", "qancha")):
            if top_st > 0:
                lines.append(f"Eng mos mahsulot — «{top_p.name}»: omborda {qty_full(top_p, top_st)} mavjud (narxi {som(top_p.price)}).")
            else:
                lines.append(f"Eng mos mahsulot — «{top_p.name}», lekin omborda hozir qoldiq 0.")
        else:
            lines.append(f"Katalogdan {len(matches)} ta o'xshash mahsulot topildi (eng yaqini: «{top_p.name}», {int(top_score * 100)}%).")
        if top_score < 0.85 or len(matches) > 1:
            lines.append("Aniqlik 100% kafolatlanmagan — iltimos, aynan qaysi mahsulot ekanligini tasdiqlang.")
    else:
        lines.append("Katalogdan aniq mos mahsulot topilmadi. Mahsulot nomi yoki kodini yozib tasdiqlang.")

    if gemini_data and gemini_data.get("answer"):
        lines.append(str(gemini_data["answer"]))

    # Agar hujjatda/rasmda aniq narx/nom bo'lsa va foydalanuvchi yangi mahsulot saqlamoqchi bo'lsa — faqat tasdiq rejasi
    action_out = None
    if user and detected_name and not matches and any(w in q_norm for w in ("saqla", "qosh", "kirit")):
        tool = tools.TOOLS["add_product"]
        if tools.user_can(user, tool):
            prod_payload = {
                "name": str(detected_name)[:128],
                "unit": "m2",
                "price": str((gemini_data or {}).get("total_amount") or 0),
                "cost_price": "0",
                "color": detected_color,
                "initial_stock": "0",
            }
            act = tools.create_action(
                db, user, tool.name, {"product": prod_payload},
                f"Visual AI orqali mahsulot qo'shish: {detected_name}",
                question or f"Rasm: {filename}",
            )
            action_out = tools.action_out(act)
            lines.append("Ma'lumotlarni bazaga yozishdan oldin tasdiqlashingiz kerak.")

    return {
        "doc_type": doc_type,
        "doc_type_label": DOC_TYPES.get(doc_type, doc_type),
        "api_configured": api_configured,
        "confidence": confidence or (matches[0][1] if matches else 0.0),
        "needs_confirmation": bool(action_out or (matches and matches[0][1] < 0.85) or not matches),
        "image_info": img_info,
        "ocr_text": ocr_text,
        "answer": "\n".join(lines),
        "rows": rows,
        "matches": matched_list,
        "action": action_out,
    }
