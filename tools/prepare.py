"""Assemble a local TD project from the board vendor's unmodified sample ZIP."""
from pathlib import Path
import argparse
import hashlib
import re
import shutil
import subprocess
import sys
import zipfile

ROOT = Path(__file__).resolve().parents[1]
FPGA = ROOT / "fpga"
BUILD = ROOT / "build"


def vendor_sources(archive):
    # A file record selects one ZIP member by its digest and relative path.
    # Each @@ record replaces a range of original lines (1-based start, count).
    files = {}
    for line in (FPGA / "board.delta").read_text("utf8").splitlines():
        if line.startswith("file "):
            _, expected, name = line.split(" ", 2)
            if Path(name).is_absolute() or ".." in Path(name).parts:
                raise ValueError(name)
            data = archive.read("lab_hd_1_mipi_hdmi/user_source/" + name)
            if hashlib.sha256(data).hexdigest() != expected:
                raise ValueError("Different board sample revision: " + name)
            edits = []
            files[name] = (data, edits)
        elif line.startswith("@@ "):
            _, first, count = line.split()
            replacement = []
            edits.append((int(first) - 1, int(count), replacement))
        elif line.startswith("+"):
            replacement.append(line[1:].encode("utf8"))
        else:
            raise ValueError("Invalid board.delta entry")
    for name, (data, edits) in files.items():
        if edits:
            lines = data.splitlines()
            for start, count, replacement in reversed(edits):
                lines[start:start + count] = replacement
            data = b"\n".join(lines) + b"\n"
        yield name, data


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("zip", type=Path, help="lab_hd_1_mipi_hdmi.zip")
    args = parser.parse_args()
    if not BUILD.as_posix().isascii():
        parser.error("TD needs an ASCII project path. Move the checkout first.")
    with zipfile.ZipFile(args.zip) as archive:
        vendor = dict(vendor_sources(archive))
    sources = BUILD / "user_source"
    for name, content in vendor.items():
        dest = sources / name
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_bytes(content)
    shutil.copytree(FPGA / "rtl", sources / "hdl_source", dirs_exist_ok=True)
    shutil.copyfile(FPGA / "camera.sdc", BUILD / "camera.sdc")
    for tool in ("build_curves.py", "build_font.py"):
        subprocess.run([sys.executable, str(ROOT / "tools" / tool)], check=True)
    project = (FPGA / "camera.al.in").read_text("utf8")
    project = project.replace("@BUILD_DIR@", BUILD.as_posix())
    for name in re.findall(r'<File Path="([^"]+)"', project):
        if not (BUILD / name).is_file():
            raise FileNotFoundError(name)
    (BUILD / "camera.al").write_text(project, encoding="utf8")
    print("TD project:", BUILD / "camera.al")


if __name__ == "__main__":
    main()
