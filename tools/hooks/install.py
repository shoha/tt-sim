#!/usr/bin/env python3
"""Install, check, or uninstall repo-local git hooks for tt-sim.

Installs:
  - Native GDExtension auto-sync blocks into `post-checkout`, `post-merge`,
    and `post-rewrite` (idempotent marked blocks preserving existing hook lines).
  - The audio-normalization `pre-commit` hook (when `tools/hooks/pre-commit` exists).

Never modifies `core.hookspath`, so global hook chains such as
`/usr/local/dd/global_hooks` continue running and chaining into local hooks.

Usage:
    python3 tools/hooks/install.py             # install or update hooks
    python3 tools/hooks/install.py --check     # verify native-sync hooks are installed
    python3 tools/hooks/install.py --uninstall # remove tt-sim hook blocks cleanly
"""

from __future__ import annotations

import argparse
import os
import platform
import re
import stat
import subprocess
import sys

NATIVE_HOOK_NAMES = ("post-checkout", "post-merge", "post-rewrite")
BLOCK_START = "# >>> tt-sim native-sync >>>"
BLOCK_END = "# <<< tt-sim native-sync <<<"
PRE_COMMIT_START = "# >>> tt-sim pre-commit >>>"
PRE_COMMIT_END = "# <<< tt-sim pre-commit <<<"


def default_repo_root() -> str:
    script_dir = os.path.dirname(os.path.abspath(__file__))
    return os.path.dirname(os.path.dirname(script_dir))


def _git_output(repo_root: str, *args: str) -> str | None:
    try:
        proc = subprocess.run(
            ["git", "-C", repo_root, *args],
            capture_output=True,
            text=True,
            timeout=5,
        )
    except (OSError, subprocess.SubprocessError):
        return None
    if proc.returncode != 0:
        return None
    return proc.stdout.strip()


def resolve_hooks_dir(repo_root: str) -> str:
    """Resolve the repo-local hooks directory without touching global core.hookspath.

    Uses repo-local `core.hookspath` if explicitly configured in `.git/config`,
    otherwise `<git-common-dir>/hooks` (works in both standard clones and git
    worktrees, and stays compatible with global `core.hookspath` shims that chain
    into `.git/hooks/*`).
    """
    local_hp = _git_output(repo_root, "config", "--local", "--get", "core.hookspath")
    if local_hp:
        return (
            local_hp
            if os.path.isabs(local_hp)
            else os.path.normpath(os.path.join(repo_root, local_hp))
        )

    common_dir = _git_output(repo_root, "rev-parse", "--git-common-dir")
    if common_dir:
        resolved = (
            common_dir
            if os.path.isabs(common_dir)
            else os.path.normpath(os.path.join(repo_root, common_dir))
        )
        return os.path.join(resolved, "hooks")

    # Fallback when git itself is unavailable.
    return os.path.join(repo_root, ".git", "hooks")


def render_native_sync_block(hook_name: str) -> str:
    return "\n".join(
        [
            BLOCK_START,
            "_tt_native_sync_hook() {",
            '  [ "${TT_SKIP_NATIVE_SYNC:-0}" = "1" ] && return 0',
            '  _tt_root="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"',
            '  [ -f "$_tt_root/tools/native_sync.py" ] || return 0',
            '  _tt_py=""',
            "  for _tt_cand in python3 python py; do",
            '    if "$_tt_cand" --version >/dev/null 2>&1; then',
            '      _tt_py="$_tt_cand"',
            "      break",
            "    fi",
            "  done",
            '  [ -n "$_tt_py" ] || return 0',
            f'  "$_tt_py" "$_tt_root/tools/native_sync.py" --hook {hook_name} -- "$@" || '
            'echo "Warning: tt-sim native sync failed (non-fatal). '
            'Run: python3 tools/native_sync.py --build" >&2',
            "}",
            '_tt_native_sync_hook "$@" || true',
            BLOCK_END,
        ]
    )


