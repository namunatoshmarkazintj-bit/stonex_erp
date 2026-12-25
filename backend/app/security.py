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
_DUMMY_SALT = b"StoneX_TimingSafe"
_DUMMY_DK = hashlib.pbkdf2_hmac("sha256", b"timing-defense-secret", _DUMMY_SALT, _ITER)


def _b64e(b: bytes) -> str:
    return base64.urlsafe_b64encode(b).rstrip(b"=").decode()


def _b64d(s: str) -> bytes:
    return base64.urlsafe_b64decode(s + "=" * (-len(s) % 4))


def hash_password(password: str) -> str:
    salt = os.urandom(16)
    dk = hashlib.pbkdf2_hmac("sha256", password.encode(), salt, _ITER)
    return f"pbkdf2_sha256${_ITER}${_b64e(salt)}${_b64e(dk)}"


def dummy_verify() -> None:
    """Foydalanuvchi topilmaganda ham vaqt (timing attack) bir xil bo'lishi uchun."""
    dk = hashlib.pbkdf2_hmac("sha256", b"timing-defense-probe", _DUMMY_SALT, _ITER)
    hmac.compare_digest(dk, _DUMMY_DK)


def verify_password(password: str, stored: str) -> bool:
    try:
        algo, iters, salt, digest = stored.split("$")
        if algo != "pbkdf2_sha256":
            return False
        dk = hashlib.pbkdf2_hmac("sha256", password.encode(), _b64d(salt), int(iters))
        return hmac.compare_digest(dk, _b64d(digest))
    except Exception:
        return False


def create_token(
    subject: str,
    secret: str,
    minutes: int,
    *,
    token_version: int = 1,
    token_type: str = "access",
    extra: dict | None = None,
) -> str:
    header = _b64e(json.dumps({"alg": "HS256", "typ": "JWT"}).encode())
    claims = {
        "sub": subject,
        "exp": int(time.time()) + minutes * 60,
        "ver": int(token_version),
        "typ": token_type,
        "jti": os.urandom(8).hex(),
    }
    if extra:
        claims.update(extra)
    payload = _b64e(json.dumps(claims).encode())
    sig = hmac.new(secret.encode(), f"{header}.{payload}".encode(), hashlib.sha256).digest()
    return f"{header}.{payload}.{_b64e(sig)}"


def password_stamp(password_hash: str, secret: str) -> str:
    """Parol xeshining qisqa izi: parol qanday yo'l bilan almashsa ham eski refresh tokenlar yaroqsiz."""
    return _b64e(hmac.new(secret.encode(), (password_hash or "").encode(), hashlib.sha256).digest()[:12])


def create_refresh_token(
    subject: str, secret: str, minutes: int, *, token_version: int = 1, stamp: str | None = None
) -> str:
    return create_token(subject, secret, minutes, token_version=token_version, token_type="refresh",
                        extra={"pw": stamp} if stamp else None)


def decode_token_claims(token: str, secret: str) -> dict | None:
    """Yaroqli bo'lsa JWT payload dict qaytaradi, aks holda None."""
    try:
        header_b64, payload_b64, sig = token.split(".")
        header = json.loads(_b64d(header_b64))
        if header.get("alg") != "HS256":
            return None
        expected = hmac.new(secret.encode(), f"{header_b64}.{payload_b64}".encode(), hashlib.sha256).digest()
        if not hmac.compare_digest(expected, _b64d(sig)):
            return None
        data = json.loads(_b64d(payload_b64))
        if float(data["exp"]) < time.time():
            return None
        return data
    except Exception:
        return None


def decode_token(token: str, secret: str) -> str | None:
    """Yaroqli access token bo'lsa subject (user id) qaytaradi, aks holda None."""
    data = decode_token_claims(token, secret)
    if not data or data.get("typ", "access") != "access":
        return None
    return str(data["sub"])


def create_file_signature(rel_path: str, secret: str, minutes: int = 720) -> tuple[int, str]:
    """Maxfiy yuklangan fayllar uchun muddati cheklangan HMAC imzo yaratadi."""
    exp = int(time.time()) + minutes * 60
    msg = f"{rel_path}:{exp}".encode()
    sig = _b64e(hmac.new(secret.encode(), msg, hashlib.sha256).digest())
    return exp, sig


def verify_file_signature(rel_path: str, exp: int, sig: str, secret: str) -> bool:
    try:
        if exp < int(time.time()):
            return False
        msg = f"{rel_path}:{exp}".encode()
        expected = _b64e(hmac.new(secret.encode(), msg, hashlib.sha256).digest())
        return hmac.compare_digest(expected, sig)
    except Exception:
        return False


def sign_text_hmac(payload: str, secret: str) -> str:
    return hmac.new(secret.encode(), payload.encode("utf-8"), hashlib.sha256).hexdigest()


def verify_text_hmac(payload: str, sig_hex: str, secret: str) -> bool:
    expected = sign_text_hmac(payload, secret)
    return hmac.compare_digest(expected, sig_hex.strip().lower())
