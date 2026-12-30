"""stone_erp jadvallari.

Ombor qoldig'i alohida ustunda saqlanmaydi: u StockMovement yig'indisidan hisoblanadi.
Savdo, xarid, ishlab chiqarish, tuzatish — hammasi bitta harakatlar tizimi orqali o'tadi.
"""
from datetime import date, datetime, timezone, timedelta
from decimal import Decimal

from sqlalchemy import Boolean, Integer, Date, DateTime, ForeignKey, Index, Numeric, String, Text
from sqlalchemy.orm import Mapped, mapped_column, relationship

from .database import Base

MONEY = Numeric(14, 2)
QTY = Numeric(14, 3)

# Ombor harakati turlari
MV_OPENING = "opening"
MV_PURCHASE = "purchase"
MV_SALE = "sale"
MV_PRODUCTION = "production"
MV_RAW = "raw_consumption"
MV_WASTE = "waste"
MV_RETURN = "return"
MV_ADJUST = "adjustment"


# O'zbekiston (Toshkent, UTC+5) vaqti - server qayerda bo'lishidan qat'iy nazar to'g'ri soatni saqlaydi
UZB_TZ = timezone(timedelta(hours=5))


def get_server_now() -> datetime:
    """O'zbekiston / Server mahalliy vaqti (UTC+5)"""
    return datetime.now(UZB_TZ).replace(tzinfo=None)


def utcnow() -> datetime:
    """Tarixiy moslik uchun: 5 soat orqada qolmasligi uchun O'zbekiston vaqtini qaytaradi"""
    return get_server_now()


class User(Base):
    __tablename__ = "users"
    id: Mapped[int] = mapped_column(primary_key=True)
    username: Mapped[str] = mapped_column(String(64), unique=True, index=True)
    full_name: Mapped[str] = mapped_column(String(128))
    password_hash: Mapped[str] = mapped_column(String(256))
    role: Mapped[str] = mapped_column(String(16))
    salary: Mapped[Decimal] = mapped_column(MONEY, default=Decimal(0))
    salary_type: Mapped[str] = mapped_column(String(16), default="monthly")  # monthly, daily, hourly, trip
    is_active: Mapped[bool] = mapped_column(Boolean, default=True)
    can_login: Mapped[bool] = mapped_column(Boolean, default=True)
    is_on_shift: Mapped[bool] = mapped_column(Boolean, default=True)
    is_archived: Mapped[bool] = mapped_column(Boolean, default=False)
    archived_at: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)
    archived_by_name: Mapped[str | None] = mapped_column(String(128), nullable=True)
    token_version: Mapped[int] = mapped_column(Integer, default=1)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow)


class Attendance(Base):
    __tablename__ = "attendance"
    id: Mapped[int] = mapped_column(primary_key=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id"), index=True)
    date: Mapped[str] = mapped_column(String(10), index=True)  # YYYY-MM-DD
    check_in: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)
    check_out: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)
    worked_hours: Mapped[Decimal] = mapped_column(QTY, default=Decimal(0))
    status: Mapped[str] = mapped_column(String(16), default="present")  # present, late, absent, half_day
    note: Mapped[str | None] = mapped_column(Text, nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow)

    user: Mapped["User"] = relationship(lazy="joined")


class StaffBadge(Base):
    """Xodimning QR kartasi: kod tasodifiy va takrorlanmas (taxmin qilib bo'lmaydi).
    Karta yo'qolsa admin yangisini chiqaradi — eski kod darhol ishlamay qoladi."""
    __tablename__ = "staff_badges"
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id"), primary_key=True)
    code: Mapped[str] = mapped_column(String(64), unique=True, index=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow)


