"""Namuna Kafel <-> NTJ: umumiy kodni bir ombordan ikkinchisiga ko'chiradi.

Ikkala dastur bitta kodni ishlatadi. Bir omborda o'zgartirib, keyin ikkinchisiga ko'chiring:

    python sync_shared.py ../stonex_erp          (Kafel -> NTJ)
    python sync_shared.py ../namuna_kafel_erp    (NTJ -> Kafel)

Ko'chiriladi: app/lib, app/test, backend/app, backend/tests, backend/scripts,
backend/requirements.txt. Ko'chirilMAYdi (har bir omborning o'ziniki):
app/lib/core/brand.dart, app/lib/core/app_version.dart, backend/app/brand.py,
backend/app/ntm_data.json, pubspec.yaml, platforma papkalari, rasmlar.
Testlardagi paket nomi (package:stonex_erp / package:namuna_kafel_erp) o'zi almashtiriladi.
Ko'chirgandan keyin ikkala omborda testlarni ishga tushiring.
"""
import re
import shutil
import sys
from pathlib import Path

SHARED_DIRS = ["app/lib", "app/test", "backend/app", "backend/tests", "backend/scripts"]
SHARED_FILES = ["backend/requirements.txt"]
OWN = {"app/lib/core/brand.dart", "app/lib/core/app_version.dart",
       "backend/app/brand.py", "backend/app/ntm_data.json"}
SKIP_PARTS = {"__pycache__", ".pytest_cache"}


def package_name(repo: Path) -> str:
    m = re.search(r"^name:\s*(\S+)", (repo / "app/pubspec.yaml").read_text(encoding="utf-8"), re.M)
    if not m:
        sys.exit(f"{repo}: app/pubspec.yaml da name topilmadi")
    return m.group(1)


def files(root: Path):
    for rel in SHARED_FILES:
        if (root / rel).is_file():
            yield rel
    for d in SHARED_DIRS:
        for p in sorted((root / d).rglob("*")):
            if p.is_file() and not (SKIP_PARTS & set(p.parts)) and p.suffix != ".pyc":
                yield p.relative_to(root).as_posix()


def main() -> None:
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    src = Path(__file__).resolve().parent
    dst = Path(sys.argv[1]).resolve()
    if src == dst or not (dst / "app/pubspec.yaml").exists():
        sys.exit("Ikkinchi ombor papkasini ko'rsating (ichida app/pubspec.yaml bo'lishi kerak)")
    a, b = package_name(src), package_name(dst)
    src_files = {f for f in files(src) if f not in OWN}
    dst_files = {f for f in files(dst) if f not in OWN}
    for rel in sorted(src_files):
        data = (src / rel).read_bytes()
        if rel.startswith("app/") and rel.endswith(".dart") and a != b:
            data = data.replace(f"package:{a}/".encode(), f"package:{b}/".encode())
        out = dst / rel
        out.parent.mkdir(parents=True, exist_ok=True)
        if not out.exists() or out.read_bytes() != data:
            out.write_bytes(data)
            print("yangilandi:", rel)
    for rel in sorted(dst_files - src_files):
        (dst / rel).unlink()
        print("o'chirildi:", rel)
    print(f"Tayyor: {src.name} -> {dst.name}. Endi ikkala omborda testlarni ishga tushiring.")


if __name__ == "__main__":
    main()
