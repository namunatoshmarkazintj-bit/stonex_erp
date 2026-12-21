# Namuna Tosh Jilo ERP — Enterprise AI Ekotizimi (Yakuniy Hujjat)

## 1. To‘liq Arxitektura (Unified AI Architecture)
Namuna Tosh Jilo ERP AI ekotizimi 14 ta o‘zaro bog‘langan moduldan tashkil topgan:

1. **AI Brain** (`backend/app/services/namuna_ai.py`) — O‘zbek tilidagi tabiiy tilni tushunish, qisqartmalar, imlo xatolari va kontekstli muloqot.
2. **ERP Knowledge Base** (`backend/app/ai_knowledge/builder.py`) — Haqiqiy kod va database sxemasidan avtomatik quriladigan va yangilanadigan bilimlar bazasi.
3. **Long-term Memory** (`backend/app/services/ai_memory.py`) — 5 turdagi xotira (`Short-term`, `Long-term`, `Business Knowledge`, `User Context`, `Action History`).
4. **Database Intelligence** (`backend/app/services/namuna_ai.py`) — Mahsulot o‘lchamlari (`120×60`, `60×60`, `30×60`), pachka/m²/dona konvertatsiyasi va real SQLAlchemy so‘rovlari.
5. **Business Intelligence** (`backend/app/services/ai_insights.py`) — Savdo, foyda, xarajat, qarzdorlik va ombor tahlili.
6. **Predictive AI** (`backend/app/services/ai_predictive.py`) — Tarixiy ma’lumotlar asosida savdo, talab, zaxira va pul oqimi prognozi + vizual grafiklar.
7. **Function Calling** (`backend/app/services/ai_tools.py`, `ai_planner.py`) — Savdo, to‘lov, mijoz, mahsulot qo‘shish/yangilash va chek bekor qilishni tasdiq bilan bajarish.
8. **ERP Control** (`backend/app/services/namuna_ai.py`) — Xavfsiz sahifa navigatsiyasi (`SECTIONS`).
9. **Voice Assistant** (`backend/app/services/ai_voice.py`, `app/lib/data/voice_service.dart`) — O‘zbekcha STT (Gemini Audio) va o‘zbekcha raqam/birlik formatlangan Windows TTS.
10. **Visual AI** (`backend/app/services/ai_vision.py`) — Mahsulot, chek, hisob-faktura, to‘lov, ombor hujjatlari va yorliqlarni OCR + vizual tahlil qilish, Studio 3 ko‘rinish (`FRONT/BACK/SIDE`) bilan solishtirish.
11. **Autonomous Agent** (`backend/app/services/ai_agent.py`) — Murakkab buyruqlarni ketma-ket bosqichlarga ajratib bajarish (`run_multistep`) va 3 ta mustaqillik darajasi (`LEVEL 1..3`).
12. **Smart Automation** (`AiAutomationTask`) — `once`, `daily`, `weekly`, `monthly`, `conditional` vazifalar, proaktiv bildirishnomalar (6 hodisa turi), biznes maslahatchi va xatolarni tiklash (`Error Recovery` + idempotency).
13. **Security Layer** (`backend/app/services/ai_security.py`) — RBAC, Prompt Injection / SQL Injection himoyasi, Rate Limiting (429), maxfiy kalitlarni maskalash.
14. **Audit & Self-Evaluation** (`AiAuditLog`, `AiSelfEvaluation`, `AiTokenUsage`) — Har bir amal auditi, 5 mezonli o‘z-o‘zini baholash va token/tezlik monitoringi.

## 2. API Hujjatlari (`/ai/*`)
- `POST /ai/ask` — Matnli savol-javob, keshlash, token va self-evaluation qayd etish.
- `POST /ai/voice` — Ovozli buyruq (audio fayl yoki matn) -> STT -> javob -> `voice_text`.
- `POST /ai/vision` — Rasm/hujjat tahlili va multimodal savol-javob.
- `POST /ai/actions/{id}/confirm` / `cancel` — Rejalashtirilgan amalni tasdiqlash/bekor qilish.
- `GET /ai/control-center` — 12 bo‘limli yagona boshqaruv markazi.
- `GET /ai/memory/all`, `DELETE /ai/memory/{id}`, `POST /ai/memory/business-rule`, `PUT /ai/memory/fix` — Xotira va bilimlarni boshqarish.
- `GET/PUT /ai/models` — Model provayderini almashtirish (`local_hybrid`, `gemini`, `openai`, `anthropic`) va token statistikasi.
- `GET /ai/evaluation` — Self-evaluation natijalari.
- `GET/PUT /ai/agent/autonomy`, `POST /ai/agent/execute`, `GET /ai/agent/advisor`, `POST /ai/agent/proactive-scan`, `GET/POST /ai/agent/tasks`, `POST /ai/agent/tasks/{id}/run`, `POST /ai/agent/tasks/run-due`, `GET /ai/agent/recovery`, `POST /ai/agent/tasks/{id}/retry`, `GET /ai/agent/audit`.

## 3. Xavfsizlik
- **RBAC:** Barcha AI boshqaruv endpointlari faqat `admin` (`master`, `admin`) ruxsati bilan ishlaydi (`kassir`/boshqa rollarga `403 Forbidden`).
- **Injection himoyasi:** Prompt injection va SQL injection urinishlari `400 Bad Request` bilan bloklanadi va `AiAuditLog` ga `status="blocked"` sifatida yoziladi.
- **Rate Limiting:** Foydalanuvchi boshiga 60 soniyalik sirpanuvchi oyna (`AI_RATE_LIMIT_PER_MIN`, standart 120 so‘rov/daq, oshsa `429`).
- **Maxfiylik:** API kalitlari faqat backend muhit o‘zgaruvchilarida (`GEMINI_API_KEY`) saqlanadi va UI/API javoblarida maskalanadi.

## 4. Texnologik cheklovlar (Ochiq eslatma)
- **Ovozli STT va chuqur OCR:** Lokal rejimda (API kalitsiz) tizim deterministik tahlil va matn/diktovka bilan ishlaydi; to‘liq audio transkripsiya (`STT`) va rasmdan chuqur OCR o‘qish uchun backend muhitida `GEMINI_API_KEY` sozlanishi kerak.
- **Tashqi provayderlar (`OpenAI` / `Anthropic`):** Model boshqaruvi (`GET/PUT /ai/models`) provayderlarni saqlaydi va almashtirishga tayyor; amaliy multimodal chaqiruvlar hozircha `Gemini` (`GEMINI_API_KEY`) va `Namuna Local Hybrid` uchun ulangan.
- **Windows TTS:** `System.Speech.Synthesis.SpeechSynthesizer` orqali ishlaydi; ovoz sifati Windows tizimidagi o‘rnatilgan ovoz paketlariga bog‘liq.

## 5. Kelajakdagi rivojlantirish rejasi
1. `OpenAI` va `Anthropic` uchun tashqi HTTP adapterlarini ulash.
2. Offline o‘zbekcha Whisper STT modeli (lokal GPU serverda) qo‘shish.
3. Fon rejimida avtomatik cron scheduler (`run_due_tasks`) ni server startup ga ulash.