class AttendanceScan(Base):
    """Eshikdagi skaner yozuvi. Toq skan — kirdi, juft — chiqdi. 15 daqiqa ichidagi teskari skan
    bilan juftlikda ikkalasi ham bekor (cancelled) bo'ladi va hisobga olinmaydi."""
    __tablename__ = "attendance_scans"
    id: Mapped[int] = mapped_column(primary_key=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id"), index=True)
    scanned_at: Mapped[datetime] = mapped_column(DateTime, index=True)
    kind: Mapped[str] = mapped_column(String(8))  # in | out
    cancelled: Mapped[bool] = mapped_column(Boolean, default=False)
    device: Mapped[str | None] = mapped_column(String(64), nullable=True)
    created_by: Mapped[int | None] = mapped_column(Integer, nullable=True)
    # Telefon QR kodining imzosi: bir kod faqat bir marta ishlaydi (server qayta ishga tushsa ham)
    token_sig: Mapped[str | None] = mapped_column(String(32), nullable=True, index=True)


class Product(Base):
    __tablename__ = "products"
    id: Mapped[int] = mapped_column(primary_key=True)
    name: Mapped[str] = mapped_column(String(128), index=True)
    category: Mapped[str | None] = mapped_column(String(64), nullable=True, index=True)  # Granit, Kerama granit, Kafel, Marmar ...
    sku: Mapped[str | None] = mapped_column(String(64), unique=True, nullable=True)
    qr_code: Mapped[str | None] = mapped_column(String(128), unique=True, nullable=True)
    unit: Mapped[str] = mapped_column(String(16))  # m2, dona, kg, m ...
    dona_m2: Mapped[Decimal | None] = mapped_column(QTY, nullable=True)  # faqat toshlar: 0.25
    thickness: Mapped[Decimal | None] = mapped_column(QTY, nullable=True)  # tosh qalinligi (sm, masalan: 2.0)
    tile_length: Mapped[Decimal | None] = mapped_column(QTY, nullable=True)  # kafel bo'yi (sm)
    tile_width: Mapped[Decimal | None] = mapped_column(QTY, nullable=True)  # kafel eni (sm)
    box_pieces: Mapped[int | None] = mapped_column(nullable=True)  # 1 pachkadagi donalar soni
    box_m2: Mapped[Decimal | None] = mapped_column(QTY, nullable=True)  # 1 pachka kvadrati (m2)
    min_stock: Mapped[Decimal | None] = mapped_column(QTY, default=Decimal(15), nullable=True)  # minimal ombor qoldig'i (kam qolganlik chegarasi)
    price: Mapped[Decimal] = mapped_column(MONEY, default=0)  # bazaviy birlik uchun sotuv narxi
    cost_price: Mapped[Decimal] = mapped_column(MONEY, default=0)  # o'rtacha tannarx
    sort: Mapped[str | None] = mapped_column(String(16), nullable=True)  # 1, 1.5, 2, 3, oliy
    has_sorts: Mapped[bool] = mapped_column(Boolean, default=False)  # 1, 1.5, 2 sortlari mavjudmi
    color: Mapped[str | None] = mapped_column(String(64), nullable=True)  # rangi: ko'k, oq, qora ...
    price_sort1: Mapped[Decimal | None] = mapped_column(MONEY, nullable=True)  # 1-sort narxi
    price_sort1_5: Mapped[Decimal | None] = mapped_column(MONEY, nullable=True)  # 1.5-sort narxi
    price_sort2: Mapped[Decimal | None] = mapped_column(MONEY, nullable=True)  # 2-sort narxi
    reserved_qty: Mapped[Decimal] = mapped_column(QTY, default=Decimal(0))  # buyurtmalar uchun band qilingan zaxira
    raw_material_id: Mapped[int | None] = mapped_column(ForeignKey("products.id"), nullable=True)  # xomashyo (blok/plita)
    waste_ratio: Mapped[Decimal | None] = mapped_column(QTY, default=Decimal("1.15"), nullable=True)  # sarf koeffitsiyenti
    cutting_rate: Mapped[Decimal | None] = mapped_column(MONEY, default=Decimal(0), nullable=True)  # 1 m2 ishbay haq
    image_url: Mapped[str | None] = mapped_column(Text, nullable=True)
    stock: Mapped[Decimal] = mapped_column(QTY, default=Decimal(0))
    is_active: Mapped[bool] = mapped_column(Boolean, default=True)
    deleted_at: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)
    deleted_by_name: Mapped[str | None] = mapped_column(String(128), nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow)


class StockMovement(Base):
    __tablename__ = "stock_movements"
    id: Mapped[int] = mapped_column(primary_key=True)
    product_id: Mapped[int] = mapped_column(ForeignKey("products.id"), index=True)
    qty_delta: Mapped[Decimal] = mapped_column(QTY)  # kirim +, chiqim -
    kind: Mapped[str] = mapped_column(String(16))
    ref_type: Mapped[str | None] = mapped_column(String(16), nullable=True)
    ref_id: Mapped[int | None] = mapped_column(nullable=True)
    note: Mapped[str | None] = mapped_column(String(255), nullable=True)
    created_by: Mapped[int | None] = mapped_column(ForeignKey("users.id"), nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow, index=True)
    # Faqat xarid (purchase) uchun: to'lov ma'lumotlari
    unit_cost: Mapped[Decimal | None] = mapped_column(MONEY, nullable=True)  # bazaviy birlik xarid narxi
    supplier: Mapped[str | None] = mapped_column(String(128), nullable=True)
    payment_method: Mapped[str | None] = mapped_column(String(16), nullable=True)  # cash/debt/bank/card
    paid_amount: Mapped[Decimal | None] = mapped_column(MONEY, nullable=True)
    due_date: Mapped[date | None] = mapped_column(Date, nullable=True)  # qarz qaytarish muddati

    product: Mapped["Product"] = relationship()
    user: Mapped["User | None"] = relationship()
    payments: Mapped[list["PurchasePayment"]] = relationship(
        passive_deletes=True, order_by="PurchasePayment.id")


class PurchasePayment(Base):
    """Xarid qarzi bo'yicha to'lov (qisman to'lash mumkin)."""
    __tablename__ = "purchase_payments"
    id: Mapped[int] = mapped_column(primary_key=True)
    movement_id: Mapped[int] = mapped_column(
        ForeignKey("stock_movements.id", ondelete="CASCADE"), index=True)
    amount: Mapped[Decimal] = mapped_column(MONEY)
    method: Mapped[str] = mapped_column(String(16), default="cash")
    created_by: Mapped[int | None] = mapped_column(ForeignKey("users.id"), nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow)

    user: Mapped["User | None"] = relationship()


