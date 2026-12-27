#!/usr/bin/env python3
"""Convert a Portage package directory to and from the flat file list a GitHub release allows.

binhost.py pack PKGDIR FLATDIR      binhost.py unpack FLATDIR PKGDIR
"""
import re
import shutil
import sys
from pathlib import Path


def pack(pkgdir, flat):
    index = (pkgdir / "Packages").read_text()
    paths = re.findall(r"^PATH: (.+)$", index, re.M)
    for path in paths:
        shutil.copy2(pkgdir / path, flat / path.replace("/", "--"))
    index = re.sub(r"^PATH: (.+)$", lambda m: "PATH: " + m[1].replace("/", "--"), index, flags=re.M)
    (flat / "Packages").write_text(index)
    print(f"packed {len(paths)} packages")


def unpack(flat, pkgdir):
    for file in flat.glob("*--*"):
        target = pkgdir / file.name.replace("--", "/")
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.move(file, target)


if __name__ == "__main__":
    {"pack": pack, "unpack": unpack}[sys.argv[1]](Path(sys.argv[2]), Path(sys.argv[3]))
