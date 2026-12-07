"""Parol xeshini yaratish (Render -> Environment ga qo'yish uchun).

Ishlatish (backend papkasida):
    python scripts/make_password_hash.py

Parol ekranda ko'rinmaydi, faylga yozilmaydi va hech qayerga yuborilmaydi.
Chiqqan xeshni Render'da MASTER_PASSWORD_HASH (yoki ADMIN_PASSWORD_HASH) qiymatiga qo'ying.
Xeshdan parolni qayta tiklab bo'lmaydi.
"""
import getpass
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from app.security import hash_password  # noqa: E402


def main() -> None:
    while True:
        pw = getpass.getpass("Yangi parol (kamida 16 belgi): ")
        if len(pw) < 16:
            print("Parol juda qisqa. Kamida 16 belgi kiriting.")
            continue
        if getpass.getpass("Parolni qayta kiriting: ") != pw:
            print("Parollar mos kelmadi, qaytadan urinib ko'ring.")
            continue
        break
    print("\nShu xeshni Render'ga qo'ying (parolning o'zi emas):\n")
    print(hash_password(pw))


if __name__ == "__main__":
    main()