def render_pre_commit_block(rel_from_root: str) -> str:
    return "\n".join(
        [
            PRE_COMMIT_START,
            "_tt_pre_commit_hook() {",
            '  _tt_root="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"',
            f'  [ -f "$_tt_root/{rel_from_root}" ] || return 0',
            '  _tt_py=""',
            "  for _tt_cand in python3 python py; do",
            '    if "$_tt_cand" --version >/dev/null 2>&1; then',
            '      _tt_py="$_tt_cand"',
            "      break",
            "    fi",
            "  done",
            '  if [ -z "$_tt_py" ]; then',
            '    echo "Warning: no working Python interpreter found on PATH -- '
            'skipping pre-commit hook (audio normalization)." >&2',
            "    return 0",
            "  fi",
            f'  "$_tt_py" "$_tt_root/{rel_from_root}" "$@"',
            "}",
            '_tt_pre_commit_hook "$@"',
            PRE_COMMIT_END,
        ]
    )


def _find_block_span(lines: list[str], start_marker: str, end_marker: str) -> tuple[int, int] | None:
    start_idx = None
    for idx, line in enumerate(lines):
        if line == start_marker and start_idx is None:
            start_idx = idx
        elif line == end_marker and start_idx is not None:
            return (start_idx, idx)
    return None


def upsert_marked_block(existing: str | None, block: str, start_marker: str, end_marker: str) -> str:
    """Insert or replace a marked block while preserving all surrounding hook lines."""
    block_lines = block.splitlines()
    if existing is None or existing == "":
        return "#!/bin/sh\n\n" + "\n".join(block_lines) + "\n"

    normalized = existing.replace("\r\n", "\n")
    lines = normalized.splitlines()
    span = _find_block_span(lines, start_marker, end_marker)
    if span is not None:
        start_idx, end_idx = span
        new_lines = lines[:start_idx] + block_lines + lines[end_idx + 1 :]
        return "\n".join(new_lines) + "\n"

    trimmed = normalized.rstrip("\n")
    return trimmed + "\n\n" + "\n".join(block_lines) + "\n"


def remove_marked_block(existing: str, start_marker: str, end_marker: str) -> str | None:
    """Remove a marked block. Returns None if only a bare shebang/blank lines remain."""
    normalized = existing.replace("\r\n", "\n")
    lines = normalized.splitlines()
    span = _find_block_span(lines, start_marker, end_marker)
    if span is None:
        return existing

    start_idx, end_idx = span
    before = lines[:start_idx]
    after = lines[end_idx + 1 :]
    while before and before[-1].strip() == "":
        before.pop()
    while after and after[0].strip() == "":
        after.pop(0)

    combined = before + ([""] if before and after else []) + after
    meaningful = [line for line in combined if line.strip() and not line.strip().startswith("#!")]
    if not meaningful:
        return None
    return "\n".join(combined) + "\n"


def _make_executable(path: str) -> None:
    if platform.system() == "Windows":
        return
    st = os.stat(path)
    os.chmod(path, st.st_mode | stat.S_IEXEC | stat.S_IXGRP | stat.S_IXOTH)


def _install_marked_hook(
    hooks_dir: str,
    hook_name: str,
    block: str,
    start_marker: str,
    end_marker: str,
) -> str:
    dest = os.path.join(hooks_dir, hook_name)
    existing: str | None = None
    if os.path.isfile(dest):
        with open(dest, "r", encoding="utf-8", errors="replace") as handle:
            existing = handle.read()
    updated = upsert_marked_block(existing, block, start_marker, end_marker)
    if existing != updated:
        with open(dest, "w", encoding="utf-8", newline="\n") as handle:
            handle.write(updated)
    _make_executable(dest)
    return dest


def _is_within(child: str, parent: str) -> bool:
    child_real = os.path.realpath(child)
    parent_real = os.path.realpath(parent)
    try:
        return os.path.commonpath([child_real, parent_real]) == parent_real
    except ValueError:
        return False


