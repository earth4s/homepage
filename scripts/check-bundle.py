"""Check the staged standalone tree before adding the systemd cache link."""
import os
from pathlib import Path
import sys

root = Path(sys.argv[1]).resolve()
machine = {"x86_64": 62, "aarch64": 183}[sys.argv[2]]
for name in ("server.js", ".next/BUILD_ID", "next-i18next.config.js",
             "src/skeleton/settings.yaml", "public/locales/en/common.json"):
    if not (root / name).is_file():
        sys.exit(f"Missing {name}")
if not any((root / ".next/static").rglob("*.js")):
    sys.exit("No static JavaScript found")
for item in root.rglob("*"):
    if item.is_symlink():
        if os.path.isabs(os.readlink(item)) or not item.resolve(strict=True).is_relative_to(root):
            sys.exit(f"Non-relocatable link: {item}")
    elif item.is_file():
        if item.name == ".env" or item.name.startswith(".env."):
            sys.exit(f"Unexpected environment file: {item}")
        with item.open("rb") as stream:
            header = stream.read(20)
        if header.startswith(b"\x7fELF") and int.from_bytes(header[18:20], "little") != machine:
            sys.exit(f"Wrong architecture: {item}")
