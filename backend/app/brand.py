"""Server brend sozlamalari: NTJ — Namuna Tosh Jilo.

Namuna Kafel va NTJ bitta server kodini ishlatadi; ikkala ombor orasida faqat shu fayl
farq qiladi. Render muhitidagi COMPANY_* o'zgaruvchilari bu qiymatlardan ustun turadi.
"""
ID = "ntj"
API_TITLE = "NTM ERP API"
COMPANY_NAME = "NTJ — NAMUNA TOSH JILO"
COMPANY_SHORT = "Namuna Tosh Jilo"
BUSINESS_TYPE = "Tabiiy tosh va granit markazi"
ADDRESS = "Namuna MFY, Sokin ko‘cha, 11-uy"
PHONES = ["+998 (90) 588-66-99", "+998 (50) 588-66-99", "+998 (50) 700-06-06"]
BACKUP_HEADER = "STONEX ERP (NTJ - NAMUNA TOSH JILO) TO'LIQ ZAXIRA NUSXASI"
# Muhitda MASTER/ADMIN_PASSWORD_HASH bo'lmasa ishlatiladigan standart xeshlar (2026-12-07)
DEFAULT_MASTER_HASH = "pbkdf2_sha256$240000$BcrBlmDfsN76J1w2WxQvmQ$oMsGSQ2UmI2GmpeCIBUUUujCkGX9CFSHTq-JO688s4w"
DEFAULT_ADMIN_HASH = "pbkdf2_sha256$240000$UBs_7nYhayRnhR3mHR7tzQ$Q8zA8U81twr9EhrHjKWrjlq_OJVFmaaxfxMV5lqzaIg"
# Bo'sh bazada namunaviy mahsulot va bildirishnomalar (SEED_SAMPLE_DATA=0/1 ustun turadi)
SEED_SAMPLE_DATA = True
# AI Reklama Studio: NTJ'da yoqiq (Kafel'da o'chiq)
STUDIO_ENABLED = True
