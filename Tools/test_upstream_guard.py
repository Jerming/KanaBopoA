"""Offline integration checks. Only temporary Git repositories are changed."""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[1]


def run(*args, fails=None):
    result = subprocess.run(args, cwd=project, capture_output=True, text=True, stdin=subprocess.DEVNULL)
    if fails:
        if result.returncode == 0 or fails not in result.stderr:
            raise SystemExit(f"Expected {fails}, got {result.returncode}: {result.stderr}")
    elif result.returncode:
        raise SystemExit(result.stderr)
    return result.stdout.strip()


def git(*args, fails=None):
    return run("git", "-c", "user.name=Test", "-c", "user.email=test@example.invalid",
               "-c", "commit.gpgSign=false", *args, fails=fails)


with tempfile.TemporaryDirectory() as temp:
    project = Path(temp).resolve() / "repo"
    project.mkdir()
    for name in ("Tools", "Engine", "Sources", "Tests", ".github", "AGENTS.md"):
        src = root / name
        if src.is_dir():
            shutil.copytree(src, project / name, symlinks=True)
        else:
            shutil.copyfile(src, project / name)
    git("init", "-b", "main")
    git("init", "--bare", "../target")
    git("add", ".")
    install = (sys.executable, "-I", "-B", "Tools/upstream_guard.py", "--install")
    hook = project / ".git/hooks/pre-commit"
    hook.write_text("# unrelated\n")
    run(*install, fails="existing unrelated")
    if hook.read_text() != "# unrelated\n":
        raise SystemExit("Overwrote unrelated hook")
    hook.unlink()
    run(*install)
    git("commit", "-m", "Reviewed")
    git("push", "../target", "main")
    lock = project / "Engine/upstream.lock.json"
    lock.write_bytes(lock.read_bytes() + b" ")
    git("add", str(lock))
    git("commit", "-m", "Unreviewed", fails="unreviewed gate")
    git("restore", "--staged", "--worktree", "Engine/upstream.lock.json")
    for name in ("Engine/TypoHighlight.swift", "Engine/InputCaret.swift", "Engine/CaretPositionChannel.patch",
                 "Sources/CaretPositionChannel.swift", "Sources/CapsLock.swift"):
        git("rm", name)
        git("commit", "-m", "Missing feature", fails="missing regular file " + name)
        git("restore", "--staged", "--worktree", name)
    for name in ("Sources/LayoutRecovery.swift", "Engine/NativeClient.swift", "Engine/MixedToken.swift", "Engine/Japanese.tsv"):
        (project / name).write_text("// retired")
        git("add", name)
        git("commit", "-m", "Retired layout conversion", fails="refusing retired layout conversion")
        git("rm", "--force", name)
    # Model a commit that was made on another clone, outside our hooks.
    git("switch", "-c", "raw")
    (project / "Source").mkdir()
    (project / "Source/main.swift").write_text("// upstream")
    git("add", "Source")
    raw = git("commit-tree", git("write-tree"), "-p", "HEAD", "-m", "Raw")
    git("update-ref", "refs/heads/raw", raw)
    git("push", "../target", "raw", fails="refusing raw")
    git("switch", "main")
    git("merge", "--no-ff", "raw", "-m", "Merge raw", fails="refusing raw")
    print("Git guard passed clean commit/push, existing hook, changed lock, lost feature, raw push and merge")