_LEGACY_PRE_COMMIT_TARGET = (
    r'''(?:"(?:[^"\n;]*[/\\])?tools[/\\]hooks[/\\]pre-commit"'''
    r"""|'(?:[^'\n;]*[/\\])?tools[/\\]hooks[/\\]pre-commit'"""
    r"""|(?:[^\s"';|&<>]*[/\\])?tools[/\\]hooks[/\\]pre-commit)"""
)
_LEGACY_PYTHON_INTERP = (
    r'''(?:"(?:[^"\n;]*[/\\])?(?:python(?:3(?:\.\d+)?)?|py)(?:\.exe)?"'''
    r"""|'(?:[^'\n;]*[/\\])?(?:python(?:3(?:\.\d+)?)?|py)(?:\.exe)?'"""
    r"""|(?:[^\s"';|&<>]*[/\\])?(?:python(?:3(?:\.\d+)?)?|py)(?:\.exe)?"""
    r"""|"?\$\{?(?:PY|PYTHON|PYTHON3)\}?"?)"""
)
_LEGACY_PRE_COMMIT_INVOCATION_RE = re.compile(
    rf"^(?:exec\s+)?(?:{_LEGACY_PYTHON_INTERP}\s+(?:-[A-Za-z0-9]+\s+)?)?"
    rf"{_LEGACY_PRE_COMMIT_TARGET}"
    rf"""(?:\s+(?:"\$@"|\$@))?"""
    r"(?:\s*\|\|\s*(?:exit|return)\s+(?:\$\?|1))?"
    r"(?:\s+#.*)?$"
)
_LEGACY_PRE_COMMIT_IF_GUARD_RE = re.compile(
    rf"^if\s+\[\[?\s+-[efrx]\s+{_LEGACY_PRE_COMMIT_TARGET}\s+\]\]?\s*;\s*then$"
)
_PYTHON_SHEBANG_RE = re.compile(r"^#!.*python(?:\d+(?:\.\d+)*)?(?:\s|$)")
_TOP_LEVEL_DEF_RE = re.compile(r"^def\s+([A-Za-z_][A-Za-z0-9_]*)\s*\(", re.MULTILINE)


def _is_legacy_pre_commit_invocation(stripped_line: str) -> bool:
    if not stripped_line or stripped_line.startswith("#"):
        return False
    return bool(_LEGACY_PRE_COMMIT_INVOCATION_RE.match(stripped_line))


def _match_legacy_windows_pre_commit_wrapper(lines: list[str], start: int) -> int | None:
    """Match the historical unmarked 12-line Windows pre-commit wrapper starting at `start`."""
    if lines[start].strip() not in ('PY=""', "PY=''"):
        return None
    collected: list[str] = []
    idx = start
    while idx < len(lines) and len(collected) < 12:
        stripped = lines[idx].strip()
        if stripped:
            collected.append(stripped)
        idx += 1
    if len(collected) != 12:
        return None
    if (
        collected[1] == "for candidate in python3 python py; do"
        and collected[2] == 'if "$candidate" --version >/dev/null 2>&1; then'
        and collected[3] == 'PY="$candidate"'
        and collected[4] == "break"
        and collected[5] == "fi"
        and collected[6] == "done"
        and collected[7] == 'if [ -z "$PY" ]; then'
        and collected[8].startswith("echo ")
        and "no working Python interpreter found on PATH" in collected[8]
        and "audio normalization" in collected[8]
        and collected[9] in ("exit 0", "return 0")
        and collected[10] == "fi"
        and _is_legacy_pre_commit_invocation(collected[11])
    ):
        return idx
    return None


def _is_legacy_python_pre_commit(text: str, hook_source_text: str | None = None) -> bool:
    """Return True if `text` is an unmarked copy of tools/hooks/pre-commit."""
    normalized = text.replace("\r\n", "\n").strip()
    if not normalized:
        return False
    if hook_source_text is not None and normalized == hook_source_text.replace("\r\n", "\n").strip():
        return True
    first_line = normalized.splitlines()[0].strip()
    if not _PYTHON_SHEBANG_RE.match(first_line):
        return False
    has_markers = (
        "normalize_audio.py" in normalized
        and "assets/audio/" in normalized
        and (
            "get_staged_audio_files" in normalized
            or "auto-normalizes staged audio files" in normalized
        )
    )
    if not has_markers:
        return False
    defined_funcs = set(_TOP_LEVEL_DEF_RE.findall(normalized))
    return defined_funcs.issubset({"get_staged_audio_files", "main"})


