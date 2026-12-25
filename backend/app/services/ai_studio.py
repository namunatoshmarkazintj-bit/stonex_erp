"""AI Reklama Studio uchun provayderdan mustaqil AI tasvir tahrirlash va prompt servisi."""
from __future__ import annotations

from .. import brand
import base64
import os
import uuid
from dataclasses import dataclass
from pathlib import Path
from typing import Protocol

import httpx

from ..config import settings

UPLOADS_ROOT = Path(__file__).resolve().parent.parent.parent / "uploads"
GENERATED_DIR = UPLOADS_ROOT / "studio" / "generated"
GENERATED_DIR.mkdir(parents=True, exist_ok=True)


@dataclass
class AIGenerationResult:
    status: str  # "completed" | "demo" | "failed"
    provider: str
    prompt_used: str
    result_image_url: str | None = None
    message: str = ""


class AIStudioProvider(Protocol):
    name: str

    def is_configured(self) -> bool: ...

    def generate_interior(
        self,
        *,
        room_image_url: str,
        room_type: str,
        placements: list[dict],
        prompt: str,
    ) -> AIGenerationResult: ...


def _guess_mime(path: Path) -> str:
    ext = path.suffix.lower()
    if ext == ".png":
        return "image/png"
    if ext == ".webp":
        return "image/webp"
    return "image/jpeg"


def _load_local_upload_image(url_or_path: str) -> tuple[bytes, str] | None:
    """Rasmni avval lokal /uploads/ dan, topilmasa http(s) server URL dan o'qish."""
    if not url_or_path:
        return None
    raw = url_or_path.strip()
    if "/uploads/" in raw:
        rel = raw.split("/uploads/", 1)[1].lstrip("/\\")
        candidate = (UPLOADS_ROOT / rel).resolve()
        try:
            candidate.relative_to(UPLOADS_ROOT.resolve())
            if candidate.is_file():
                return candidate.read_bytes(), _guess_mime(candidate)
        except ValueError:
            pass
    elif raw.startswith("uploads/"):
        rel = raw[len("uploads/"):].lstrip("/\\")
        candidate = (UPLOADS_ROOT / rel).resolve()
        try:
            candidate.relative_to(UPLOADS_ROOT.resolve())
            if candidate.is_file():
                return candidate.read_bytes(), _guess_mime(candidate)
        except ValueError:
            pass

    if raw.startswith("http://") or raw.startswith("https://"):
        try:
            with httpx.Client(timeout=20.0, follow_redirects=True) as client:
                r = client.get(raw)
                if r.status_code == 200 and len(r.content) <= 10 * 1024 * 1024:
                    ct = (r.headers.get("content-type") or "image/jpeg").split(";")[0].strip()
                    if not ct.startswith("image/"):
                        ct = "image/jpeg"
                    return r.content, ct
        except Exception:
            return None
    return None


def build_professional_prompt(
    room_type: str,
    placements: list[dict],
    custom_notes: str | None = None,
) -> str:
    """Xona turi, mahsulotlar, tekstura, rang, joylashuv va yorug'lik asosida professional prompt."""
    placement_lines: list[str] = []
    for idx, p in enumerate(placements, start=1):
        name = p.get("product_name") or "Natural stone"
        mat = p.get("material_type") or "stone/tile"
        color = p.get("color") or "original product color"
        zone = p.get("zone") or "Polga"
        dims = p.get("dimensions") or ""
        dim_part = f", size {dims}" if dims else ""
        ref_note = (
            f" (match exact color, veining, pattern and texture from product reference image #{idx})"
            if p.get("reference_image_url")
            else ""
        )
        placement_lines.append(
            f"- Apply '{name}' ({mat}, color: {color}{dim_part}) onto zone: {zone}{ref_note}."
        )

    placements_block = "\n".join(placement_lines) if placement_lines else "- Apply the selected stone tile cleanly to the main surface."
    extra = f"\nAdditional designer instructions: {custom_notes.strip()}" if custom_notes and custom_notes.strip() else ""

    return (
        f"You are an expert architectural interior visualizer for {brand.COMPANY_SHORT}.\n"
        f"Edit the provided original {room_type} photograph (Image 1) in-place.\n\n"
        f"MATERIAL PLACEMENT INSTRUCTIONS:\n"
        f"{placements_block}\n\n"
        f"STRICT PRESERVATION & REALISM RULES:\n"
        f"1. Keep the exact original room architecture, geometry, camera angle, and perspective of Image 1.\n"
        f"2. Do NOT move, remove, or alter doors, windows, ceiling, or existing furniture unless covered by the new surface.\n"
        f"3. Preserve the exact natural color, grain, veining, pattern, and surface finish of each selected stone/tile reference image.\n"
        f"4. Match natural lighting, reflections, grout lines, shadows, and ambient occlusion to the original room.\n"
        f"5. Produce a single photorealistic edited photograph — do NOT invent a completely different room."
        f"{extra}"
    )


