"""Parol xeshlash (PBKDF2) va JWT (HS256) — faqat standart kutubxona bilan.

Parollar hech qachon ochiq matnda saqlanmaydi.
"""
import base64
import hashlib
import hmac
import json
import os
import time

_ITER = 240_000


def _b64e(b: bytes) -> str:
    return base64.urlsafe_b64encode(b).rstrip(b"=").decode()


def _b64d(s: str) -> bytes:
    return base64.urlsafe_b64decode(s + "=" * (-len(s) % 4))


def hash_password(password: str) -> str:
    salt = os.urandom(16)
    dk = hashlib.pbkdf2_hmac("sha256", password.encode(), salt, _ITER)
    return f"pbkdf2_sha256${_ITER}${_b64e(salt)}${_b64e(dk)}"


def verify_password(password: str, stored: str) -> bool:
    try:
        algo, iters, salt, digest = stored.split("$")
        if algo != "pbkdf2_sha256":
            return False
        dk = hashlib.pbkdf2_hmac("sha256", password.encode(), _b64d(salt), int(iters))
        return hmac.compare_digest(dk, _b64d(digest))
    except Exception:
        return False


def _sign(claims: dict, secret: str) -> str:
    header = _b64e(json.dumps({"alg": "HS256", "typ": "JWT"}).encode())
    payload = _b64e(json.dumps(claims).encode())
    sig = hmac.new(secret.encode(), f"{header}.{payload}".encode(), hashlib.sha256).digest()
    return f"{header}.{payload}.{_b64e(sig)}"


def create_token(subject: str, secret: str, minutes: int) -> str:
    return _sign({"sub": subject, "exp": int(time.time()) + minutes * 60}, secret)


def password_stamp(password_hash: str, secret: str) -> str:
    """Parol xeshining qisqa izi: parol almashsa, eski refresh tokenlar yaroqsiz bo'ladi."""
    return _b64e(hmac.new(secret.encode(), (password_hash or "").encode(), hashlib.sha256).digest()[:12])


def create_refresh_token(subject: str, secret: str, minutes: int, stamp: str) -> str:
    """Uzoq muddatli token: faqat /auth/refresh da yangi access token olish uchun."""
    return _sign({"sub": subject, "exp": int(time.time()) + minutes * 60, "typ": "refresh", "pw": stamp}, secret)


def decode_refresh_token(token: str, secret: str) -> dict | None:
    data = _claims(token, secret)
    return data if data and data.get("typ") == "refresh" else None


def decode_token(token: str, secret: str) -> str | None:
    """Yaroqli access token bo'lsa subject (user id) qaytaradi, aks holda None."""
    data = _claims(token, secret)
    # Refresh token oddiy so'rovlar uchun kalit sifatida ishlamaydi
    if data is None or data.get("typ", "access") != "access":
        return None
    return str(data["sub"])


def _claims(token: str, secret: str) -> dict | None:
    try:
        header, payload, sig = token.split(".")
        expected = hmac.new(secret.encode(), f"{header}.{payload}".encode(), hashlib.sha256).digest()
        if not hmac.compare_digest(expected, _b64d(sig)):
            return None
        data = json.loads(_b64d(payload))
        if data["exp"] < time.time():
            return None
        return data
    except Exception:
        return None
