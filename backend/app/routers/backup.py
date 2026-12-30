import io
import csv
import hashlib
import re
import zipfile
from datetime import datetime
from fastapi import APIRouter, Depends, HTTPException, Request, UploadFile, File
from fastapi.responses import Response, StreamingResponse
from fastapi.security import HTTPAuthorizationCredentials
from sqlalchemy.orm import Session
from sqlalchemy import text, inspect

from ..config import settings
from .. import brand
from ..database import get_db, engine
from ..deps import _bearer, get_client_ip, log_audit, require_roles
from .. import roles
from .. import models as m
from ..security import create_token, decode_token_claims, sign_text_hmac, verify_text_hmac

router = APIRouter(prefix="/backup", tags=["backup"])

# Faqat Xo'jayin (Admin va Master) uchun ruxsat
_admin_only = require_roles(roles.ADMIN, roles.MASTER)

BACKUP_TABLES = [
    "users",
    "app_settings",
    "products",
    "customers",
    "sales",
    "sale_items",
    "sale_sync_keys",
    "payments",
    "stock_movements",
    "purchase_payments",
    "expenses",
    "production_tasks",
    "deliveries",
    "delivery_items",
    "attendance",
    "staff_badges",
    "attendance_scans",
    "notifications",
    # Narxlar tarixi, nasiya eslatmalari va AI Reklama Studio (ota jadvallardan keyin)
    "product_price_logs",
    "debt_reminders",
    "studio_product_meta",
    "studio_finished_products",
    "studio_designs",
]


def _format_sql_value(val, dialect="postgresql"):
    if val is None:
        return "NULL"
    if isinstance(val, bool):  # bool int'ning avlodi, shuning uchun avval tekshiriladi
        return "TRUE" if val else "FALSE"
    if isinstance(val, (int, float)):
        return str(val)
    if isinstance(val, datetime):
        return f"'{val.strftime('%Y-%m-%d %H:%M:%S')}'"
    # String or bytes or other
    s = str(val)
    if dialect == "mysql":  # faqat MySQL teskari chiziqni maxsus belgi deb biladi
        s = s.replace("\\", "\\\\")
    s = s.replace("'", "''")
    return f"'{s}'"


_COMPLETE_MARK = "-- Zaxiralash muvaffaqiyatli yakunlandi!"
_HMAC_PREFIX = "-- HMAC-SHA256: "
_HMAC_RE = re.compile(r"\n-- HMAC-SHA256: ([0-9a-fA-F]{64})\s*$")
_STMT_RE = re.compile(r'^(DELETE\s+FROM|INSERT\s+INTO)\s+["`]?(\w+)["`]?', re.I)


def _split_sql(sql: str, dialect: str) -> list[str]:
    """SQL ni buyruqlarga ajratish; matn ichidagi ; va yangi qatorlar hisobga olinadi."""
    out, cur, i, n, quoted = [], [], 0, len(sql), False
    while i < n:
        ch = sql[i]
        if quoted:
            if ch == "\\" and dialect == "mysql" and i + 1 < n:
                cur.append(sql[i:i + 2])
                i += 2
                continue
            if ch == "'":
                quoted = False
        elif ch == "'":
            quoted = True
        elif sql.startswith("--", i):
            end = sql.find("\n", i)
            i = n if end == -1 else end
            continue
        elif ch == ";":
            stmt = "".join(cur).strip()
            if stmt:
                out.append(stmt)
            cur = []
            i += 1
            continue
        cur.append(ch)
        i += 1
    if quoted or "".join(cur).strip():
        raise HTTPException(400, "Zaxira fayli chala yoki buzilgan. Hech narsa o'zgartirilmadi.")
    return out