class Customer(Base):
    __tablename__ = "customers"
    id: Mapped[int] = mapped_column(primary_key=True)
    name: Mapped[str] = mapped_column(String(128), index=True)
    phone: Mapped[str | None] = mapped_column(String(32), nullable=True)
    passport: Mapped[str | None] = mapped_column(String(64), nullable=True)
    photo_url: Mapped[str | None] = mapped_column(Text, nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow)
    # Bloklangan mijozga savdo va buyurtma qilib bo'lmaydi (qarzini to'lashi mumkin)
    is_blocked: Mapped[bool] = mapped_column(Boolean, default=False)
    blocked_reason: Mapped[str | None] = mapped_column(Text, nullable=True)
    blocked_at: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)
    blocked_by_name: Mapped[str | None] = mapped_column(String(128), nullable=True)

    sales: Mapped[list["Sale"]] = relationship(back_populates="customer")


class Sale(Base):
    __tablename__ = "sales"
    id: Mapped[int] = mapped_column(primary_key=True)
    customer_id: Mapped[int | None] = mapped_column(ForeignKey("customers.id"), nullable=True)
    cashier_id: Mapped[int] = mapped_column(ForeignKey("users.id"))
    total: Mapped[Decimal] = mapped_column(MONEY)  # savdo summasi
    total_cost: Mapped[Decimal] = mapped_column(MONEY)  # tannarx (sotilgan paytdagi)
    paid: Mapped[Decimal] = mapped_column(MONEY, default=0)  # to'lovlar yig'indisi (kesh)
    currency_rate: Mapped[Decimal | None] = mapped_column(MONEY, nullable=True)  # AQSH dollari kursi (1 USD necha so'm)
    paid_uzs: Mapped[Decimal | None] = mapped_column(MONEY, nullable=True, default=0)  # So'mda to'langan qism
    paid_usd: Mapped[Decimal | None] = mapped_column(MONEY, nullable=True, default=0)  # Dollarda to'langan qism
    status: Mapped[str] = mapped_column(String(20), default="completed")  # completed | order | cancelled
    note: Mapped[str | None] = mapped_column(String(255), nullable=True)  # buyurtma izohi / muddat
    received_by_name: Mapped[str | None] = mapped_column(String(128), nullable=True)  # Mahsulotni qabul qilib olgan shaxs
    received_by_phone: Mapped[str | None] = mapped_column(String(32), nullable=True)  # Qabul qiluvchi telefoni
    delivery_type: Mapped[str | None] = mapped_column(String(32), nullable=True)  # pickup | delivery
    receiver_doc_or_car: Mapped[str | None] = mapped_column(String(128), nullable=True)  # Mashina raqami yoki pasport
    fulfilled_by_name: Mapped[str | None] = mapped_column(String(128), nullable=True)  # Topshirgan mas'ul xodim
    fulfilled_at: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)  # Topshirilgan vaqt
    created_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow, index=True)

    # Qatorlar chekdagi tartibda: qaytarishda qator raqami (line) shu tartibga tayanadi
    items: Mapped[list["SaleItem"]] = relationship(cascade="all, delete-orphan", order_by="SaleItem.id")
    payments: Mapped[list["Payment"]] = relationship(cascade="all, delete-orphan")
    customer: Mapped["Customer | None"] = relationship(back_populates="sales")
    cashier: Mapped["User"] = relationship()

    @property
    def debt(self) -> Decimal:
        return self.total - self.paid


class SaleSyncKey(Base):
    """Savdo so'rovining takrorlanmas kaliti: qayta yuborilgan savdo ikkinchi marta yozilmaydi."""
    __tablename__ = "sale_sync_keys"
    offline_id: Mapped[str] = mapped_column(String(64), primary_key=True)
    sale_id: Mapped[int] = mapped_column(Integer, index=True)


class SaleItem(Base):
    __tablename__ = "sale_items"
    id: Mapped[int] = mapped_column(primary_key=True)
    sale_id: Mapped[int] = mapped_column(ForeignKey("sales.id"), index=True)
    product_id: Mapped[int] = mapped_column(ForeignKey("products.id"))
    product_name: Mapped[str] = mapped_column(String(128))
    quantity: Mapped[Decimal] = mapped_column(QTY)  # bazaviy birlikda
    unit_price: Mapped[Decimal] = mapped_column(MONEY)
    unit_cost: Mapped[Decimal] = mapped_column(MONEY)
    line_total: Mapped[Decimal] = mapped_column(MONEY)


class Payment(Base):
    """Kassaga tushgan pul. Savdo summasi bilan aralashtirilmaydi."""
    __tablename__ = "payments"
    id: Mapped[int] = mapped_column(primary_key=True)
    sale_id: Mapped[int] = mapped_column(ForeignKey("sales.id"), index=True)
    amount: Mapped[Decimal] = mapped_column(MONEY)
    method: Mapped[str] = mapped_column(String(16), default="cash")
    received_by: Mapped[int | None] = mapped_column(ForeignKey("users.id"), nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow, index=True)


