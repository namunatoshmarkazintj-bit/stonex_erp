import calendar
import json
import hashlib
import hmac
import secrets
import time as time_mod
from datetime import datetime, timedelta, timezone, time as dt_time
from decimal import Decimal
from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel
from sqlalchemy import select
from sqlalchemy.orm import Session

from .. import roles
from ..database import get_db
from ..config import settings
from ..deps import get_current_user, require_roles
from ..models import UZB_TZ, AppSetting, Attendance, AttendanceScan, StaffBadge, User, Delivery, Expense, get_server_now
from ..schemas import (
    AttendanceBulkCheckIn,
    AttendanceCheckIn,
    AttendanceCheckOut,
    AttendanceOut,
    AttendanceRecordIn,
    SalaryReportItem,
)

router = APIRouter(prefix="/attendance", tags=["attendance"])

# Standart smena va ish vaqti parametrlari
_shift_config = {
    "start_time": "09:00",
    "end_time": "18:00",
    "daily_hours": 8,
    "grace_minutes": 10,
    "minute_penalty": True,
    "overtime_enabled": True,
    "auto_checkout": True,
}

# To'langan oyliklar to'plami va summalari (in-memory + expense sinxronizatsiyasi)
_paid_salaries: dict[str, Decimal] = {}  # "user_id:YYYY-MM" -> Decimal(amount)
_manual_bonuses: dict[str, Decimal] = {}  # "user_id:YYYY-MM" -> Decimal(amount)


_SHIFT_KEY = "attendance_shift_config"


def _load_shift_config(db: Session) -> dict:
    """Sozlamalar bazada saqlanadi: server qayta ishga tushganda 09:00 ga qaytib ketmaydi."""
    row = db.get(AppSetting, _SHIFT_KEY)
    if row is not None:
        try:
            saved = json.loads(row.value)
            _shift_config.update({k: v for k, v in saved.items() if k in _shift_config})
        except (ValueError, TypeError):
            pass
    return _shift_config


def _is_late(check_in: datetime | None) -> bool:
    """Ish boshlanish vaqti + kechikish chegarasidan keyin kelgan bo'lsa kechikkan."""
    if check_in is None:
        return False
    cin = check_in.replace(tzinfo=None) if check_in.tzinfo else check_in
    start_h, start_m = [int(x) for x in _shift_config["start_time"].split(":")]
    expected = datetime.combine(cin.date(), dt_time(start_h, start_m))
    return (cin - expected).total_seconds() > int(_shift_config.get("grace_minutes", 10)) * 60


def _fix_stale_late(db: Session, records: list[Attendance]) -> None:
    """Vaqti to'g'rilangan, lekin "kechikkan" bo'lib qolgan yozuvlarni tuzatadi."""
    changed = False
    for r in records:
        if r.status == "late" and r.check_in and not _is_late(r.check_in):
            r.status = "present"
            changed = True
    if changed:
        try:
            db.commit()
        except Exception:
            db.rollback()


def _today_str() -> str:
    return get_server_now().strftime("%Y-%m-%d")


def _calc_hours(check_in: datetime | None, check_out: datetime | None) -> Decimal:
    if not check_in or not check_out:
        return Decimal(0)
    cin = check_in.replace(tzinfo=None) if check_in.tzinfo else check_in
    cout = check_out.replace(tzinfo=None) if check_out.tzinfo else check_out
    diff = (cout - cin).total_seconds()
    hours = max(0.0, diff / 3600.0)
    return Decimal(str(round(hours, 2)))


def _apply_auto_checkout(db: Session, records: list[Attendance]) -> None:
    """Ketdi qilinmagan bo'lsa, ish vaqti tugaganidan so'ng (18:00) avtomatik ketdi qiladi."""
    if not _shift_config.get("auto_checkout", True):
        return

    now = get_server_now()
    today = _today_str()
    end_h, end_m = [int(x) for x in _shift_config["end_time"].split(":")]
    changed = False

    for r in records:
        if r.check_in and not r.check_out and _is_scan_record(r):
            # Skaner yozuvi: ish vaqti tugagach ochiq qolgan oxirgi kirish smena oxirida yopiladi,
            # tanaffuslar (tasdiqlangan chiqishlar) ishlagan soatga qo'shilmaydi
            if _rebuild_from_scans(db, r.user_id, r.date, commit=False):
                changed = True
            continue
        if r.check_in and not r.check_out:
            rec_date = datetime.strptime(r.date, "%Y-%m-%d").date()
            shift_end = datetime.combine(rec_date, dt_time(end_h, end_m))
            # Agar o'tgan kun bo'lsa yoki bugun 18:00 dan o'tgan bo'lsa
            if r.date < today or (r.date == today and now >= shift_end):
                r.check_out = shift_end
                r.worked_hours = _calc_hours(r.check_in, shift_end)
                auto_tag = f"Avtomatik ketdi ({_shift_config['end_time']})"
                if not r.note:
                    r.note = auto_tag
                elif auto_tag not in r.note:
                    r.note = f"{r.note} · {auto_tag}"
                changed = True

    if changed:
        try:
            db.commit()
        except Exception:
            db.rollback()