def _parse_backup(sql_text: str, dialect: str) -> tuple[list[str], list[str]]:
    """Faqat to'liq, shu dastur yaratgan va HMAC imzosi tasdiqlangan zaxirani qabul qiladi."""
    m_sig = _HMAC_RE.search(sql_text)
    if not m_sig:
        raise HTTPException(400, "Zaxira fayli raqamli imzosiz (HMAC). Hech narsa o'zgartirilmadi.")
    body_without_sig = sql_text[: m_sig.start()] + "\n"
    sig_hex = m_sig.group(1)
    if not verify_text_hmac(body_without_sig, sig_hex, settings.secret_key):
        raise HTTPException(400, "Zaxira fayli raqamli imzosi (HMAC) noto'g'ri yoki fayl o'zgartirilgan!")
    if _COMPLETE_MARK not in body_without_sig:
        raise HTTPException(400, "Bu to'liq StoneX zaxirasi emas. Hech narsa o'zgartirilmadi.")
    deletes: set[str] = set()
    inserts: list[str] = []
    for stmt in _split_sql(body_without_sig, dialect):
        if re.match(r"^(SET|PRAGMA)\s", stmt, re.I):
            continue  # FK rejimini server o'zi boshqaradi
        mt = _STMT_RE.match(stmt)
        table = mt.group(2).lower() if mt else None
        if table not in BACKUP_TABLES:
            raise HTTPException(400, f"Faylda ruxsat etilmagan buyruq bor: {stmt[:60]}")
        if mt.group(1).upper().startswith("DELETE"):
            if stmt[mt.end():].strip():
                raise HTTPException(400, f"Faylda ruxsat etilmagan buyruq bor: {stmt[:60]}")
            deletes.add(table)
        else:
            inserts.append(stmt)
    missing = {"users", "products", "customers", "sales", "sale_items", "payments", "stock_movements"} - deletes
    if missing:
        raise HTTPException(400, f"Zaxirada jadvallar yetishmaydi: {', '.join(sorted(missing))}")
    return [t for t in BACKUP_TABLES if t in deletes], inserts


@router.get("/sql")
def export_sql_backup(
    db: Session = Depends(get_db),
    user: m.User = Depends(_admin_only),
):
    """Barcha jadvallar va ma'lumotlarni to'liq SQL dump fayl sifatida yuklab olish."""
    try:
        now_str = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
        filename = f"kafel_backup_{datetime.now().strftime('%Y%m%d_%H%M%S')}.sql"

        bind = db.get_bind()
        dialect = bind.dialect.name.lower()

        def q(name: str) -> str:
            return f'"{name}"' if dialect in ("postgresql", "sqlite") else f'`{name}`'

        out = io.StringIO()
        out.write(f"-- ========================================================\n")
        out.write(f"-- {brand.BACKUP_HEADER}\n")
        out.write(f"-- Yaratilgan vaqt: {now_str}\n")
        out.write(f"-- Dialekt: {dialect.upper()}\n")
        out.write(f"-- Tizim versiyasi: 0.1.0\n")
        out.write(f"-- ========================================================\n\n")

        if dialect == "postgresql":
            out.write("SET session_replication_role = 'replica';\n\n")
        elif dialect == "mysql":
            out.write("SET FOREIGN_KEY_CHECKS = 0;\n\n")
        elif dialect == "sqlite":
            out.write("PRAGMA foreign_keys = OFF;\n\n")

        inspector = inspect(engine)
        existing_tables = set(inspector.get_table_names())

        table_stats = []

        for table_name in BACKUP_TABLES:
            if table_name not in existing_tables:
                continue

            columns = [c["name"] for c in inspector.get_columns(table_name)]
            if not columns:
                continue

            col_names_str = ", ".join([q(c) for c in columns])
            tbl_q = q(table_name)
            
            # Ma'lumotlarni o'qish
            rows = db.execute(text(f"SELECT {col_names_str} FROM {tbl_q} ORDER BY 1;")).fetchall()
            table_stats.append(f"{table_name}: {len(rows)} qator")

            out.write(f"-- --------------------------------------------------------\n")
            out.write(f"-- Jadval: {tbl_q} ({len(rows)} ta qator)\n")
            out.write(f"-- --------------------------------------------------------\n")
            out.write(f"DELETE FROM {tbl_q};\n")

            if rows:
                batch_size = 50
                for i in range(0, len(rows), batch_size):
                    batch = rows[i:i + batch_size]
                    values_list = []
                    for r in batch:
                        row_vals = ", ".join([_format_sql_value(v, dialect) for v in r])
                        values_list.append(f"({row_vals})")
                    
                    batch_sql = f"INSERT INTO {tbl_q} ({col_names_str}) VALUES\n  " + ",\n  ".join(values_list) + ";\n"
                    out.write(batch_sql)
            
            out.write("\n")

        if dialect == "postgresql":
            out.write("SET session_replication_role = 'origin';\n")
        elif dialect == "mysql":
            out.write("SET FOREIGN_KEY_CHECKS = 1;\n")
        elif dialect == "sqlite":
            out.write("PRAGMA foreign_keys = ON;\n")

        out.write(f"-- Zaxiralash muvaffaqiyatli yakunlandi! Jami jadvallar soni: {len(table_stats)}\n")

        sql_body = out.getvalue()
        sig_hex = sign_text_hmac(sql_body, settings.secret_key)
        sql_content = f"{sql_body}{_HMAC_PREFIX}{sig_hex}\n"
        return Response(
            content=sql_content,
            media_type="application/sql",
            headers={
                "Content-Disposition": f"attachment; filename={filename}",
                "X-Backup-Stats": "; ".join(table_stats),
                "X-Backup-Hmac": sig_hex,
            },
        )
    except Exception:
        raise HTTPException(500, "SQL zaxira nusxasini yaratishda ichki xatolik yuz berdi")


