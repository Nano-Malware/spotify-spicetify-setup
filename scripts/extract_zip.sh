#!/usr/bin/env bash
# Extract a ZIP using unzip, or Python's standard library when unzip is unavailable.
extract_zip() {
    local archive="$1"
    local destination="$2"

    if command -v unzip >/dev/null 2>&1; then
        unzip -q -o "$archive" -d "$destination"
    elif command -v python3 >/dev/null 2>&1; then
        python3 -I - "$archive" "$destination" <<'PY'
import os
import shutil
import stat
import sys
import zipfile
from pathlib import PurePosixPath

archive_name, destination = sys.argv[1:3]
root = os.path.realpath(destination)
os.makedirs(root, exist_ok=True)

with zipfile.ZipFile(archive_name) as archive:
    for member in archive.infolist():
        name = member.filename
        relative = PurePosixPath(name)
        if (
            not name
            or "\x00" in name
            or "\\" in name
            or relative.is_absolute()
            or not relative.parts
            or ".." in relative.parts
        ):
            raise SystemExit("Unsafe ZIP member path: " + repr(name))

        target = os.path.abspath(os.path.join(root, *relative.parts))
        if os.path.commonpath((root, target)) != root:
            raise SystemExit("ZIP member escapes the destination: " + repr(name))

        mode = member.external_attr >> 16
        file_type = stat.S_IFMT(mode)
        if file_type not in (0, stat.S_IFREG, stat.S_IFDIR):
            raise SystemExit("Unsupported ZIP entry type: " + repr(name))

        if member.is_dir() or file_type == stat.S_IFDIR:
            os.makedirs(target, exist_ok=True)
            continue

        os.makedirs(os.path.dirname(target), exist_ok=True)
        with archive.open(member) as source, open(target, "wb") as output:
            shutil.copyfileobj(source, output)
PY
    else
        printf '%s\n' "[FAIL] Marketplace extraction requires either unzip or python3." >&2
        return 1
    fi
}