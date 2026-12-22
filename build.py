"""Build the Windows x64 portable EXE and the script bundle. Run from the repo root."""
from hashlib import sha256
from pathlib import Path
from shutil import copy2, which
from zipfile import ZipFile, ZIP_DEFLATED
import os
import subprocess

APP = "Keenetic-Config-Manager"
TAG = "v2.1.0"
NAME = f"{APP}-{TAG}"
DIST = Path("dist")
PAYLOAD = Path("launcher/payload")
MODULES = "-mod=vendor" if Path("vendor/modules.txt").is_file() else "-mod=readonly"
TARGET = dict(os.environ, GOOS="windows", GOARCH="amd64", CGO_ENABLED="0")


def digest(file):
    return sha256(file.read_bytes()).hexdigest()


def build(package, output, flags=""):
    subprocess.run(["go", "build", MODULES, "-tags=purego", "-trimpath", "-buildvcs=false",
                    f"-ldflags=-s -w -buildid= {flags}".strip(), "-o", str(output), package],
                   check=True, env=TARGET)


def main():
    if not which("rsrc"):
        raise SystemExit("Install rsrc with go install github.com/akavel/rsrc@v0.10.2")
    DIST.mkdir(exist_ok=True)
    PAYLOAD.mkdir(parents=True, exist_ok=True)
    icon = PAYLOAD / f"{APP}.ico"
    copy2(Path("assets") / icon.name, icon)
    licenses = [Path("ndw4/licenses") / f for f in ("Go-LICENSE", "Go-PATENTS")]
    for file in licenses:
        copy2(file, PAYLOAD / file.name)

    helper = PAYLOAD / "kcm-ndw4.exe"
    build("./ndw4", helper)
    template = (Path("src") / f"{APP}.ps1").read_text(encoding="utf-8-sig")
    marker = "__KCM_HELPER_SHA256__"
    if template.count(marker) != 1:
        raise ValueError("Missing or duplicate helper hash marker")
    script = PAYLOAD / f"{APP}.ps1"
    script.write_bytes(template.replace(marker, digest(helper)).replace("\n", "\r\n").encode("utf-8-sig"))
    subprocess.run(["rsrc", "-arch", "amd64", "-ico", str(icon),
                    "-o", "launcher/icon_windows_amd64.syso"], check=True)
    exe = DIST / f"{NAME}.exe"
    build("./launcher", exe, "-H=windowsgui")
    data = exe.read_bytes()
    if not data.startswith(b"MZ") or any(f.read_bytes() not in data for f in (helper, script, icon)):
        raise ValueError("The portable EXE does not contain the checked payload")

    bundle = DIST / f"{NAME}.zip"
    with ZipFile(bundle, "w", compression=ZIP_DEFLATED) as z:
        for file in (exe, helper, script, icon, *licenses, Path("CHANGELOG.md"), Path("README.md"),
                     Path(f"docs/releases/{TAG}.md")):
            z.write(file, file.name)
        z.writestr("SHA256.txt", "".join(f"{digest(f)}  {f.name}\n" for f in (exe, helper, script, icon)))
    with ZipFile(bundle) as z:
        if z.testzip() is not None or z.read(script.name) != script.read_bytes():
            raise ValueError("Release ZIP verification failed")
    sums = "".join(f"{digest(f)}  {f.name}\n" for f in (exe, bundle))
    (DIST / "SHA256.txt").write_bytes(sums.encode("ascii"))
    print(sums, end="")


if __name__ == "__main__":
    main()
