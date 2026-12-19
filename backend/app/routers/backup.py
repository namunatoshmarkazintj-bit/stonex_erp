import io
import csv
import re
import zipfile
from datetime import datetime
from fastapi import APIRouter, Depends, HTTPException, UploadFile, File
from fastapi.responses import Response, StreamingResponse
from sqlalchemy.orm import Session
from sqlalchemy import text, inspect

from ..database import get_db, engine
from ..deps import require_roles
from .. import roles
from .. import models as m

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
    "notifications",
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
    """Faqat to'liq va shu dastur yaratgan zaxirani qabul qiladi: (o'chiriladigan jadvallar, INSERT lar)."""
    if _COMPLETE_MARK not in sql_text:
        raise HTTPException(400, "Bu to'liq StoneX zaxirasi emas. Hech narsa o'zgartirilmadi.")
    deletes: set[str] = set()
    inserts: list[str] = []
    for stmt in _split_sql(sql_text, dialect):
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
        filename = f"stonex_backup_{datetime.now().strftime('%Y%m%d_%H%M%S')}.sql"

        bind = db.get_bind()
        dialect = bind.dialect.name.lower()

        def q(name: str) -> str:
            return f'"{name}"' if dialect in ("postgresql", "sqlite") else f'`{name}`'

        out = io.StringIO()
        out.write(f"-- ========================================================\n")
        out.write(f"-- STONEX ERP (NTJ - NAMUNA TOSH JILO) TO'LIQ ZAXIRA NUSXASI\n")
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

        sql_content = out.getvalue()
        return Response(
            content=sql_content,
            media_type="application/sql",
            headers={
                "Content-Disposition": f"attachment; filename={filename}",
                "X-Backup-Stats": "; ".join(table_stats),
            },
        )
    except Exception as e:
        raise HTTPException(500, f"SQL zaxira nusxasini yaratishda xatolik: {e}")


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
        filename = f"stonex_excel_data_{now_str}.zip"
        return StreamingResponse(
            zip_buffer,
            media_type="application/zip",
            headers={"Content-Disposition": f"attachment; filename={filename}"},
        )
    except Exception as e:
        raise HTTPException(500, f"Excel ma'lumotlarini yuklashda xatolik: {e}")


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
    except Exception as e:
        db.rollback()
        raise HTTPException(500, f"Bazani tiklashda xatolik yuz berdi: {e}")