def _remove_all_marked_blocks(lines: list[str], start_marker: str, end_marker: str) -> list[str]:
    result = list(lines)
    while True:
        span = _find_block_span(result, start_marker, end_marker)
        if span is None:
            return result
        start_idx, end_idx = span
        result = result[:start_idx] + result[end_idx + 1 :]


def _strip_legacy_pre_commit_shell_lines(lines: list[str]) -> tuple[list[str], bool]:
    """Strip legacy unmarked tools/hooks/pre-commit wrapper blocks and invocations."""
    out: list[str] = []
    removed_any = False
    idx = 0
    total = len(lines)
    while idx < total:
        win_end = _match_legacy_windows_pre_commit_wrapper(lines, idx)
        if win_end is not None:
            removed_any = True
            idx = win_end
            continue

        line = lines[idx]
        if line == line.lstrip():
            if (
                idx + 2 < total
                and _LEGACY_PRE_COMMIT_IF_GUARD_RE.match(line.strip())
                and _is_legacy_pre_commit_invocation(lines[idx + 1].strip())
                and lines[idx + 2].strip() == "fi"
            ):
                removed_any = True
                idx += 3
                continue

            if _is_legacy_pre_commit_invocation(line.strip()):
                removed_any = True
                idx += 1
                continue

        out.append(line)
        idx += 1
    return out, removed_any


def _tidy_lines(lines: list[str]) -> list[str]:
    result: list[str] = []
    for line in lines:
        if line.strip() == "":
            if result and result[-1].strip() != "":
                result.append("")
        else:
            result.append(line)
    while result and result[-1].strip() == "":
        result.pop()
    return result


def _has_meaningful_hook_lines(lines: list[str]) -> bool:
    return any(line.strip() and not line.strip().startswith("#!") for line in lines)


def deduplicate_pre_commit(
    existing: str | None,
    hook_source_text: str | None = None,
) -> str | None:
    """Strip legacy unmarked tools/hooks/pre-commit copies or invocations while preserving custom lines.

    Self-heals files that already contain both a legacy unmarked block/copy and an appended
    `# >>> tt-sim pre-commit >>>` marked block. Returns None when no non-legacy content remains.
    """
    if existing is None or existing == "":
        return None

    normalized = existing.replace("\r\n", "\n")
    lines = normalized.splitlines()

    outside_lines = _remove_all_marked_blocks(lines, PRE_COMMIT_START, PRE_COMMIT_END)
    if _is_legacy_python_pre_commit("\n".join(outside_lines), hook_source_text):
        return None

    span = _find_block_span(lines, PRE_COMMIT_START, PRE_COMMIT_END)
    if span is None:
        cleaned, removed_any = _strip_legacy_pre_commit_shell_lines(lines)
        if not removed_any:
            return existing
        tidied = _tidy_lines(cleaned)
        if not _has_meaningful_hook_lines(tidied):
            return None
        return "\n".join(tidied) + "\n"

    start_idx, end_idx = span
    before_raw = lines[:start_idx]
    marked_lines = lines[start_idx : end_idx + 1]
    after_raw = _remove_all_marked_blocks(lines[end_idx + 1 :], PRE_COMMIT_START, PRE_COMMIT_END)
    removed_dup_marked = len(after_raw) != len(lines[end_idx + 1 :])

    before_clean, removed_before = _strip_legacy_pre_commit_shell_lines(before_raw)
    after_clean, removed_after = _strip_legacy_pre_commit_shell_lines(after_raw)

    if not (removed_before or removed_after or removed_dup_marked):
        return existing

    before_tidied = _tidy_lines(before_clean)
    after_tidied = _tidy_lines(after_clean)
    if not _has_meaningful_hook_lines(before_tidied + after_tidied):
        return None

    rebuilt: list[str] = []
    if before_tidied:
        rebuilt.extend(before_tidied)
        rebuilt.append("")
    rebuilt.extend(marked_lines)
    if after_tidied:
        rebuilt.append("")
        rebuilt.extend(after_tidied)
    return "\n".join(rebuilt) + "\n"