class GeminiImageProvider:
    name = "gemini"

    def _api_key(self) -> str:
        return (os.getenv("GEMINI_API_KEY") or settings.gemini_api_key or "").strip()

    def _model(self) -> str:
        return (os.getenv("GEMINI_IMAGE_MODEL") or settings.gemini_image_model or "gemini-2.5-flash-image").strip()

    def is_configured(self) -> bool:
        return bool(self._api_key())

    def generate_interior(
        self,
        *,
        room_image_url: str,
        room_type: str,
        placements: list[dict],
        prompt: str,
    ) -> AIGenerationResult:
        api_key = self._api_key()
        if not api_key:
            return AIGenerationResult(
                status="demo",
                provider=self.name,
                prompt_used=prompt,
                result_image_url=None,
                message=(
                    "AI API kaliti (GEMINI_API_KEY) backend muhitida sozlanmagan. "
                    "Demo rejim: professional prompt va hisob-kitob saqlandi, "
                    "haqiqiy AI generatsiya uchun GEMINI_API_KEY ni kiriting."
                ),
            )

        room_img = _load_local_upload_image(room_image_url)
        if room_img is None:
            return AIGenerationResult(
                status="failed",
                provider=self.name,
                prompt_used=prompt,
                result_image_url=None,
                message="Xonaning asl rasmi serverda topilmadi. Iltimos, rasmni qayta yuklang.",
            )

        room_bytes, room_mime = room_img
        parts: list[dict] = [
            {"text": prompt},
            {
                "inline_data": {
                    "mime_type": room_mime,
                    "data": base64.b64encode(room_bytes).decode("ascii"),
                }
            },
        ]

        # Har bir tanlangan mahsulotning asl rasmini referens sifatida qo'shish
        for p in placements[:5]:
            ref_url = p.get("reference_image_url") or ""
            ref_img = _load_local_upload_image(ref_url)
            if ref_img is not None:
                ref_bytes, ref_mime = ref_img
                parts.append(
                    {
                        "inline_data": {
                            "mime_type": ref_mime,
                            "data": base64.b64encode(ref_bytes).decode("ascii"),
                        }
                    }
                )

        model = self._model()
        endpoint = f"https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent"
        payload = {
            "contents": [{"parts": parts}],
            "generationConfig": {"responseModalities": ["TEXT", "IMAGE"]},
        }

        try:
            with httpx.Client(timeout=90.0) as client:
                resp = client.post(
                    endpoint,
                    headers={
                        "x-goog-api-key": api_key,
                        "Content-Type": "application/json",
                    },
                    json=payload,
                )
        except httpx.TimeoutException:
            return AIGenerationResult(
                status="failed",
                provider=self.name,
                prompt_used=prompt,
                message="AI serveridan javob kutish vaqti tugadi (timeout). Qayta urinib ko'ring.",
            )
        except Exception as exc:
            return AIGenerationResult(
                status="failed",
                provider=self.name,
                prompt_used=prompt,
                message=f"AI serveriga ulanishda xatolik: {exc}",
            )

        if resp.status_code >= 400:
            err_msg = resp.text[:300]
            try:
                err_json = resp.json()
                err_msg = err_json.get("error", {}).get("message", err_msg)
            except Exception:
                pass
            return AIGenerationResult(
                status="failed",
                provider=self.name,
                prompt_used=prompt,
                message=f"AI API xatoligi ({resp.status_code}): {err_msg}",
            )

        data = resp.json()
        candidates = data.get("candidates") or []
        out_b64: str | None = None
        out_mime = "image/png"
        text_notes: list[str] = []

        for cand in candidates:
            content = cand.get("content") or {}
            for part in content.get("parts") or []:
                if "text" in part and part["text"]:
                    text_notes.append(part["text"])
                inline = part.get("inlineData") or part.get("inline_data")
                if inline and inline.get("data"):
                    out_b64 = inline["data"]
                    out_mime = inline.get("mimeType") or inline.get("mime_type") or "image/png"
                    break
            if out_b64:
                break

        if not out_b64:
            return AIGenerationResult(
                status="failed",
                provider=self.name,
                prompt_used=prompt,
                message="AI model rasm qaytarmadi. " + (" ".join(text_notes)[:200] if text_notes else ""),
            )

        ext = ".png" if "png" in out_mime else (".webp" if "webp" in out_mime else ".jpg")
        filename = f"ai_{uuid.uuid4().hex[:12]}{ext}"
        dest = GENERATED_DIR / filename
        dest.write_bytes(base64.b64decode(out_b64))

        return AIGenerationResult(
            status="completed",
            provider=self.name,
            prompt_used=prompt,
            result_image_url=f"/uploads/studio/generated/{filename}",
            message="AI interyer dizayni muvaffaqiyatli yaratildi.",
        )


def get_ai_provider() -> AIStudioProvider:
    """Kelajakda provayderni env orqali almashtirish uchun fabrika."""
    return GeminiImageProvider()
