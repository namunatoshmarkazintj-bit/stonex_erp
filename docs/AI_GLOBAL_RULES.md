# GLOBAL DEVELOPMENT RULES — NAMUNA TOSH JILO AI

Ushbu qoidalar Namuna Tosh Jilo ERP AI ekotizimining barcha bosqichlarida majburiy hisoblanadi.

## 20 ta Asosiy Qoida va Holat

1. **Mavjud ERP arxitekturasini o‘rganish:** Barcha yangi AI modullari mavjud FastAPI + SQLAlchemy + Flutter arxitekturasiga moslashtirildi.
2. **Mavjud funksiyalarni qayta yozmaslik:** Asosiy ERP modullari (`sales`, `products`, `stock`, `customers`, `finance`, `production`) o‘zgarishsiz qoldirildi.
3. **Alohida va mustaqil modullar:** `ai_knowledge`, `ai_memory`, `ai_predictive`, `ai_voice`, `ai_vision`, `ai_agent`, `ai_security`, `ai_models`, `ai_evaluation`, `ai_agents_domain`, `ai_orchestrator`, `ai_enterprise`.
4. **Aniq interfeyslar va API:** Barcha modullar `/ai/*` va `/ai/enterprise/*` REST endpointlari hamda servis interfeyslari orqali bog‘langan.
5. **Ruxsatlarni chetlab o‘tmaslik:** Server tomonda RBAC (`_only_admin`, `ai_tools.user_can`, `ai_orchestrator.AGENTS` ruxsatlari) majburiy tekshiriladi.
6. **Database o‘zgarishlari faqat server orqali:** Barcha DB o‘qish/yozish amallari backend servislari orqali bajariladi.
7. **Moliyaviy tasdiqlash va audit:** Savdo, to‘lov, mahsulot, mijoz, chek bekor qilish va xabar yuborish `AiAction` / `AiMessageDraft` tasdig‘i + `AiAuditLog` bilan bajariladi.
8. **Idempotency mexanizmi:** `AiAutomationTask.idempotency_key` va `AiAuditLog.idempotency_key` takroriy bajarilishning oldini oladi.
9. **Soxta natija ko‘rsatmaslik:** API kaliti/shlyuz bo‘lmaganda STT, OCR va SMS/Telegram yuborish holatlari ochiq ko‘rsatiladi (`api_configured: false` / `approved`).
10. **Taxminni fakt sifatida ko‘rsatmaslik:** Prognoz (`ai_predictive.py`) va simulyator (`simulate_business`) natijalari alohida belgi (`simulation_only: true`, ishonchlilik darajasi) bilan beriladi.
11. **Git backup va rollback:** Har bir bosqich alohida commit bilan `origin main` ga saqlangan (`99d17bd`, `7507ee8`, `8c3d7c7`, `fd12b17`, `03201d7`).
12. **Unit, integration va security testlar:** `tests/test_ai_brain.py`, `tests/test_ai_phase2.py`, `tests/test_ai_phase3.py`, `tests/test_ai_phase4.py`, `tests/test_ai_phase5.py`, `tests/test_ai_phase6.py`.
13. **Real ERP muhitida tekshirish:** SQLite test bazasi va live Windows ERP ilovasida (`Stonex_ERP_Windows`) tekshirilgan.
14. **API kalitlari himoyasi:** Kalitlar faqat backend env o‘zgaruvchilarida saqlanadi va javoblarda maskalanadi (`AIza...9999`).
15. **Xotira izolyatsiyasi:** `AiMemory`, `AiContext`, `AiUserPref` har bir `user_id` bo‘yicha ajratilgan.
16. **Xatolarni qayd etish:** `AiQuestionLog.error`, `AiAuditLog.error`, `AiSelfEvaluation` va `self_diagnostics` orqali tahlil qilinadi.
17. **Ruxsatsiz kod o‘zgartirmaslik:** AI faqat taklif (`AiLearnedPhrase` `pending`) yaratadi, kodni o‘zi o‘zgartirmaydi.
18. **Texnik hujjatlar:** [AI_ECOSYSTEM_FINAL.md](AI_ECOSYSTEM_FINAL.md) va ushbu qoidalar hujjati tayyorlandi.
19. **Moslashtirish rejasi:** Yangi imkoniyatlar (`ai_phase6.py`, `ai_orchestrator.py`) mavjud tizimga zarar yetkazmasdan qo‘shildi.
20. **Aniq hisobot:** Bajarilgan va tashqi integratsiya talab qiladigan bandlar ochiq ko‘rsatiladi.