@router.get("", response_model=list[AttendanceOut])
def list_attendance(
    date: str | None = None,
    month: str | None = None,
    user_id: int | None = None,
    db: Session = Depends(get_db),
    user: User = Depends(get_current_user),
):
    q = select(Attendance).order_by(Attendance.date.desc(), Attendance.id.desc())
    if date:
        q = q.where(Attendance.date == date)
    elif month:
        q = q.where(Attendance.date.startswith(month))

    if user_id:
        if user.role != roles.ADMIN and user.id != user_id:
            raise HTTPException(403, "Ruxsat berilmagan")
        q = q.where(Attendance.user_id == user_id)
    elif user.role != roles.ADMIN:
        q = q.where(Attendance.user_id == user.id)

    records = db.scalars(q).all()
    _load_shift_config(db)
    _fix_stale_late(db, records)
    _apply_auto_checkout(db, records)
    out = []
    for r in records:
        u_name = r.user.full_name if r.user else None
        out.append(
            AttendanceOut(
                id=r.id,
                user_id=r.user_id,
                user_name=u_name,
                date=r.date,
                check_in=r.check_in,
                check_out=r.check_out,
                worked_hours=r.worked_hours,
                status=r.status,
                note=r.note,
            )
        )
    return out


@router.post("/check-in", response_model=AttendanceOut)
def check_in(
    data: AttendanceCheckIn,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    if current_user.role != roles.ADMIN and current_user.id != data.user_id:
        raise HTTPException(403, "Boshqa xodim nomidan kirish belgilab bo'lmaydi")

    u = db.get(User, data.user_id)
    if not u or not u.is_active:
        raise HTTPException(404, "Xodim topilmadi")

    date_str = data.date or _today_str()
    record = db.scalar(
        select(Attendance).where(
            Attendance.user_id == data.user_id, Attendance.date == date_str
        )
    )

    now = data.check_in or get_server_now()
    if now.tzinfo:
        now = now.replace(tzinfo=None)
    _load_shift_config(db)
    is_late = _is_late(now)

    if record:
        record.check_in = now
        if record.check_out:
            record.worked_hours = _calc_hours(now, record.check_out)
        if record.status in ("present", "late"):
            record.status = "late" if is_late else "present"
        if data.note:
            record.note = data.note
    else:
        record = Attendance(
            user_id=data.user_id,
            date=date_str,
            check_in=now,
            status="late" if is_late else "present",
            note=data.note,
        )
        db.add(record)

    db.commit()
    db.refresh(record)
    return AttendanceOut(
        id=record.id,
        user_id=record.user_id,
        user_name=u.full_name,
        date=record.date,
        check_in=record.check_in,
        check_out=record.check_out,
        worked_hours=record.worked_hours,
        status=record.status,
        note=record.note,
    )


@router.post("/check-out", response_model=AttendanceOut)
def check_out(
    data: AttendanceCheckOut,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    if current_user.role != roles.ADMIN and current_user.id != data.user_id:
        raise HTTPException(403, "Ruxsat berilmagan")

    u = db.get(User, data.user_id)
    if not u:
        raise HTTPException(404, "Xodim topilmadi")

    date_str = data.date or _today_str()
    record = db.scalar(
        select(Attendance).where(
            Attendance.user_id == data.user_id, Attendance.date == date_str
        )
    )

    now = data.check_out or get_server_now()
    if not record:
        record = Attendance(
            user_id=data.user_id,
            date=date_str,
            check_out=now,
            status="present",
            note=data.note,
        )
        db.add(record)
    else:
        record.check_out = now
        record.worked_hours = _calc_hours(record.check_in, now)
        if data.note:
            record.note = data.note

    db.commit()
    db.refresh(record)
    return AttendanceOut(
        id=record.id,
        user_id=record.user_id,
        user_name=u.full_name,
        date=record.date,
        check_in=record.check_in,
        check_out=record.check_out,
        worked_hours=record.worked_hours,
        status=record.status,
        note=record.note,
    )


@router.post("/bulk-check-in", response_model=list[AttendanceOut])
def bulk_check_in(
    data: AttendanceBulkCheckIn,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    if current_user.role != roles.ADMIN:
        raise HTTPException(403, "Faqat admin barcha xodimlarni bir vaqtda keldi qila oladi")

    date_str = data.date or _today_str()
    now = data.check_in or get_server_now()
    if now.tzinfo:
        now = now.replace(tzinfo=None)
    _load_shift_config(db)
    is_late = _is_late(now)

    results = []
    for uid in data.user_ids:
        u = db.get(User, uid)
        if not u or not u.is_active:
            continue
        record = db.scalar(
            select(Attendance).where(
                Attendance.user_id == uid, Attendance.date == date_str
            )
        )
        if record:
            if not record.check_in:
                record.check_in = now
                record.status = "late" if is_late else "present"
            if record.check_out:
                record.worked_hours = _calc_hours(record.check_in, record.check_out)
        else:
            record = Attendance(
                user_id=uid,
                date=date_str,
                check_in=now,
                worked_hours=Decimal(0),
                status="late" if is_late else "present",
            )
            db.add(record)
        results.append((record, u.full_name))

    db.commit()
    out = []
    for rec, uname in results:
        db.refresh(rec)
        out.append(
            AttendanceOut(
                id=rec.id,
                user_id=rec.user_id,
                user_name=uname,
                date=rec.date,
                check_in=rec.check_in,
                check_out=rec.check_out,
                worked_hours=rec.worked_hours,
                status=rec.status,
                note=rec.note,
            )
        )
    return out


@router.post("/record", response_model=AttendanceOut)
def record_attendance(
    data: AttendanceRecordIn,
    db: Session = Depends(get_db),
    _: User = Depends(require_roles(roles.ADMIN)),
):
    u = db.get(User, data.user_id)
    if not u:
        raise HTTPException(404, "Xodim topilmadi")

    if data.id:
        rec = db.get(Attendance, data.id)
        if not rec:
            raise HTTPException(404, "Davomat yozuvi topilmadi")
    else:
        rec = db.scalar(
            select(Attendance).where(
                Attendance.user_id == data.user_id, Attendance.date == data.date
            )
        )
        if not rec:
            rec = Attendance(user_id=data.user_id, date=data.date)
            db.add(rec)

    rec.check_in = data.check_in
    rec.check_out = data.check_out
    rec.status = data.status
    # Kelish vaqti to'g'rilansa, eski "kechikkan" holati qolib ketmasin.
    # "Vaqtida" ni admin o'zi tanlasa (masalan, ruxsat olgan), u hurmat qilinadi.
    _load_shift_config(db)
    if rec.status == "late" and not _is_late(rec.check_in):
        rec.status = "present"
    rec.note = data.note
    if data.worked_hours > 0:
        rec.worked_hours = data.worked_hours
    elif data.check_in and data.check_out:
        rec.worked_hours = _calc_hours(data.check_in, data.check_out)

    db.commit()
    db.refresh(rec)
    return AttendanceOut(
        id=rec.id,
        user_id=rec.user_id,
        user_name=u.full_name,
        date=rec.date,
        check_in=rec.check_in,
        check_out=rec.check_out,
        worked_hours=rec.worked_hours,
        status=rec.status,
        note=rec.note,
    )


class ShiftConfigIn(BaseModel):
    start_time: str | None = None  # HH:MM
    end_time: str | None = None    # HH:MM
    daily_hours: int | None = None
    grace_minutes: int | None = None
    minute_penalty: bool | None = None
    overtime_enabled: bool | None = None
    auto_checkout: bool | None = None


class SalaryPaymentIn(BaseModel):
    user_id: int
    month: str  # YYYY-MM
    amount: Decimal
    note: str | None = None


class BonusIn(BaseModel):
    user_id: int
    month: str  # YYYY-MM
    amount: Decimal
    reason: str | None = None


@router.post("/add-bonus")
def add_bonus(
    data: BonusIn,
    db: Session = Depends(get_db),
    current_user: User = Depends(require_roles(roles.ADMIN, roles.CASHIER)),
):
    """Xodimga mukofot (bonus / premiya) qo'shish."""
    u = db.get(User, data.user_id)
    if not u:
        raise HTTPException(404, "Xodim topilmadi")

    key = f"{data.user_id}:{data.month}"
    _manual_bonuses[key] = _manual_bonuses.get(key, Decimal(0)) + data.amount

    # Chiqimlar jurnaliga qayd etish
    exp = Expense(
        type="expense",
        category="Mukofot / Bonus",
        amount=data.amount,
        payment_method="cash",
        note=f"Mukofot: {u.full_name} ({data.month})" + (f" — {data.reason}" if data.reason else ""),
        created_by=current_user.id,
    )
    db.add(exp)
    db.commit()

    return {"ok": True, "user_id": data.user_id, "month": data.month, "amount": float(data.amount)}


@router.get("/shift-config")
def get_shift_config(db: Session = Depends(get_db), _: User = Depends(get_current_user)):
    """Ish vaqti va davomat qoidalarini olish."""
    return _load_shift_config(db)


@router.post("/shift-config")
def update_shift_config(
    data: ShiftConfigIn,
    db: Session = Depends(get_db),
    _: User = Depends(require_roles(roles.ADMIN)),
):
    """Ish vaqti va davomat qoidalarini sozlash (faqat admin)."""
    _load_shift_config(db)
    for t in (data.start_time, data.end_time):
        if t is not None:
            try:
                datetime.strptime(t, "%H:%M")
            except ValueError:
                raise HTTPException(400, "Vaqt HH:MM ko'rinishida bo'lishi kerak")
    if data.start_time is not None:
        _shift_config["start_time"] = data.start_time
    if data.end_time is not None:
        _shift_config["end_time"] = data.end_time
    if data.daily_hours is not None:
        _shift_config["daily_hours"] = data.daily_hours
    if data.grace_minutes is not None:
        _shift_config["grace_minutes"] = data.grace_minutes
    if data.minute_penalty is not None:
        _shift_config["minute_penalty"] = data.minute_penalty
    if data.overtime_enabled is not None:
        _shift_config["overtime_enabled"] = data.overtime_enabled
    if data.auto_checkout is not None:
        _shift_config["auto_checkout"] = data.auto_checkout
    row = db.get(AppSetting, _SHIFT_KEY)
    if row is None:
        db.add(AppSetting(key=_SHIFT_KEY, value=json.dumps(_shift_config)))
    else:
        row.value = json.dumps(_shift_config)
    db.commit()
    # Yangi vaqtga ko'ra endi kechikmagan yozuvlar ham to'g'rilanadi
    _fix_stale_late(db, db.scalars(select(Attendance).where(Attendance.status == "late")).all())
    return _shift_config


@router.post("/pay-salary")
def pay_salary(
    data: SalaryPaymentIn,
    db: Session = Depends(get_db),
    current_user: User = Depends(require_roles(roles.ADMIN, roles.CASHIER)),
):
    """Xodimga maosh to'langanini belgilash va chiqimga yozish."""
    u = db.get(User, data.user_id)
    if not u:
        raise HTTPException(404, "Xodim topilmadi")

    key = f"{data.user_id}:{data.month}"
    _paid_salaries[key] = _paid_salaries.get(key, Decimal(0)) + data.amount

    # Chiqimlar jurnaliga qayd etish
    exp = Expense(
        type="expense",
        category="Ish haqi / Avans",
        amount=data.amount,
        payment_method="cash",
        note=data.note or f"Oylik / Avans to‘lovi: {u.full_name} ({data.month})",
        created_by=current_user.id,
    )
    db.add(exp)
    db.commit()

    return {"ok": True, "user_id": data.user_id, "month": data.month, "amount": float(data.amount)}


@router.get("/salary-report", response_model=list[SalaryReportItem])
def get_salary_report(
    month: str = Query(..., description="YYYY-MM formati"),
    # Eski ilovalar 26 yuboradi: e'tiborsiz qoldiriladi, oydagi kunlar kalendardan olinadi
    total_working_days: int | None = Query(None, ge=1, le=31),
    db: Session = Depends(get_db),
    _: User = Depends(require_roles(roles.ADMIN, roles.HEAD)),
):
    # Xo'jayinga (admin) oylik to'lanmaydi - ro'yxatdan chiqariladi!
    users = db.scalars(
        select(User).where(User.is_active == True, User.role != roles.ADMIN).order_by(User.id)
    ).all()
    return _salary_report(db, month, users)


def _month_days(month: str) -> int:
    try:
        year, mon = (int(x) for x in month.split("-"))
        return calendar.monthrange(year, mon)[1]
    except (ValueError, calendar.IllegalMonthError):
        raise HTTPException(400, "Oy YYYY-MM ko'rinishida bo'lishi kerak")


def _salary_report(db: Session, month: str, users) -> list[SalaryReportItem]:
    """Berilgan xodimlar uchun oylik hisobi (admin hisoboti va xodimning o'z kabineti bir xil hisoblaydi)."""
    total_working_days = _month_days(month)
    ids = [u.id for u in users]
    attendances = db.scalars(
        select(Attendance).where(Attendance.date.startswith(month), Attendance.user_id.in_(ids))
    ).all() if ids else []
    _load_shift_config(db)
    _fix_stale_late(db, attendances)
    _apply_auto_checkout(db, attendances)

    user_att: dict[int, list[Attendance]] = {}
    for a in attendances:
        user_att.setdefault(a.user_id, []).append(a)

    start_h, start_m = [int(x) for x in _shift_config["start_time"].split(":")]
    grace_m = _shift_config.get("grace_minutes", 10)
    standard_daily_h = Decimal(str(_shift_config.get("daily_hours", 8)))

    report: list[SalaryReportItem] = []
    for u in users:
        atts = user_att.get(u.id, [])
        worked_atts = [a for a in atts if a.status != "absent"]
        days_worked = len(worked_atts)
        hours_worked = sum((a.worked_hours for a in worked_atts), Decimal(0))
        days_late = sum(1 for a in atts if a.status == "late")

        base_sal = u.salary or Decimal(0)
        sal_type = u.salary_type or "monthly"

        # Oylik to'langanligini tekshirish (jami to'langan summa)
        pay_key = f"{u.id}:{month}"
        paid_expenses = db.scalars(
            select(Expense).where(
                Expense.type == "expense",
                Expense.category.ilike("%ish haqi%"),
                Expense.note.ilike(f"%{u.full_name}%({month})%"),
            )
        ).all()
        expense_paid = sum((e.amount for e in paid_expenses), Decimal(0))
        mem_paid = _paid_salaries.get(pay_key, Decimal(0))
        paid_amount = max(expense_paid, mem_paid)

        # Mukofotlar (Bonus / Premiya)
        mem_bonus = _manual_bonuses.get(pay_key, Decimal(0))
        bonus_expenses = db.scalars(
            select(Expense).where(
                Expense.type == "expense",
                Expense.category.ilike("%mukofot%"),
                Expense.note.ilike(f"%{u.full_name}%({month})%"),
            )
        ).all()
        expense_bonus = sum((e.amount for e in bonus_expenses), Decimal(0))
        total_manual_bonus = max(mem_bonus, expense_bonus)

        # Stavka bo'yicha stavka koeffitsientlari
        if total_working_days > 0:
            day_rate = base_sal / Decimal(total_working_days)
        else:
            day_rate = Decimal(0)
        hourly_rate = (day_rate / standard_daily_h) if standard_daily_h > 0 else Decimal(0)
        minute_rate = hourly_rate / Decimal(60)

        # Minutbay kechikish jarimalari hisobi
        total_late_minutes = 0
        total_overtime_hours = Decimal(0)

        for a in worked_atts:
            if a.check_in:
                cin = a.check_in.replace(tzinfo=None) if a.check_in.tzinfo else a.check_in
                expected_start = datetime.combine(cin.date(), dt_time(start_h, start_m))
                diff_seconds = (cin - expected_start).total_seconds()
                if diff_seconds > (grace_m * 60):
                    total_late_minutes += int(diff_seconds // 60)

            # Ko'p ishlasa ish haqi qo'shiladi (Overtime)
            if _shift_config.get("overtime_enabled", True) and a.worked_hours > standard_daily_h:
                total_overtime_hours += (a.worked_hours - standard_daily_h)

        # Haydovchi reysbay hisobi
        if sal_type == "trip" or u.role == roles.DRIVER:
            completed_deliveries = db.scalars(
                select(Delivery).where(
                    Delivery.status == "delivered",
                    Delivery.driver_name.ilike(f"%{u.full_name}%"),
                )
            ).all()
            month_deliveries = [
                d for d in completed_deliveries
                if (d.delivered_time and d.delivered_time.strftime("%Y-%m") == month)
                or (not d.delivered_time and d.created_at and d.created_at.strftime("%Y-%m") == month)
            ]
            if base_sal > 0:
                calc_sal = base_sal * Decimal(len(month_deliveries))
            else:
                calc_sal = sum((d.delivery_fee or Decimal(0) for d in month_deliveries), Decimal(0))
            days_worked = len(month_deliveries) if month_deliveries else days_worked
            deduction = Decimal(0)
            bonus = total_manual_bonus
            net = calc_sal + bonus
        elif sal_type == "daily":
            calc_sal = base_sal * Decimal(days_worked)
            deduction = Decimal(str(round(float(total_late_minutes * float(minute_rate)), 2))) if _shift_config.get("minute_penalty", True) else Decimal(str(round(float(base_sal * Decimal(0.1) * Decimal(days_late)), 2)))
            bonus = Decimal(str(round(float(total_overtime_hours * hourly_rate), 2))) + total_manual_bonus
            net = max(Decimal(0), calc_sal + bonus - deduction)
        elif sal_type == "hourly":
            calc_sal = base_sal * hours_worked
            deduction = Decimal(str(round(float(total_late_minutes * float(minute_rate)), 2)))
            bonus = total_manual_bonus
            net = max(Decimal(0), calc_sal + bonus - deduction)
        else:  # monthly
            calc_sal = Decimal(str(round(float(day_rate * Decimal(days_worked)), 2)))
            if _shift_config.get("minute_penalty", True) and total_late_minutes > 0:
                deduction = Decimal(str(round(float(Decimal(total_late_minutes) * minute_rate), 2)))
            else:
                deduction = Decimal(str(round(float(day_rate * Decimal(0.1) * Decimal(days_late)), 2)))
            bonus = Decimal(str(round(float(total_overtime_hours * hourly_rate), 2))) + total_manual_bonus
            net = max(Decimal(0), calc_sal + bonus - deduction)

        remaining_salary = max(Decimal(0), net - paid_amount)
        is_paid = (paid_amount >= net and net > 0) or (paid_amount > 0 and remaining_salary == 0)

        report.append(
            SalaryReportItem(
                user_id=u.id,
                full_name=u.full_name,
                role=u.role,
                base_salary=base_sal,
                salary_type=sal_type,
                days_worked=days_worked,
                month_days=total_working_days,
                hours_worked=hours_worked,
                days_late=days_late,
                calculated_salary=calc_sal,
                bonus=bonus,
                deduction=deduction,
                net_salary=net,
                paid_amount=paid_amount,
                remaining_salary=remaining_salary,
                is_paid=is_paid,
            )
        )

    return report


@router.get("/my-salary")
def my_salary(
    month: str = Query(..., description="YYYY-MM formati"),
    db: Session = Depends(get_db),
    user: User = Depends(get_current_user),
):
    """Xodim kabineti: faqat O'ZINING shu oydagi davomati, ishlab topgani, ish orasida olgan pullari
    (avans/oylik) va oy oxirida qoladigan puli. Boshqa xodimning ma'lumoti hech qachon qaytmaydi."""
    _month_days(month)
    item = _salary_report(db, month, [user])[0]
    name_pat = f"%{user.full_name}%({month})%"

    def _rows(cat: str):
        rows = db.scalars(
            select(Expense).where(
                Expense.type == "expense",
                Expense.category.ilike(cat),
                Expense.note.ilike(name_pat),
            ).order_by(Expense.created_at)
        ).all()
        return [{"date": e.created_at.isoformat() if e.created_at else None,
                 "amount": e.amount, "note": e.note} for e in rows]

    days = db.scalars(
        select(Attendance).where(Attendance.user_id == user.id, Attendance.date.startswith(month))
        .order_by(Attendance.date)
    ).all()
    return {
        "report": item,
        "payments": _rows("%ish haqi%"),
        "bonuses": _rows("%mukofot%"),
        "days": [{"date": a.date, "status": a.status, "check_in": a.check_in, "check_out": a.check_out,
                  "worked_hours": a.worked_hours} for a in days],
    }


# ======================================================================================
# Eshikdagi QR skaner: kirish / chiqish
# ======================================================================================
SCAN_WINDOW = timedelta(minutes=15)  # shu vaqt ichidagi teskari skan juftligi hisoblanmaydi
SCAN_REPEAT = timedelta(seconds=20)  # skaner bitta kartani ikki marta o'qib yuborsa — bitta skan
SCAN_TAG = "Skaner"
BADGE_PREFIX = "NKX1-"
_SCAN_ROLES = (roles.ADMIN, roles.HEAD, roles.CASHIER, roles.FOREMAN)


def _is_scan_record(r: Attendance) -> bool:
    return bool(r.note) and r.note.startswith(SCAN_TAG)


def _day_bounds(date_str: str) -> tuple[datetime, datetime]:
    d = datetime.strptime(date_str, "%Y-%m-%d")
    return d, d + timedelta(days=1)


def _rebuild_from_scans(db: Session, user_id: int, date_str: str, commit: bool = True) -> bool:
    """Kunlik davomatni o'sha kunning bekor qilinmagan skanlaridan qayta hisoblaydi.
    Kirish–chiqish oralig'lari qo'shiladi (tasdiqlangan tanaffus ishlagan vaqtga kirmaydi).
    Ish vaqti tugagach ham ochiq qolgan kirish smena oxirida yopiladi."""
    _load_shift_config(db)
    start, end = _day_bounds(date_str)
    scans = db.scalars(
        select(AttendanceScan).where(
            AttendanceScan.user_id == user_id, AttendanceScan.cancelled.is_(False),
            AttendanceScan.scanned_at >= start, AttendanceScan.scanned_at < end,
        ).order_by(AttendanceScan.scanned_at, AttendanceScan.id)
    ).all()
    rec = db.scalar(select(Attendance).where(Attendance.user_id == user_id, Attendance.date == date_str))

    if not scans:
        # Hamma skan bekor bo'lgan (kirib, 15 daqiqa ichida chiqib ketgan): skanerdan yozilgan kun o'chadi
        if rec is not None and _is_scan_record(rec):
            db.delete(rec)
            if commit:
                db.commit()
            return True
        return False

    total = timedelta(0)
    first_in = last_out = cur_in = None
    for sc in scans:
        if sc.kind == "in":
            if cur_in is None:
                cur_in = sc.scanned_at
                first_in = first_in or sc.scanned_at
        elif cur_in is not None:
            total += sc.scanned_at - cur_in
            last_out = sc.scanned_at
            cur_in = None

    note = f"{SCAN_TAG}: {len(scans)} ta skan"
    if cur_in is not None:
        end_h, end_m = [int(x) for x in _shift_config["end_time"].split(":")]
        shift_end = datetime.combine(start.date(), dt_time(end_h, end_m))
        now = get_server_now()
        if _shift_config.get("auto_checkout", True) and (date_str < _today_str() or now >= shift_end):
            close = max(shift_end, cur_in)
            total += close - cur_in
            last_out = close
            note += f" · Avtomatik ketdi ({_shift_config['end_time']})"
        else:
            last_out = None  # hali ichkarida

    hours = Decimal(str(round(total.total_seconds() / 3600.0, 2)))
    status = "late" if _is_late(first_in) else "present"
    if rec is None:
        rec = Attendance(user_id=user_id, date=date_str)
        db.add(rec)
    elif not _is_scan_record(rec) and rec.status not in ("present", "late"):
        status = rec.status  # admin "yarim kun" kabi holat qo'ygan bo'lsa saqlanadi
    rec.check_in = first_in
    rec.check_out = last_out
    rec.worked_hours = hours
    rec.status = status
    rec.note = note
    if commit:
        db.commit()
    return True


def _badge_for(db: Session, user: User, renew: bool = False) -> StaffBadge:
    b = db.get(StaffBadge, user.id)
    if b is None or renew:
        code = BADGE_PREFIX + secrets.token_urlsafe(12)
        if b is None:
            b = StaffBadge(user_id=user.id, code=code, created_at=get_server_now())
            db.add(b)
        else:
            b.code = code
            b.created_at = get_server_now()
        db.commit()
        db.refresh(b)
    return b


class ScanIn(BaseModel):
    code: str
    device: str | None = None
    # Oflayn saqlangan skan: eshikdagi kompyuterdagi asl skan vaqti (internet kelganda yuboriladi)
    scanned_at: datetime | None = None


PHONE_PREFIX = "NKX2-"   # server bergan bir martalik kod (internet bilan)
OFFLINE_PREFIX = "NKX3-"  # telefonning o'zi hosil qilgan kod, har 30 soniyada (0.1.6 gacha bo'lgan ilovalar)
OFFLINE_PREFIX_15 = "NKX4-"  # telefonning o'zi hosil qilgan kod, har 15 soniyada (0.1.7 dan)
PHONE_QR_TTL = 60  # soniya: server bergan NKX2 kod shuncha vaqt yaroqli
OFFLINE_STEP = 30
OFFLINE_STEP_15 = 15
OFFLINE_SKEW_SECONDS = 120  # telefon soati farqi uchun ±2 daqiqa
MAX_OFFLINE_AGE = timedelta(days=7)


def _phone_sig(user_id: int, exp: int, badge_code: str) -> str:
    msg = f"{user_id}:{exp}:{badge_code}".encode()
    return hmac.new(settings.secret_key.encode(), msg, hashlib.sha256).hexdigest()[:24]


def _phone_key(user_id: int, badge_code: str) -> str:
    """Telefon kaliti: faqat shu xodim va shu karta uchun; karta yangilansa kalit ham almashadi."""
    msg = f"phone:{user_id}:{badge_code}".encode()
    return hmac.new(settings.secret_key.encode(), msg, hashlib.sha256).hexdigest()


def _offline_sig(key_hex: str, user_id: int, step: int, step_len: int = OFFLINE_STEP) -> str:
    # 30 soniyalik (eski) kod: "id:qadam"; 15 soniyalik: "id:qadam:15" — biri ikkinchisiga aylantirilmaydi
    msg = f"{user_id}:{step}" if step_len == OFFLINE_STEP else f"{user_id}:{step}:{step_len}"
    return hmac.new(key_hex.encode(), msg.encode(), hashlib.sha256).hexdigest()[:24]


@router.get("/my-qr")
def my_qr(db: Session = Depends(get_db), user: User = Depends(get_current_user)):
    """Xodim telefonidagi kirish QR kodi: 60 soniya yaroqli va bir martalik.
    Rasmga olib boshqaga yuborilsa ham u tez eskiradi; karta yangilansa (renew) eski QR lar ham ishlamaydi."""
    if user.role in (roles.ADMIN, roles.MASTER):
        raise HTTPException(404, "Xo'jayin uchun kirish kartasi yo'q")
    b = _badge_for(db, user)
    exp = int(time_mod.time()) + PHONE_QR_TTL
    code = f"{PHONE_PREFIX}{user.id}-{exp}-{_phone_sig(user.id, exp, b.code)}"
    return {"code": code, "expires_in": PHONE_QR_TTL, "full_name": user.full_name}


@router.get("/my-qr-key")
def my_qr_key(db: Session = Depends(get_db), user: User = Depends(get_current_user)):
    """Telefon internetsiz ham kirish kodini o'zi hosil qilishi uchun kalit (faqat o'ziga).
    Kod: NKX4-{id}-{qadam}-{HMAC(kalit, "id:qadam:15")[:24]}, qadam = epoch // 15 (har 15 soniyada).
    Eski ilovalarning NKX3 (30 soniya, "id:qadam") kodlari ham qabul qilinadi."""
    if user.role in (roles.ADMIN, roles.MASTER):
        raise HTTPException(404, "Xo'jayin uchun kirish kartasi yo'q")
    b = _badge_for(db, user)
    return {"user_id": user.id, "key": _phone_key(user.id, b.code), "step": OFFLINE_STEP_15}


def _badge_from_phone_code(db: Session, code: str, at_epoch: int) -> tuple[StaffBadge, str]:
    try:
        uid_s, exp_s, sig = code[len(PHONE_PREFIX):].split("-", 2)
        uid, exp = int(uid_s), int(exp_s)
    except ValueError:
        raise HTTPException(404, "QR karta tanilmadi")
    b = db.get(StaffBadge, uid)
    if b is None or not hmac.compare_digest(sig, _phone_sig(uid, exp, b.code)):
        raise HTTPException(404, "QR karta tanilmadi")
    if exp < at_epoch or exp > at_epoch + PHONE_QR_TTL + 30:
        raise HTTPException(410, "QR kod eskirgan: telefonda yangisi chiqadi, qayta ko'rsating")
    return b, sig


def _badge_from_offline_code(db: Session, code: str, at_epoch: int,
                             prefix: str, step_len: int) -> tuple[StaffBadge, str]:
    try:
        uid_s, step_s, sig = code[len(prefix):].split("-", 2)
        uid, step = int(uid_s), int(step_s)
    except ValueError:
        raise HTTPException(404, "QR karta tanilmadi")
    b = db.get(StaffBadge, uid)
    if b is None or not hmac.compare_digest(sig, _offline_sig(_phone_key(uid, b.code), uid, step, step_len)):
        raise HTTPException(404, "QR karta tanilmadi")
    if abs(step - at_epoch // step_len) > OFFLINE_SKEW_SECONDS // step_len:
        raise HTTPException(410, "QR kod eskirgan: telefon soatini tekshiring va yangi kodni ko'rsating")
    return b, sig


def _replay_day(db: Session, user_id: int, date_str: str) -> None:
    """Kunning barcha skanlarini vaqt tartibida qayta o'qiydi: kirdi/chiqdi va 15 daqiqalik bekor qilish
    skanlar serverga qaysi tartibda kelganiga bog'liq bo'lmaydi (oflayn navbat kechikib kelsa ham)."""
    start, end = _day_bounds(date_str)
    scans = db.scalars(select(AttendanceScan).where(
        AttendanceScan.user_id == user_id, AttendanceScan.scanned_at >= start, AttendanceScan.scanned_at < end,
    ).order_by(AttendanceScan.scanned_at, AttendanceScan.id)).all()
    active: list[AttendanceScan] = []
    for sc in scans:
        kind = "out" if (active and active[-1].kind == "in") else "in"
        sc.kind = kind
        sc.cancelled = False
        prev = active[-1] if active else None
        if prev is not None and sc.scanned_at - prev.scanned_at < SCAN_WINDOW:
            prev.cancelled = True
            sc.cancelled = True
            active.pop()
        else:
            active.append(sc)


@router.post("/scan")
def scan(data: ScanIn, db: Session = Depends(get_db), actor: User = Depends(require_roles(*_SCAN_ROLES))):
    """Eshikdagi skaner: toq skan — kirdi, juft — chiqdi. 15 daqiqa ichidagi teskari skan
    oldingisi bilan birga bekor bo'ladi (narsa qolgan, boshqa ish bilan kirgan va h.k.).
    Kod — qog'oz karta (NKX1-), server bergan telefon kodi (NKX2-) yoki telefonning o'zi hosil qilgan kod (NKX3-).
    scanned_at berilsa — oflayn saqlangan skan, o'sha vaqt bilan yoziladi."""
    server_now = get_server_now()
    if data.scanned_at is not None:
        t_aware = data.scanned_at if data.scanned_at.tzinfo else data.scanned_at.replace(tzinfo=UZB_TZ)
        when = t_aware.astimezone(UZB_TZ).replace(tzinfo=None)
        at_epoch = int(t_aware.timestamp())
        if when > server_now + timedelta(minutes=2) or when < server_now - MAX_OFFLINE_AGE:
            raise HTTPException(400, "Skan vaqti noto'g'ri (kelajakda yoki 7 kundan eski)")
    else:
        when, at_epoch = server_now, int(time_mod.time())

    code = (data.code or "").strip()
    sig: str | None = None
    if code.startswith(OFFLINE_PREFIX_15):
        badge, sig = _badge_from_offline_code(db, code, at_epoch, OFFLINE_PREFIX_15, OFFLINE_STEP_15)
    elif code.startswith(OFFLINE_PREFIX):
        badge, sig = _badge_from_offline_code(db, code, at_epoch, OFFLINE_PREFIX, OFFLINE_STEP)
    elif code.startswith(PHONE_PREFIX):
        badge, sig = _badge_from_phone_code(db, code, at_epoch)
    else:
        badge = db.scalar(select(StaffBadge).where(StaffBadge.code == code)) if code else None
    if badge is None:
        raise HTTPException(404, "QR karta tanilmadi")
    # Bitta xodimning bir vaqtdagi skanlari navbat bilan yoziladi
    user = db.get(User, badge.user_id, with_for_update=True)
    if user is None or not user.is_active or user.is_archived:
        raise HTTPException(404, "Bu karta egasi faol xodim emas")

    # Telefon kodi bir martalik: shu imzo bilan skan bor bo'lsa — qayta ishlatish (rasmga olib yuborilgan)
    if sig is not None:
        used = db.scalar(select(AttendanceScan).where(AttendanceScan.token_sig == sig).limit(1))
        if used is not None:
            if abs((used.scanned_at - when).total_seconds()) < SCAN_REPEAT.total_seconds():
                return _scan_out(user, used, "repeat", "Bu skan allaqachon saqlangan")  # navbat qayta yuborildi
            raise HTTPException(409, "Bu QR kod allaqachon ishlatilgan: telefonda yangisini ko'rsating")

    # Skaner kartani ikki marta o'qisa yoki oflayn navbat qayta yuborilsa — yangi skan yozilmaydi
    near = db.scalar(select(AttendanceScan).where(
        AttendanceScan.user_id == user.id,
        AttendanceScan.scanned_at > when - SCAN_REPEAT, AttendanceScan.scanned_at < when + SCAN_REPEAT,
    ).order_by(AttendanceScan.scanned_at.desc()).limit(1))
    if near is not None:
        return _scan_out(user, near, "repeat", "Bu karta hozirgina skanerlangan")

    day = when.strftime("%Y-%m-%d")
    sc = AttendanceScan(user_id=user.id, scanned_at=when, kind="in", device=(data.device or "")[:64] or None,
                        created_by=actor.id, token_sig=sig)
    db.add(sc)
    db.flush()
    _replay_day(db, user.id, day)
    db.flush()
    _rebuild_from_scans(db, user.id, day, commit=False)
    db.commit()
    db.refresh(sc)
    kind = sc.kind
    result = "cancelled_pair" if sc.cancelled else "confirmed_later"
    msg = {
        ("in", "confirmed_later"): "Kirdi. 15 daqiqadan keyin tasdiqlanadi",
        ("out", "confirmed_later"): "Chiqdi. 15 daqiqa ichida qaytmasa, chiqqan vaqtdan hisoblanadi",
        ("in", "cancelled_pair"): "Qaytdi: 15 daqiqa ichida — chiqish hisobga olinmadi",
        ("out", "cancelled_pair"): "Chiqdi: 15 daqiqa ichida — kirish hisobga olinmadi",
    }[(kind, result)]
    return _scan_out(user, sc, result, msg)


def _scan_out(user: User, sc: AttendanceScan, result: str, message: str) -> dict:
    return {"user_id": user.id, "full_name": user.full_name, "kind": sc.kind, "result": result,
            "scanned_at": sc.scanned_at, "confirm_at": sc.scanned_at + SCAN_WINDOW,
            "cancelled": sc.cancelled, "message": message}


@router.get("/scans")
def list_scans(date: str | None = None, db: Session = Depends(get_db),
               _: User = Depends(require_roles(*_SCAN_ROLES))):
    """Shu kungi skanlar (yangisi birinchi): kim, qachon, kirdi/chiqdi, bekor bo'lganmi, kutilyaptimi."""
    date_str = date or _today_str()
    try:
        start, end = _day_bounds(date_str)
    except ValueError:
        raise HTTPException(400, "Sana YYYY-MM-DD ko'rinishida bo'lishi kerak")
    now = get_server_now()
    rows = db.scalars(select(AttendanceScan).where(
        AttendanceScan.scanned_at >= start, AttendanceScan.scanned_at < end,
    ).order_by(AttendanceScan.scanned_at.desc(), AttendanceScan.id.desc()).limit(500)).all()
    names = {u.id: u.full_name for u in db.scalars(select(User).where(User.id.in_({r.user_id for r in rows})))} if rows else {}
    return [{"id": r.id, "user_id": r.user_id, "full_name": names.get(r.user_id, ""), "kind": r.kind,
             "scanned_at": r.scanned_at, "cancelled": r.cancelled,
             "pending": (not r.cancelled) and now - r.scanned_at < SCAN_WINDOW} for r in rows]


@router.get("/badge/{user_id}")
def get_badge(user_id: int, db: Session = Depends(get_db), _: User = Depends(require_roles(roles.ADMIN))):
    u = db.get(User, user_id)
    if u is None or u.role == roles.ADMIN or u.role == roles.MASTER:
        raise HTTPException(404, "Xodim topilmadi")
    b = _badge_for(db, u)
    return {"user_id": u.id, "full_name": u.full_name, "role": u.role, "code": b.code, "created_at": b.created_at}


@router.post("/badge/{user_id}/renew")
def renew_badge(user_id: int, db: Session = Depends(get_db), _: User = Depends(require_roles(roles.ADMIN))):
    """Karta yo'qolsa: yangi kod beriladi, eski karta darhol ishlamay qoladi."""
    u = db.get(User, user_id)
    if u is None or u.role == roles.ADMIN or u.role == roles.MASTER:
        raise HTTPException(404, "Xodim topilmadi")
    b = _badge_for(db, u, renew=True)
    return {"user_id": u.id, "full_name": u.full_name, "role": u.role, "code": b.code, "created_at": b.created_at}