class Expense(Base):
    __tablename__ = "expenses"
    id: Mapped[int] = mapped_column(primary_key=True)
    type: Mapped[str] = mapped_column(String(16), default="expense")  # expense | income
    category: Mapped[str] = mapped_column(String(64))  # salary, rent, utilities, other ...
    amount: Mapped[Decimal] = mapped_column(MONEY)
    payment_method: Mapped[str] = mapped_column(String(16), default="cash")  # cash | card | bank
    note: Mapped[str | None] = mapped_column(Text, nullable=True)
    created_by: Mapped[int | None] = mapped_column(ForeignKey("users.id"), nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow, index=True)

    creator: Mapped["User"] = relationship(foreign_keys=[created_by], lazy="select")


class ProductPriceLog(Base):
    """Mahsulot narxi / tannarxi o'zgarishlari tarixi (kim, qachon, qanchadan qanchaga)."""
    __tablename__ = "product_price_logs"
    id: Mapped[int] = mapped_column(primary_key=True)
    product_id: Mapped[int] = mapped_column(ForeignKey("products.id"), index=True)
    product_name: Mapped[str | None] = mapped_column(String(160), nullable=True)
    field: Mapped[str] = mapped_column(String(32))  # price | cost_price | price_sort1 | ...
    old_value: Mapped[Decimal | None] = mapped_column(MONEY, nullable=True)
    new_value: Mapped[Decimal | None] = mapped_column(MONEY, nullable=True)
    source: Mapped[str] = mapped_column(String(32), default="edit")  # edit | purchase | purchase_edit
    user_id: Mapped[int | None] = mapped_column(ForeignKey("users.id"), nullable=True)
    user_name: Mapped[str | None] = mapped_column(String(128), nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow, index=True)


class ProductionTask(Base):
    __tablename__ = "production_tasks"
    id: Mapped[int] = mapped_column(primary_key=True)
    product_id: Mapped[int] = mapped_column(ForeignKey("products.id"))
    assigned_to: Mapped[int] = mapped_column(ForeignKey("users.id"), index=True)
    planned_qty: Mapped[Decimal] = mapped_column(QTY)
    produced_qty: Mapped[Decimal] = mapped_column(QTY, default=0)
    waste_qty: Mapped[Decimal] = mapped_column(QTY, default=0)  # yaroqsiz / chiqindi tosh
    status: Mapped[str] = mapped_column(String(24), default="open")  # open | pending_approval | done
    approved_by: Mapped[int | None] = mapped_column(ForeignKey("users.id"), nullable=True)
    approved_at: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)
    note: Mapped[str | None] = mapped_column(String(255), nullable=True)
    order_id: Mapped[int | None] = mapped_column(Integer, nullable=True)
    cut_length: Mapped[Decimal | None] = mapped_column(QTY, nullable=True)
    cut_width: Mapped[Decimal | None] = mapped_column(QTY, nullable=True)
    cut_pieces: Mapped[int | None] = mapped_column(Integer, nullable=True)
    cut_spec: Mapped[str | None] = mapped_column(String(255), nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow)

    product: Mapped["Product"] = relationship()
    worker: Mapped["User"] = relationship(foreign_keys=[assigned_to])


NOTIF_PRICE_UP = "price_up"  # kassada narx oshirildi: faqat rahbariyat ko'radi
NOTIF_AI = "ai_alert"  # Namuna AI ogohlantirishi (services/ai_events.py): faqat rahbariyat ko'radi


class Notification(Base):
    __tablename__ = "notifications"
    id: Mapped[int] = mapped_column(primary_key=True)
    title: Mapped[str] = mapped_column(String(128))
    message: Mapped[str] = mapped_column(Text)
    kind: Mapped[str] = mapped_column(String(32), default="system")  # warning, payment, sale, production, system
    is_read: Mapped[bool] = mapped_column(Boolean, default=False)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow, index=True)


class Delivery(Base):
    __tablename__ = "deliveries"
    __table_args__ = (
        Index("ix_deliveries_driver_status", "driver_id", "status"),
        Index("ix_deliveries_sale_status", "sale_id", "status"),
    )
    id: Mapped[int] = mapped_column(primary_key=True)
    sale_id: Mapped[int | None] = mapped_column(ForeignKey("sales.id"), nullable=True)
    driver_id: Mapped[int | None] = mapped_column(ForeignKey("users.id"), nullable=True, index=True)
    vehicle_number: Mapped[str] = mapped_column(String(32), index=True)
    vehicle_model: Mapped[str] = mapped_column(String(64), default="Labo")
    driver_name: Mapped[str] = mapped_column(String(128))
    driver_phone: Mapped[str | None] = mapped_column(String(32), nullable=True)
    recipient_name: Mapped[str] = mapped_column(String(128))
    recipient_phone: Mapped[str | None] = mapped_column(String(32), nullable=True)
    destination_address: Mapped[str | None] = mapped_column(Text, nullable=True)
    delivery_fee: Mapped[Decimal] = mapped_column(MONEY, default=0)
    fee_payer: Mapped[str] = mapped_column(String(32), default="customer")  # customer | store | included
    status: Mapped[str] = mapped_column(String(32), default="loading", index=True)  # loading | on_the_way | delivered | cancelled
    dispatch_time: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)
    delivered_time: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)
    note: Mapped[str | None] = mapped_column(Text, nullable=True)
    is_deleted: Mapped[bool] = mapped_column(Boolean, default=False, index=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow, index=True)

    items: Mapped[list["DeliveryItem"]] = relationship(cascade="all, delete-orphan", back_populates="delivery")
    sale: Mapped["Sale | None"] = relationship()
    driver: Mapped["User | None"] = relationship(foreign_keys=[driver_id])


