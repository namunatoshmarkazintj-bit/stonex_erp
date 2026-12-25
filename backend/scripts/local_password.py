"""Mahalliy (kompyuterdagi) Namuna Kafel serveri uchun admin parolini o'rnatish.

Parol ekranda ko'rinmaydi va hech qayerga yuborilmaydi. Faylga faqat uning
xeshi yoziladi (backend/.env.local); xeshdan parolni qayta tiklab bo'lmaydi.
"""
import getpass
import os
import secrets
import sys

BACKEND = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, BACKEND)
from app.security import hash_password  # noqa: E402


def main() -> None:
    print("NAMUNA KAFEL - admin parolini o'rnatish")
    print("Login: admin")
    while True:
        pw = getpass.getpass("Yangi admin paroli (kamida 8 belgi, yozganda ko'rinmaydi): ")
        if len(pw) < 8:
            print("Parol juda qisqa. Kamida 8 belgi kiriting.")
            continue
        if getpass.getpass("Parolni qayta kiriting: ") != pw:
            print("Parollar mos kelmadi, qaytadan urinib ko'ring.")
            continue
        break
    with open(os.path.join(BACKEND, ".env.local"), "w", encoding="utf-8") as f:
        f.write(f"SECRET_KEY={secrets.token_urlsafe(48)}\n")
        f.write(f"ADMIN_PASSWORD_HASH={hash_password(pw)}\n")
    print("Parol saqlandi (faqat xeshi). Server ishga tushmoqda...")


if __name__ == "__main__":
    main()