# Kompyuterdagi avtomatik zaxira uchun alohida token: kassir kirganda ham ishlaydi, lekin
# faqat /backup/auto ga yaraydi. Admin paroli almashsa yoki hisobi yopilsa bekor bo'ladi.
_DEVICE_TOKEN_MINUTES = 365 * 24 * 60


def _device_token_version(user: m.User) -> int:
    return int(hashlib.sha256(user.password_hash.encode()).hexdigest()[:12], 16)


def _backup_device_user(
    creds: HTTPAuthorizationCredentials | None = Depends(_bearer),
    db: Session = Depends(get_db),
) -> m.User:
    denied = HTTPException(401, "Avtomatik zaxira ruxsati bekor qilingan. Admin uni qayta yoqishi kerak.")
    claims = decode_token_claims(creds.credentials, settings.secret_key) if creds else None
    if claims is None or claims.get("typ") != "backup":
        raise denied
    user = db.get(m.User, int(claims["sub"]))
    if (
        user is None
        or user.role not in (roles.ADMIN, roles.MASTER)
        or not user.is_active
        or not user.can_login
        or user.is_archived
        or claims.get("ver") != _device_token_version(user)
    ):
        raise denied
    return user


@router.post("/device-token")
def create_device_token(
    request: Request,
    db: Session = Depends(get_db),
    user: m.User = Depends(_admin_only),
):
    """Shu kompyuterga faqat zaxira olish huquqini beradi."""
    token = create_token(
        str(user.id), settings.secret_key, _DEVICE_TOKEN_MINUTES,
        token_version=_device_token_version(user), token_type="backup",
    )
    log_audit(db, action="backup_device_token", actor=user, ip=get_client_ip(request), commit=True)
    return {"token": token}


@router.get("/auto")
def export_auto_backup(
    request: Request,
    db: Session = Depends(get_db),
    user: m.User = Depends(_backup_device_user),
):
    """Kunlik avtomatik zaxira (qurilma tokeni bilan)."""
    log_audit(db, action="backup_auto", actor=user, ip=get_client_ip(request), commit=True)
    return export_sql_backup(db=db, user=user)


@router.get("/excel")
def export_excel_csv_backup(
    db: Session = Depends(get_db),
    user: m.User = Depends(_admin_only),
):
    """Barcha ma'lumotlarni qulay CSV/Excel arxivi sifatida yuklab olish."""
    try:
        now_str = datetime.now().strftime("%Y%m%d_%H%M%S")
        zip_buffer = io.BytesIO()

        bind = db.get_bind()
        dialect = bind.dialect.name.lower()
        def q(name: str) -> str:
            return f'"{name}"' if dialect in ("postgresql", "sqlite") else f'`{name}`'

        with zipfile.ZipFile(zip_buffer, "w", zipfile.ZIP_DEFLATED) as zip_file:
            inspector = inspect(engine)
            existing_tables = set(inspector.get_table_names())

            for table_name in BACKUP_TABLES:
                if table_name not in existing_tables:
                    continue

                columns = [c["name"] for c in inspector.get_columns(table_name)]
                if not columns:
                    continue

                rows = db.execute(text(f"SELECT * FROM {q(table_name)};")).fetchall()

                csv_buffer = io.StringIO()
                csv_writer = csv.writer(csv_buffer)
                csv_writer.writerow(columns) # header
                for r in rows:
                    csv_writer.writerow([str(v) if v is not None else "" for v in r])

                zip_file.writestr(f"{table_name}.csv", csv_buffer.getvalue().encode("utf-8-sig"))

        zip_buffer.seek(0)
        filename = f"kafel_excel_data_{now_str}.zip"
        return StreamingResponse(
            zip_buffer,
            media_type="application/zip",
            headers={"Content-Disposition": f"attachment; filename={filename}"},
        )
    except Exception:
        raise HTTPException(500, "Excel ma'lumotlarini yuklashda ichki xatolik yuz berdi")