class DeliveryItem(Base):
    __tablename__ = "delivery_items"
    id: Mapped[int] = mapped_column(primary_key=True)
    delivery_id: Mapped[int] = mapped_column(ForeignKey("deliveries.id", ondelete="CASCADE"), index=True)
    product_id: Mapped[int | None] = mapped_column(ForeignKey("products.id"), nullable=True)
    product_name: Mapped[str] = mapped_column(String(128))
    quantity: Mapped[Decimal] = mapped_column(QTY)
    unit: Mapped[str] = mapped_column(String(16), default="dona")

    delivery: Mapped["Delivery"] = relationship(back_populates="items")


class AppSetting(Base):
    __tablename__ = "app_settings"
    key: Mapped[str] = mapped_column(String(64), primary_key=True)
    value: Mapped[str] = mapped_column(Text)
    updated_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow, onupdate=utcnow)


# ---------- AI Reklama Studio ----------
class StudioProductMeta(Base):
    __tablename__ = "studio_product_meta"
    product_id: Mapped[int] = mapped_column(ForeignKey("products.id", ondelete="CASCADE"), primary_key=True)
    material_type: Mapped[str | None] = mapped_column(String(64), nullable=True)
    short_description: Mapped[str | None] = mapped_column(Text, nullable=True)
    front_image_url: Mapped[str | None] = mapped_column(Text, nullable=True)
    back_image_url: Mapped[str | None] = mapped_column(Text, nullable=True)
    side_image_url: Mapped[str | None] = mapped_column(Text, nullable=True)
    extra_images_json: Mapped[str | None] = mapped_column(Text, nullable=True)
    updated_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow, onupdate=utcnow)

    product: Mapped["Product"] = relationship()


class StudioFinishedProduct(Base):
    __tablename__ = "studio_finished_products"
    id: Mapped[int] = mapped_column(primary_key=True)
    name: Mapped[str] = mapped_column(String(160), index=True)
    category: Mapped[str] = mapped_column(String(64), index=True)
    material_used: Mapped[str | None] = mapped_column(String(128), nullable=True)
    images_json: Mapped[str | None] = mapped_column(Text, nullable=True)
    description: Mapped[str | None] = mapped_column(Text, nullable=True)
    price: Mapped[Decimal] = mapped_column(MONEY, default=0)
    pricing_method: Mapped[str] = mapped_column(String(32), default="m2")
    production_info: Mapped[str | None] = mapped_column(Text, nullable=True)
    is_active: Mapped[bool] = mapped_column(Boolean, default=True)
    created_by: Mapped[int | None] = mapped_column(ForeignKey("users.id"), nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow)
    updated_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow, onupdate=utcnow)


class StudioDesign(Base):
    __tablename__ = "studio_designs"
    id: Mapped[int] = mapped_column(primary_key=True)
    title: Mapped[str] = mapped_column(String(160), index=True)
    room_type: Mapped[str] = mapped_column(String(64), default="Mehmonxona")
    original_image_url: Mapped[str] = mapped_column(Text)
    result_image_url: Mapped[str | None] = mapped_column(Text, nullable=True)
    ad_poster_url: Mapped[str | None] = mapped_column(Text, nullable=True)
    prompt_used: Mapped[str | None] = mapped_column(Text, nullable=True)
    ai_provider: Mapped[str] = mapped_column(String(32), default="gemini")
    ai_status: Mapped[str] = mapped_column(String(24), default="demo")  # completed | demo | failed
    ai_message: Mapped[str | None] = mapped_column(Text, nullable=True)
    placements_json: Mapped[str | None] = mapped_column(Text, nullable=True)
    estimated_total: Mapped[Decimal] = mapped_column(MONEY, default=0)
    customer_id: Mapped[int | None] = mapped_column(ForeignKey("customers.id"), nullable=True, index=True)
    customer_name: Mapped[str | None] = mapped_column(String(128), nullable=True)
    customer_phone: Mapped[str | None] = mapped_column(String(32), nullable=True)
    notes: Mapped[str | None] = mapped_column(Text, nullable=True)
    order_status: Mapped[str] = mapped_column(String(24), default="new")  # new | in_review | ordered | completed
    sale_id: Mapped[int | None] = mapped_column(ForeignKey("sales.id"), nullable=True)
    created_by: Mapped[int | None] = mapped_column(ForeignKey("users.id"), nullable=True)
    created_by_name: Mapped[str | None] = mapped_column(String(128), nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow, index=True)
    updated_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow, onupdate=utcnow)