def _install_pre_commit(repo_root: str, hooks_dir: str) -> str | None:
    hook_source = os.path.join(repo_root, "tools", "hooks", "pre-commit")
    if not os.path.isfile(hook_source):
        return None

    dest = os.path.join(hooks_dir, "pre-commit")
    rel_from_root = os.path.relpath(hook_source, repo_root).replace("\\", "/")

    if os.path.islink(dest):
        if os.path.realpath(dest) == os.path.realpath(hook_source):
            if _is_within(hooks_dir, repo_root):
                _make_executable(dest)
                return dest
            # Replace a worktree-targeting symlink with a portable top-level resolving wrapper.
            os.unlink(dest)
        else:
            # Leave an unrelated user symlink untouched; do not clobber it.
            print(
                f"Note: leaving existing symlink {dest} -> {os.readlink(dest)} untouched.",
                file=sys.stderr,
            )
            return None

    # Always write a marked shell wrapper resolving $_tt_root via `git rev-parse --show-toplevel`
    # so installing from a worktree never creates a dangling symlink in <main>/.git/hooks.
    hook_source_text: str | None = None
    try:
        with open(hook_source, "r", encoding="utf-8", errors="replace") as handle:
            hook_source_text = handle.read()
    except OSError:
        pass

    existing: str | None = None
    if os.path.isfile(dest):
        with open(dest, "r", encoding="utf-8", errors="replace") as handle:
            existing = handle.read()

    cleaned = deduplicate_pre_commit(existing, hook_source_text=hook_source_text)
    block = render_pre_commit_block(rel_from_root)
    updated = upsert_marked_block(cleaned, block, PRE_COMMIT_START, PRE_COMMIT_END)
    if existing != updated:
        with open(dest, "w", encoding="utf-8", newline="\n") as handle:
            handle.write(updated)
    _make_executable(dest)
    return dest


def install_hooks(repo_root: str, quiet: bool = False) -> list[str]:
    hooks_dir = resolve_hooks_dir(repo_root)
    os.makedirs(hooks_dir, exist_ok=True)

    global_hp = _git_output(repo_root, "config", "--global", "--get", "core.hookspath")
    local_hp = _git_output(repo_root, "config", "--local", "--get", "core.hookspath")
    if global_hp and not local_hp and not quiet:
        print(
            f"Note: preserving global core.hookspath ({global_hp}); "
            f"installing repo-local hooks in {hooks_dir}"
        )

    installed: list[str] = []
    for hook_name in NATIVE_HOOK_NAMES:
        block = render_native_sync_block(hook_name)
        dest = _install_marked_hook(hooks_dir, hook_name, block, BLOCK_START, BLOCK_END)
        installed.append(dest)
        if not quiet:
            print(f"Installed native-sync hook: {dest}")

    pre_commit_dest = _install_pre_commit(repo_root, hooks_dir)
    if pre_commit_dest is not None:
        installed.append(pre_commit_dest)
        if not quiet:
            print(f"Installed pre-commit hook: {pre_commit_dest}")

    return installed


