#!/usr/bin/python3 -I
"""Install a repository-local guard. Hooks never execute code from a merged tree."""
# guBopomofo upstream guard v1
from pathlib import Path
import json
import os
import subprocess
import sys
import tempfile


# Changes to these gate inputs require review outside the proposed Git tree.
# The prepared-tree digest in the lock covers the patches and installed sources.
PROTECTED = ("Engine/upstream.lock.json", "Engine/upstream.py", "Engine/contract.py",
             "Engine/Tests/contract_test.py", "Engine/Tests/upstream_test.py",
             "Engine/build.sh", "Engine/verify.py", "Engine/feature-tests.sh",
             ".github/workflows/upstream.yml", "Tools/upstream_guard.py")
REQUIRED = ("AGENTS.md", "Engine/KanaBopoA.patch", "Engine/Trim.patch", "Engine/TypoHighlight.patch",
            "Engine/ZhuyinOptions.patch", "Engine/SmartInput.patch", "Engine/CaretPositionChannel.patch",
            "Engine/InputCaret.swift", "Sources/CaretPositionChannel.swift",
            "Engine/Composition.swift", "Engine/CompositionAdvice.swift", "Engine/Tests/CompositionTests.swift",
            "Engine/LocalAdvisor.swift",
            "Engine/Tests/Typing/ZhuyinOptions.inc", "Engine/Tests/LocalAdvisorTests.swift",
            "Engine/TypoHighlight.swift", "Engine/PhraseHook.swift", "Engine/Tests/Typing/Probe.m",
            "Sources/InputEngine.swift", "Sources/SmartCaret.swift", "Sources/HUD.swift", "Sources/CapsLock.swift",
            "Tests/Engine/main.swift", "Tests/Web/VerifyWeb.swift", "Tests/UI/main.swift")
RETIRED = {"Sources/LayoutRecovery.swift", "Sources/LayoutDetector.swift", "Sources/LayoutWeights.swift",
           "Sources/RomajiDetector.swift", "Sources/NativeTransport.swift", "Engine/NativeClient.swift",
           "Engine/MixedToken.swift", "Engine/JapaneseCandidates.swift", "Engine/Japanese.tsv",
           "Engine/generate_japanese.py", "Engine/SmartComposition.swift"}
HOOKS = ("pre-commit", "pre-merge-commit", "pre-push")
APPROVED = {}  # replaced only in the copies installed in .git/hooks


def git(*args):
    return subprocess.check_output(["git", *args], stdin=subprocess.DEVNULL)


def require(condition, detail):
    if not condition:
        sys.exit("guBopomofo: " + detail + ". See AGENTS.md.")


def inspect(tree, baseline):
    # Read Git objects directly. Never trust the working tree or a replacement
    # hook in an incoming merge. A pending-conflict index makes write-tree fail.
    files = {}
    for item in git("ls-tree", "-rz", "--full-tree", tree).split(b"\0"):
        if not item:
            continue
        info, path = item.split(b"\t", 1)
        mode, kind, oid = info.split()
        name = os.fsdecode(path)
        require(name.split("/")[0].lower() not in ("source", "mcbopomofo.xcodeproj", "mcbopomofotests"),
                "refusing raw McBopomofo project " + name)
        require(name not in RETIRED, "refusing retired layout conversion " + name)
        files[name] = (mode, kind, oid)
    result = {}
    for name in REQUIRED + PROTECTED:
        require(name in files and files[name][0] in (b"100644", b"100755"), "missing regular file " + name)
        if name in PROTECTED:
            mode, _, oid = files[name]
            result[name] = mode.decode() + ":" + oid.decode()
            if baseline is not None:
                require(result[name] == baseline.get(name), "unreviewed gate or upstream revision in " + name)
    return result


def install():
    root = Path(git("rev-parse", "--show-toplevel").decode().strip()).resolve()
    src = Path(__file__).resolve()
    require(src == root / "Tools/upstream_guard.py", "run reviewed Tools/upstream_guard.py in this repository")
    hooks = Path(git("rev-parse", "--git-path", "hooks").decode().strip()).absolute()
    local = Path(git("rev-parse", "--git-common-dir").decode().strip()).resolve()
    require(hooks == local / "hooks" and not hooks.is_symlink(), "custom hooks directory, refusing to modify")
    tree = git("write-tree").decode().strip()
    base = inspect(tree, None)
    for name in PROTECTED:
        require(git("cat-file", "blob", base[name].split(":")[1]) == (root / name).read_bytes(),
                "staged and reviewed files differ at " + name)
    marker = b"# guBopomofo upstream guard v1\n"
    hooks.mkdir(exist_ok=True)
    for name in HOOKS:
        f = hooks / name
        require(not f.is_symlink() and (not f.exists() or marker in f.read_bytes()[:220]), "existing unrelated " + name)
    data = src.read_bytes().replace(b"APPROVED = {}", b"APPROVED = " + json.dumps(base, sort_keys=True).encode(), 1)
    for name in HOOKS:
        with tempfile.NamedTemporaryFile(dir=hooks, delete=False) as tmp:
            tmp.write(data)
            os.fchmod(tmp.fileno(), 0o700)
        os.replace(tmp.name, hooks / name)
    print("Installed local import guard:", ", ".join(HOOKS))


if __name__ == "__main__":
    action = Path(sys.argv[0]).name
    if action == "upstream_guard.py" and sys.argv[1:] == ["--install"]:
        install()
    elif action == "upstream_guard.py" and sys.argv[1:] == ["--check"]:
        inspect("HEAD", None)
    elif action in HOOKS and APPROVED:
        if action == "pre-push":
            for line in sys.stdin:
                _, oid, ref, _ = line.split()
                if ref.startswith("refs/heads/") and oid.strip("0"):
                    inspect(oid, APPROVED)
        else:
            inspect(git("write-tree").decode().strip(), APPROVED)
    else:
        sys.exit("Usage: python3 -I Tools/upstream_guard.py --install | --check")