class LoginThrottle(Base):
    __tablename__ = "login_throttles"
    rate_key: Mapped[str] = mapped_column(String(160), primary_key=True)
    attempts: Mapped[int] = mapped_column(Integer, default=0)
    window_start: Mapped[int] = mapped_column(Integer, default=0)
    blocked_until: Mapped[int] = mapped_column(Integer, default=0)
    updated_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow, onupdate=utcnow)


class AuditLog(Base):
    __tablename__ = "audit_logs"
    id: Mapped[int] = mapped_column(primary_key=True)
    actor_id: Mapped[int | None] = mapped_column(Integer, nullable=True, index=True)
    actor_name: Mapped[str | None] = mapped_column(String(128), nullable=True)
    action: Mapped[str] = mapped_column(String(64), index=True)
    target: Mapped[str | None] = mapped_column(String(128), nullable=True)
    ip: Mapped[str | None] = mapped_column(String(64), nullable=True)
    details: Mapped[str | None] = mapped_column(Text, nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow, index=True)






class DebtReminder(Base):
    """Qarz haqida mijozga yuborilgan eslatma (SMS / nusxa). status=sent — hisoblanadi; failed — SMS ketmay
    qoldi (balans tugagan, tarmoq xatosi), yozib qo'yiladi, lekin soniga qo'shilmaydi."""
    __tablename__ = "debt_reminders"
    id: Mapped[int] = mapped_column(primary_key=True)
    sale_id: Mapped[int] = mapped_column(ForeignKey("sales.id"), index=True)
    channel: Mapped[str] = mapped_column(String(16), default="sms")  # sms | copy
    status: Mapped[str] = mapped_column(String(16), default="sent", index=True)  # sent | failed
    created_by: Mapped[int | None] = mapped_column(ForeignKey("users.id"), nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow, index=True)


class AiQuestionLog(Base):
    """Namuna AI'ga berilgan savollar va javoblar: AI xatolarini keyin tahlil qilish uchun."""
    __tablename__ = "ai_question_logs"
    id: Mapped[int] = mapped_column(primary_key=True)
    user_id: Mapped[int | None] = mapped_column(ForeignKey("users.id"), nullable=True, index=True)
    user_name: Mapped[str | None] = mapped_column(String(128), nullable=True)
    question: Mapped[str] = mapped_column(String(300))
    previous: Mapped[str | None] = mapped_column(String(300), nullable=True)
    answer: Mapped[str] = mapped_column(Text)
    rows_json: Mapped[str | None] = mapped_column(Text, nullable=True)
    section: Mapped[str | None] = mapped_column(String(32), nullable=True)
    understood: Mapped[bool] = mapped_column(Boolean, default=True, index=True)
    marked_wrong: Mapped[bool] = mapped_column(Boolean, default=False, index=True)
    feedback: Mapped[str | None] = mapped_column(Text, nullable=True)
    # 5-bosqich: AI boshqaruv paneli uchun
    conversation_id: Mapped[str | None] = mapped_column(String(64), nullable=True, index=True)
    tool: Mapped[str | None] = mapped_column(String(64), nullable=True, index=True)  # vergul bilan, bir nechta bo'lsa
    duration_ms: Mapped[int | None] = mapped_column(Integer, nullable=True)
    rating: Mapped[int] = mapped_column(Integer, default=0)  # 1 yaxshi, -1 noto'g'ri, 0 baholanmagan
    error: Mapped[str | None] = mapped_column(Text, nullable=True)  # ichki xato (javob baribir qaytadi)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow, index=True)


class AiContext(Base):
    """Suhbat konteksti (qisqa xotira): oxirgi savol qaysi vosita va qaysi filtrlar bilan javob olgani.
    «Endi faqat 1-sortlarini ko'rsat» shu yozuv asosida oldingi so'rovni filtrlaydi. 30 daqiqada eskiradi."""
    __tablename__ = "ai_contexts"
    id: Mapped[int] = mapped_column(primary_key=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id"), index=True)
    conversation_id: Mapped[str] = mapped_column(String(64), default="default")
    state_json: Mapped[str] = mapped_column(Text)
    updated_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow, onupdate=utcnow)


class AiUserPref(Base):
    """Doimiy xotira: foydalanuvchining Namuna AI sozlamalari (javob shakli, ogohlantirishlar)."""
    __tablename__ = "ai_user_prefs"
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id"), primary_key=True)
    answer_style: Mapped[str] = mapped_column(String(16), default="normal")  # short | normal | detailed
    alerts_enabled: Mapped[bool] = mapped_column(Boolean, default=True)
    updated_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow, onupdate=utcnow)


