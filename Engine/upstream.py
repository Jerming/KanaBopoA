"""Reconstruct a reviewed source tree. Never pull/merge upstream into this checkout."""
from pathlib import Path
from hashlib import sha256
import json
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile

HERE = Path(__file__).resolve().parent
PIN = json.loads((HERE / "upstream.lock.json").read_text())
PATCHES = ["KanaBopoA.patch", "Trim.patch", "TypoHighlight.patch",
           "ZhuyinOptions.patch", "SmartInput.patch", "CaretPositionChannel.patch"]
SWIFT_UNITS = ["LocalAdvisor", "Composition", "CompositionAdvice", "TypoHighlight"]
COPIES = ["MenuAction.swift", "InputCaret.swift", "AboutPanel.swift", "SettingsRoute.swift", "PhraseHook.swift"]
HEADER = re.compile(rb"@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@.*")


def require(ok, message):
    if not ok:
        raise SystemExit("Upstream check failed: " + message)


def digest(path):
    return sha256(path.read_bytes()).hexdigest()


def patch(src, name):
    # One-based unified diffs, including zero-context insertions. Refuse even
    # a one-line offset. No search, fuzz, reversal or partial acceptance.
    lines = (HERE / name).read_bytes().splitlines(keepends=True)
    i = 0
    require(lines, "empty " + name)
    while i < len(lines):
        require(lines[i].startswith(b"--- a/"), f"{name} bad file header {i+1}")
        path = lines[i][6:].strip().decode()
        require(not Path(path).is_absolute() and ".." not in Path(path).parts, path)
        file = src / path
        new = lines[i + 1].strip()
        require(new in (b"+++ /dev/null", ("+++ b/" + path).encode()), "invalid destination")
        original = file.read_bytes().splitlines(keepends=True)
        output = []
        i += 2
        start = 0
        while i < len(lines) and lines[i].startswith(b"@@ "):
            hunk = HEADER.fullmatch(lines[i].rstrip(b"\n"))
            require(hunk, f"bad hunk in {name}:{i+1}")
            old, count, dest, size = (int(n or b"1") for n in hunk.groups())
            index = old - int(count > 0)
            message = f"{name}:{i+1} in {path} at line {old}"
            require(start <= index <= len(original), message)
            output += original[start:index]
            require(dest - int(size > 0) == len(output), "shifted " + message)
            start = index
            i += 1
            removed, added = 0, 0
            while removed < count or added < size:
                line = lines[i]
                require(line[:1] in (b"-", b"+", b" "), message)
                if line[:1] != b"+":
                    require(start < len(original) and original[start] == line[1:], "mismatch " + message)
                    start += 1
                    removed += 1
                if line[:1] != b"-":
                    output.append(line[1:])
                    added += 1
                i += 1
            require((removed, added) == (count, size), message)
        output += original[start:]
        if new == b"+++ /dev/null":
            require(not output, "unexpected residue in " + path)
            file.unlink()
        else:
            file.write_bytes(b"".join(output))


def prepare(src, local=None):
    rev = PIN["revision"]
    require(re.fullmatch("[0-9a-f]{40}", rev), "expected immutable commit")
    require(not any(src.iterdir()), "destination must be empty")
    with tempfile.TemporaryDirectory() as td:
        tar = Path(td) / "source.tar.gz"
        if local:
            shutil.copyfile(local, tar)
        else:
            url = "https://codeload.github.com/openvanilla/McBopomofo/tar.gz/" + rev
            subprocess.run(["curl", "-q", "-fsS", "--proto", "=https", "--retry", "2", "--max-time", "120",
                            "-o", str(tar), url], check=True)
        require(digest(tar) == PIN["archive"], "archive SHA-256")
        with tarfile.open(tar, "r:gz") as archive:
            for item in archive:
                parts = Path(item.name).parts
                require(parts and parts[0] == "McBopomofo-" + rev and ".." not in parts and
                        (item.isfile() or item.isdir()), "unexpected archive entry")
                if item.isdir():
                    continue
                output = src.joinpath(*parts[1:])
                output.parent.mkdir(parents=True, exist_ok=True)
                with output.open("xb") as dest:
                    shutil.copyfileobj(archive.extractfile(item), dest)
                output.chmod(0o755 if item.mode & 0o111 else 0o644)

    for name in PATCHES:
        patch(src, name)
    source = src / "Source"
    for name in COPIES + [unit + ".swift" for unit in SWIFT_UNITS]:
        shutil.copyfile(HERE / name, source / name)
    shutil.copyfile(HERE.parent / "Sources/CaretPositionChannel.swift", source / "CaretPositionChannel.swift")
    for file, notice in [("LICENSE.txt", "McBopomofo"), ("ACKNOWLEDGEMENTS.md", "Acknowledgements")]:
        require(digest(src / file) == digest(HERE / "Notices" / (notice + ".txt")), "review " + file)
    require(digest(HERE.parent / "LICENSE") == digest(HERE / "Notices/XiaoGu.txt"), "local license")
    shutil.copytree(HERE / "Notices", source / "Notices", ignore=shutil.ignore_patterns(".DS_Store"))
    for locale in ("Base", "en", "zh-Hant"):
        credit = "Credits-zh-Hant.rtf" if locale == "zh-Hant" else "Credits.rtf"
        shutil.copyfile(HERE / credit, source / (locale + ".lproj") / "Credits.rtf")
    lock = src / "McBopomofo.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
    lock.parent.mkdir(exist_ok=True, parents=True)
    shutil.copyfile(HERE / "Package.resolved", lock)
    verify(src)


def verify(src):
    # Hash every reviewed source, build phase, dependency pin and resource
    # before Xcode can run any code from this tree.
    hashes = []
    for p in sorted(src.rglob("*")):
        require(not p.is_symlink(), "unexpected link")
        if p.is_file():
            hashes.append(f"{p.relative_to(src)} {bool(p.stat().st_mode & 0o111)} {digest(p)}")
    fingerprint = sha256("\n".join(hashes).encode()).hexdigest()
    require(fingerprint == PIN["tree"], "unreviewed patched tree " + fingerprint)
    subprocess.run([sys.executable, "-I", "-B", str(HERE / "contract.py"), str(src)], check=True)
    print("Verified McBopomofo", PIN["revision"], "and", len(hashes), "prepared files")


if __name__ == "__main__":
    if sys.argv[1:2] == ["--check"] and len(sys.argv) in (2,3):
        with tempfile.TemporaryDirectory() as tmp:
            prepare(Path(tmp), *sys.argv[2:])
            subprocess.run([sys.executable, "-I", "-B", str(HERE / "Tests/contract_test.py"), tmp], check=True)
    elif sys.argv[1:2] == ["--prepare"] and len(sys.argv) in (3,4):
        prepare(Path(sys.argv[2]), *sys.argv[3:])
    else:
        sys.exit("Usage: upstream.py --check [archive] | --prepare EMPTY_DIRECTORY [archive]")