@router.post("/restore")
async def restore_from_sql(
    file: UploadFile = File(...),
    db: Session = Depends(get_db),
    user: m.User = Depends(_admin_only),
):
    """Yuklangan .sql fayl orqali butun bazani qayta tiklash (Disaster Recovery)."""
    try:
        content = await file.read()
        sql_text = content.decode("utf-8", errors="replace")

        if not sql_text.strip():
            raise HTTPException(400, "Yuborilgan SQL fayl bo'sh!")

        tables, inserts = _parse_backup(sql_text, db.get_bind().dialect.name.lower())
        products_before = db.execute(text("SELECT COUNT(*) FROM products")).scalar() or 0

        # Foreign keys o'chirish
        bind = db.get_bind()
        dialect = bind.dialect.name.lower()

        if dialect == "postgresql":
            try:
                with db.begin_nested():
                    db.execute(text("SET LOCAL session_replication_role = 'replica';"))
            except Exception:
                pass
        elif dialect == "mysql":
            try:
                db.execute(text("SET FOREIGN_KEY_CHECKS = 0;"))
            except Exception:
                pass
        elif dialect == "sqlite":
            try:
                db.execute(text("PRAGMA foreign_keys = OFF;"))
            except Exception:
                pass

        quote = "`" if dialect == "mysql" else '"'
        executed_count = 0
        # Bola jadvallar avval o'chiriladi, ota jadvallar avval yoziladi (FK buzilmaydi)
        commands = [f"DELETE FROM {quote}{t}{quote}" for t in reversed(tables)] + inserts
        for stmt in commands:
            try:
                # ":" belgisini SQLAlchemy parametr deb o'ylamasligi uchun
                db.execute(text(stmt.replace(":", "\\:")))
                executed_count += 1
            except Exception as stmt_err:
                db.rollback()
                raise HTTPException(
                    500,
                    f"SQL buyrug'ida xatolik (tiklash bekor qilindi, ma'lumotlar o'chirilmadi): {str(stmt_err)[:200]}",
                )

        if dialect == "postgresql":
            # Aks holda keyingi yangi yozuv "duplicate key" xatosini beradi
            for t in tables:
                if "id" in {col["name"] for col in inspect(engine).get_columns(t)}:
                    db.execute(text(
                        f"SELECT setval(pg_get_serial_sequence('{t}', 'id'), "
                        f"(SELECT COALESCE(MAX(id), 0) + 1 FROM \"{t}\"), false)"
                    ))

        if dialect == "postgresql":
            try:
                with db.begin_nested():
                    db.execute(text("SET LOCAL session_replication_role = 'origin';"))
            except Exception:
                pass
        elif dialect == "mysql":
            try:
                db.execute(text("SET FOREIGN_KEY_CHECKS = 1;"))
            except Exception:
                pass
        elif dialect == "sqlite":
            try:
                db.execute(text("PRAGMA foreign_keys = ON;"))
            except Exception:
                pass

        products_after = db.execute(text("SELECT COUNT(*) FROM products")).scalar() or 0
        if products_before > 0 and products_after == 0:
            db.rollback()
            raise HTTPException(
                400,
                "Tiklash bekor qilindi: zaxira fayli mahsulotlarni bo'shatib yuborishi mumkin edi. Mavjud mahsulotlar saqlab qolindi!",
            )

        db.commit()

        return {
            "status": "ok",
            "message": f"Baza muvaffaqiyatli qayta tiklandi! ({executed_count} ta SQL buyrug'i ijro etildi).",
            "executed_statements": executed_count,
            "filename": file.filename,
        }
    except HTTPException:
        db.rollback()
        raise
    except Exception:
        db.rollback()
        raise HTTPException(500, "Bazani tiklashda ichki xatolik yuz berdi")