class AiMemory(Base):
    """Uzoq muddatli xotira: foydalanuvchi «eslab qol» degan eslatma va afzalliklar. Faqat egasiga ko'rinadi;
    maxfiy ma'lumot (parol, karta, pasport) yozilmaydi (services/ai_memory.py)."""
    __tablename__ = "ai_memories"
    id: Mapped[int] = mapped_column(primary_key=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id"), index=True)
    kind: Mapped[str] = mapped_column(String(16), default="note")  # note | preference
    text: Mapped[str] = mapped_column(String(500))
    created_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow)


class AiLearnedPhrase(Base):
    """Nazorat ostida o'rganish: «bu ibora = shu savol». Faqat admin tasdiqlagani (approved) ishlatiladi;
    kod va baza tuzilmasi o'zgarmaydi, ibora faqat o'qish/hisobot/oyna ochish savoliga bog'lanadi."""
    __tablename__ = "ai_learned_phrases"
    id: Mapped[int] = mapped_column(primary_key=True)
    phrase: Mapped[str] = mapped_column(String(300), index=True)  # normalize() qilingan
    meaning: Mapped[str] = mapped_column(String(300))  # AI tushunadigan savol
    status: Mapped[str] = mapped_column(String(16), default="pending", index=True)  # pending|approved|rejected
    source: Mapped[str] = mapped_column(String(32), default="feedback")  # feedback | auto | manual
    source_log_id: Mapped[int | None] = mapped_column(Integer, nullable=True)
    created_by_name: Mapped[str | None] = mapped_column(String(128), nullable=True)
    reviewed_by_name: Mapped[str | None] = mapped_column(String(128), nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow)
    reviewed_at: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)


class AiAction(Base):
    """Namuna AI taklif qilgan amal va uning auditi: AI faqat rejani yozadi, amal foydalanuvchi
    tasdiqlagandan keyin oddiy server funksiyalari orqali bajariladi."""
    __tablename__ = "ai_actions"
    id: Mapped[int] = mapped_column(primary_key=True)
    user_id: Mapped[int | None] = mapped_column(ForeignKey("users.id"), nullable=True, index=True)
    user_name: Mapped[str | None] = mapped_column(String(128), nullable=True)
    tool: Mapped[str] = mapped_column(String(48), index=True)
    question: Mapped[str | None] = mapped_column(String(300), nullable=True)
    params_json: Mapped[str] = mapped_column(Text)
    summary: Mapped[str] = mapped_column(Text)
    status: Mapped[str] = mapped_column(String(16), default="pending", index=True)  # pending | executed | failed | cancelled | expired
    result_json: Mapped[str | None] = mapped_column(Text, nullable=True)
    error: Mapped[str | None] = mapped_column(Text, nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow, index=True)
    expires_at: Mapped[datetime] = mapped_column(DateTime)
    executed_at: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)


class AiAutomationTask(Base):
    """Avtomatlashtirilgan AI vazifalar: bir martalik, kunlik, haftalik, oylik va shart asosida."""
    __tablename__ = "ai_automation_tasks"
    id: Mapped[int] = mapped_column(primary_key=True)
    user_id: Mapped[int | None] = mapped_column(ForeignKey("users.id"), nullable=True, index=True)
    user_name: Mapped[str | None] = mapped_column(String(128), nullable=True)
    title: Mapped[str] = mapped_column(String(160))
    command: Mapped[str] = mapped_column(Text)
    schedule_type: Mapped[str] = mapped_column(String(24), default="daily", index=True)  # once | daily | weekly | monthly | conditional
    condition_json: Mapped[str | None] = mapped_column(Text, nullable=True)
    autonomy_level: Mapped[int] = mapped_column(Integer, default=2)  # 1=READ_ONLY | 2=CONFIRMATION | 3=LIMITED_AUTONOMY
    is_active: Mapped[bool] = mapped_column(Boolean, default=True, index=True)
    last_run_at: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)
    next_run_at: Mapped[datetime | None] = mapped_column(DateTime, nullable=True, index=True)
    last_status: Mapped[str] = mapped_column(String(24), default="idle", index=True)  # idle | ok | error | pending_confirm | skipped
    last_result: Mapped[str | None] = mapped_column(Text, nullable=True)
    last_error: Mapped[str | None] = mapped_column(Text, nullable=True)
    run_count: Mapped[int] = mapped_column(Integer, default=0)
    idempotency_key: Mapped[str | None] = mapped_column(String(64), nullable=True, index=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow, index=True)


class AiAuditLog(Base):
    """AI bajargan barcha muhim amallar va avtomatik vazifalar auditi."""
    __tablename__ = "ai_audit_logs"
    id: Mapped[int] = mapped_column(primary_key=True)
    user_id: Mapped[int | None] = mapped_column(ForeignKey("users.id"), nullable=True, index=True)
    user_name: Mapped[str | None] = mapped_column(String(128), nullable=True)
    command: Mapped[str] = mapped_column(Text)
    function_name: Mapped[str] = mapped_column(String(64), index=True)
    autonomy_level: Mapped[int] = mapped_column(Integer, default=1)
    changed_data_json: Mapped[str | None] = mapped_column(Text, nullable=True)
    status: Mapped[str] = mapped_column(String(24), default="ok", index=True)  # ok | error | pending_confirm | recovered | blocked
    result_summary: Mapped[str | None] = mapped_column(Text, nullable=True)
    error: Mapped[str | None] = mapped_column(Text, nullable=True)
    approved_by_id: Mapped[int | None] = mapped_column(Integer, nullable=True)
    approved_by_name: Mapped[str | None] = mapped_column(String(128), nullable=True)
    task_id: Mapped[int | None] = mapped_column(Integer, nullable=True, index=True)
    idempotency_key: Mapped[str | None] = mapped_column(String(64), nullable=True, index=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow, index=True)