def check_hooks(repo_root: str, quiet: bool = False) -> tuple[bool, list[str]]:
    hooks_dir = resolve_hooks_dir(repo_root)
    problems: list[str] = []
    for hook_name in NATIVE_HOOK_NAMES:
        dest = os.path.join(hooks_dir, hook_name)
        if not os.path.isfile(dest):
            problems.append(f"{hook_name}: missing ({dest})")
            continue
        if platform.system() != "Windows" and not os.access(dest, os.X_OK):
            problems.append(f"{hook_name}: not executable ({dest})")
            continue
        with open(dest, "r", encoding="utf-8", errors="replace") as handle:
            content = handle.read().replace("\r\n", "\n")
        expected = render_native_sync_block(hook_name)
        if expected not in content:
            problems.append(f"{hook_name}: native-sync block missing or outdated ({dest})")

    ok = len(problems) == 0
    if not quiet:
        if ok:
            print(f"All native-sync git hooks are installed in {hooks_dir}")
        else:
            print("Native-sync git hooks check failed:", file=sys.stderr)
            for item in problems:
                print(f"  - {item}", file=sys.stderr)
            print("Run: python3 tools/hooks/install.py", file=sys.stderr)
    return ok, problems


def uninstall_hooks(repo_root: str, quiet: bool = False) -> list[str]:
    hooks_dir = resolve_hooks_dir(repo_root)
    modified: list[str] = []
    if not os.path.isdir(hooks_dir):
        return modified

    for hook_name in NATIVE_HOOK_NAMES:
        dest = os.path.join(hooks_dir, hook_name)
        if not os.path.isfile(dest):
            continue
        with open(dest, "r", encoding="utf-8", errors="replace") as handle:
            content = handle.read()
        if BLOCK_START not in content:
            continue
        remaining = remove_marked_block(content, BLOCK_START, BLOCK_END)
        if remaining is None:
            os.unlink(dest)
            modified.append(dest)
            if not quiet:
                print(f"Removed hook file: {dest}")
        elif remaining != content:
            with open(dest, "w", encoding="utf-8", newline="\n") as handle:
                handle.write(remaining)
            modified.append(dest)
            if not quiet:
                print(f"Removed native-sync block from: {dest}")

    # Clean up pre-commit only if it's our own symlink or marked block.
    pre_dest = os.path.join(hooks_dir, "pre-commit")
    hook_source = os.path.join(repo_root, "tools", "hooks", "pre-commit")
    if os.path.islink(pre_dest) and os.path.isfile(hook_source):
        if os.path.realpath(pre_dest) == os.path.realpath(hook_source):
            os.unlink(pre_dest)
            modified.append(pre_dest)
            if not quiet:
                print(f"Removed pre-commit symlink: {pre_dest}")
    elif os.path.isfile(pre_dest):
        with open(pre_dest, "r", encoding="utf-8", errors="replace") as handle:
            content = handle.read()
        if PRE_COMMIT_START in content:
            remaining = remove_marked_block(content, PRE_COMMIT_START, PRE_COMMIT_END)
            if remaining is None:
                os.unlink(pre_dest)
                modified.append(pre_dest)
                if not quiet:
                    print(f"Removed pre-commit hook: {pre_dest}")
            elif remaining != content:
                with open(pre_dest, "w", encoding="utf-8", newline="\n") as handle:
                    handle.write(remaining)
                modified.append(pre_dest)
                if not quiet:
                    print(f"Removed tt-sim pre-commit block from: {pre_dest}")

    return modified


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Install, check, or uninstall tt-sim repo-local git hooks."
    )
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument(
        "--check", action="store_true", help="Verify native-sync hooks are installed and current."
    )
    mode.add_argument(
        "--uninstall", action="store_true", help="Remove tt-sim hook blocks cleanly."
    )
    parser.add_argument(
        "--repo-root",
        default=default_repo_root(),
        help="Target git repository root (defaults to this checkout).",
    )
    parser.add_argument("-q", "--quiet", action="store_true", help="Suppress output.")
    args = parser.parse_args(argv)

    repo_root = os.path.abspath(args.repo_root)
    if args.check:
        ok, _ = check_hooks(repo_root, quiet=args.quiet)
        return 0 if ok else 1
    if args.uninstall:
        uninstall_hooks(repo_root, quiet=args.quiet)
        return 0

    install_hooks(repo_root, quiet=args.quiet)
    return 0


if __name__ == "__main__":
    sys.exit(main())