class AiTokenUsage(Base):
    """AI model provayderi, token sarfi va javob tezligi statistikasi."""
    __tablename__ = "ai_token_usage"
    id: Mapped[int] = mapped_column(primary_key=True)
    user_id: Mapped[int | None] = mapped_column(ForeignKey("users.id"), nullable=True, index=True)
    provider: Mapped[str] = mapped_column(String(32), default="local_hybrid", index=True)
    model_name: Mapped[str] = mapped_column(String(64), default="namuna-local-v5")
    endpoint: Mapped[str] = mapped_column(String(48), default="/ai/ask")
    prompt_tokens: Mapped[int] = mapped_column(Integer, default=0)
    completion_tokens: Mapped[int] = mapped_column(Integer, default=0)
    total_tokens: Mapped[int] = mapped_column(Integer, default=0)
    estimated_cost_usd: Mapped[Decimal] = mapped_column(MONEY, default=0)
    latency_ms: Mapped[int] = mapped_column(Integer, default=0)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow, index=True)


class AiSelfEvaluation(Base):
    """AI o'z javobini baholash (Self-Evaluation) va yaxshilash takliflari."""
    __tablename__ = "ai_self_evaluations"
    id: Mapped[int] = mapped_column(primary_key=True)
    log_id: Mapped[int | None] = mapped_column(Integer, nullable=True, index=True)
    audit_id: Mapped[int | None] = mapped_column(Integer, nullable=True, index=True)
    command: Mapped[str] = mapped_column(Text)
    function_name: Mapped[str] = mapped_column(String(64))
    understood_ok: Mapped[bool] = mapped_column(Boolean, default=True)
    correct_function: Mapped[bool] = mapped_column(Boolean, default=True)
    result_accurate: Mapped[bool] = mapped_column(Boolean, default=True)
    error_occurred: Mapped[bool] = mapped_column(Boolean, default=False)
    user_confirmed: Mapped[bool | None] = mapped_column(Boolean, nullable=True)
    score_pct: Mapped[int] = mapped_column(Integer, default=100)
    suggestion: Mapped[str | None] = mapped_column(Text, nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow, index=True)


class AiWorkflow(Base):
    """Phase 6 Workflow Builder: Trigger -> Condition -> Action -> Result."""
    __tablename__ = "ai_workflows"
    id: Mapped[int] = mapped_column(primary_key=True)
    user_id: Mapped[int | None] = mapped_column(ForeignKey("users.id"), nullable=True, index=True)
    name: Mapped[str] = mapped_column(String(160))
    trigger_type: Mapped[str] = mapped_column(String(32), index=True)  # low_stock | overdue_debt | sales_drop | manual | daily
    condition_json: Mapped[str | None] = mapped_column(Text, nullable=True)
    action_type: Mapped[str] = mapped_column(String(32))  # notify | advisor_brief | prepare_message | propose_reorder
    action_params_json: Mapped[str | None] = mapped_column(Text, nullable=True)
    is_active: Mapped[bool] = mapped_column(Boolean, default=True)
    run_count: Mapped[int] = mapped_column(Integer, default=0)
    last_run_at: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)
    last_result: Mapped[str | None] = mapped_column(Text, nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow, index=True)


class AiMessageDraft(Base):
    """Phase 6 AI Communication: SMS / Telegram xabarlar (tasdiqdan keyin yuboriladi)."""
    __tablename__ = "ai_message_drafts"
    id: Mapped[int] = mapped_column(primary_key=True)
    user_id: Mapped[int | None] = mapped_column(ForeignKey("users.id"), nullable=True, index=True)
    customer_id: Mapped[int | None] = mapped_column(ForeignKey("customers.id"), nullable=True, index=True)
    customer_name: Mapped[str | None] = mapped_column(String(128), nullable=True)
    channel: Mapped[str] = mapped_column(String(16), default="sms")  # sms | telegram
    recipient: Mapped[str] = mapped_column(String(64))
    message_text: Mapped[str] = mapped_column(Text)
    status: Mapped[str] = mapped_column(String(24), default="pending", index=True)  # pending | approved | sent | cancelled | failed
    approved_by_id: Mapped[int | None] = mapped_column(Integer, nullable=True)
    approved_by_name: Mapped[str | None] = mapped_column(String(128), nullable=True)
    error: Mapped[str | None] = mapped_column(Text, nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow, index=True)
    sent_at: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)
