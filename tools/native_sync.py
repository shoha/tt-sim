#!/usr/bin/env python3
"""Deterministic source-hash stamping and auto-sync for tt-sim's native GDExtension.

Computes a cross-platform SHA-256 fingerprint over all native/ build inputs,
compares it against native/bin/.build_stamp, and rebuilds with SCons (falling
back to `uvx --from scons scons` or `pipx run scons`) under a per-repo lockfile.

Usage:
    python3 tools/native_sync.py --check [--json] [--quiet]
    python3 tools/native_sync.py --build [--force] [--target template_debug]
    python3 tools/native_sync.py --auto  [--force]
"""

from __future__ import annotations

import argparse
import datetime
import errno
import hashlib
import json
import os
import platform
import re
import shlex
import shutil
import subprocess
import sys
import time
import uuid
from typing import Any

STAMP_SCHEMA = 1
STAMP_REL_PATH = os.path.join("native", "bin", ".build_stamp")
LOCK_REL_PATH = os.path.join("native", "bin", ".build.lock")
GDEXT_REL_PATH = os.path.join("native", "tt_scatter.gdextension")
LIB_NAME_BASE = "libttscatter"

SOURCE_EXTENSIONS = (".h", ".hpp", ".c", ".cpp", ".cc")
SOURCE_FILES = (
    os.path.join("native", "SConstruct"),
    os.path.join("native", "build_profile.json"),
)
SOURCE_ROOTS = (
    os.path.join("native", "src"),
    os.path.join("native", "core"),
    os.path.join("native", "thirdparty"),
)

EXIT_FRESH = 0
EXIT_ERROR = 1
EXIT_MISSING = 2
EXIT_STALE = 3
EXIT_NO_BUILDER = 4

FIX_COMMAND = "python3 tools/native_sync.py --build"
ZERO_SHA = "0" * 40


def default_repo_root() -> str:
    return os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def detect_platform() -> str:
    plat = sys.platform.lower()
    if plat == "darwin":
        return "macos"
    if plat.startswith("linux"):
        return "linux"
    if plat in ("win32", "cygwin", "msys"):
        return "windows"
    return plat


def detect_arch() -> str:
    machine = platform.machine().lower()
    if machine in ("arm64", "aarch64", "armv8", "arm64v8"):
        return "arm64"
    if machine in ("x86_64", "amd64", "x64"):
        return "x86_64"
    return machine or "x86_64"


def expected_lib_name(plat: str, arch: str, target: str) -> str:
    if plat == "macos":
        return f"{LIB_NAME_BASE}.macos.{target}.dylib"
    if plat == "windows":
        return f"{LIB_NAME_BASE}.windows.{target}.{arch}.dll"
    return f"{LIB_NAME_BASE}.{plat}.{target}.{arch}.so"


def _is_hex_sha(value: str) -> bool:
    if len(value) != 40:
        return False
    try:
        int(value, 16)
        return True
    except ValueError:
        return False


def _read_git_head_fast(git_entry: str) -> str:
    """Read a 40-char detached HEAD SHA from a .git dir or gitdir pointer file."""
    git_dir = git_entry
    if os.path.isfile(git_entry):
        try:
            with open(git_entry, "r", encoding="utf-8", errors="replace") as handle:
                first = handle.readline().strip()
        except OSError:
            return ""
        if not first.startswith("gitdir:"):
            return ""
        raw_target = first[len("gitdir:") :].strip()
        git_dir = (
            raw_target
            if os.path.isabs(raw_target)
            else os.path.normpath(os.path.join(os.path.dirname(git_entry), raw_target))
        )
    head_path = os.path.join(git_dir, "HEAD")
    try:
        with open(head_path, "r", encoding="utf-8", errors="replace") as handle:
            head = handle.readline().strip()
    except OSError:
        return ""
    if _is_hex_sha(head):
        return head.lower()
    if head.startswith("ref:"):
        ref_rel = head[len("ref:") :].strip()
        ref_path = os.path.join(git_dir, *ref_rel.split("/"))
        try:
            with open(ref_path, "r", encoding="utf-8", errors="replace") as handle:
                ref_sha = handle.readline().strip()
            if _is_hex_sha(ref_sha):
                return ref_sha.lower()
        except OSError:
            pass
    return ""


def resolve_godot_cpp_sha(repo_root: str) -> str:
    """Resolve native/godot-cpp commit SHA across clones, worktrees, and non-git dirs."""
    submod_dir = os.path.join(repo_root, "native", "godot-cpp")
    submod_git = os.path.join(submod_dir, ".git")
    if os.path.exists(submod_git):
        fast = _read_git_head_fast(submod_git)
        if fast:
            return fast
        try:
            proc = subprocess.run(
                ["git", "-C", submod_dir, "rev-parse", "HEAD"],
                capture_output=True,
                text=True,
                timeout=3,
            )
            if proc.returncode == 0:
                sha = proc.stdout.strip().lower()
                if _is_hex_sha(sha):
                    return sha
        except (OSError, subprocess.SubprocessError):
            pass

    try:
        proc = subprocess.run(
            ["git", "-C", repo_root, "ls-tree", "HEAD", "--", "native/godot-cpp"],
            capture_output=True,
            text=True,
            timeout=3,
        )
        if proc.returncode == 0:
            for line in proc.stdout.splitlines():
                parts = line.split()
                if len(parts) >= 3 and _is_hex_sha(parts[2]):
                    return parts[2].lower()
    except (OSError, subprocess.SubprocessError):
        pass

    return ""


def collect_source_paths(repo_root: str) -> list[str]:
    """Return sorted forward-slash paths (relative to repo_root) of all native build inputs."""
    found: set[str] = set()
    for rel in SOURCE_FILES:
        full = os.path.join(repo_root, rel)
        if os.path.isfile(full):
            found.add(rel.replace("\\", "/"))

    for root_rel in SOURCE_ROOTS:
        root_abs = os.path.join(repo_root, root_rel)
        if not os.path.isdir(root_abs):
            continue
        for dirpath, dirnames, filenames in os.walk(root_abs):
            dirnames[:] = sorted(d for d in dirnames if not d.startswith("."))
            for fname in filenames:
                if fname.startswith("."):
                    continue
                if os.path.splitext(fname)[1].lower() in SOURCE_EXTENSIONS:
                    full = os.path.join(dirpath, fname)
                    rel = os.path.relpath(full, repo_root).replace("\\", "/")
                    found.add(rel)

    return sorted(found)


def compute_source_hash(repo_root: str) -> str:
    """Deterministic SHA-256 over normalized native build inputs and godot-cpp SHA."""
    digest = hashlib.sha256()
    digest.update(b"tt-sim-native-source-v1\n")
    godot_cpp_sha = resolve_godot_cpp_sha(repo_root)
    digest.update(f"godot-cpp:{godot_cpp_sha}\n".encode("utf-8"))

    for rel in collect_source_paths(repo_root):
        full = os.path.join(repo_root, *rel.split("/"))
        with open(full, "rb") as handle:
            raw = handle.read()
        normalized = raw.replace(b"\r\n", b"\n")
        digest.update(f"file:{rel}\0{len(normalized)}\n".encode("utf-8"))
        digest.update(normalized)
        digest.update(b"\n")

    return digest.hexdigest()


def stamp_path_for(repo_root: str) -> str:
    return os.path.join(repo_root, STAMP_REL_PATH)


def read_build_stamp(repo_root: str) -> dict[str, Any] | None:
    path = stamp_path_for(repo_root)
    if not os.path.isfile(path):
        return None
    try:
        with open(path, "r", encoding="utf-8") as handle:
            data = json.load(handle)
        return data if isinstance(data, dict) else None
    except (OSError, ValueError):
        return None


def write_build_stamp(
    repo_root: str,
    plat: str,
    arch: str,
    target: str,
    lib_name: str,
    source_sha256: str | None = None,
) -> dict[str, Any]:
    """Atomically write native/bin/.build_stamp with top-level and per-target metadata."""
    sha = source_sha256 if source_sha256 is not None else compute_source_hash(repo_root)
    now_utc = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

    existing = read_build_stamp(repo_root)
    targets: dict[str, Any] = {}
    if existing and existing.get("schema") == STAMP_SCHEMA:
        prev_targets = existing.get("targets")
        if isinstance(prev_targets, dict):
            for key, value in prev_targets.items():
                if isinstance(key, str) and isinstance(value, dict):
                    targets[key] = dict(value)
        elif isinstance(existing.get("target"), str) and existing.get("target"):
            prev_t = existing["target"]
            targets[prev_t] = {
                "source_sha256": existing.get("source_sha256", ""),
                "platform": existing.get("platform", ""),
                "arch": existing.get("arch", ""),
                "target": prev_t,
                "lib_name": existing.get("lib_name", ""),
                "built_at_utc": existing.get("built_at_utc", ""),
            }

    entry = {
        "source_sha256": sha,
        "platform": plat,
        "arch": arch,
        "target": target,
        "lib_name": lib_name,
        "built_at_utc": now_utc,
    }
    targets[target] = entry

    payload = {
        "schema": STAMP_SCHEMA,
        "source_sha256": sha,
        "platform": plat,
        "arch": arch,
        "target": target,
        "lib_name": lib_name,
        "built_at_utc": now_utc,
        "targets": targets,
    }

    path = stamp_path_for(repo_root)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp_path = os.path.join(
        os.path.dirname(path),
        f".build_stamp.{os.getpid()}.{uuid.uuid4().hex[:8]}.tmp",
    )
    serialized = json.dumps(payload, indent=2, sort_keys=True) + "\n"
    try:
        with open(tmp_path, "w", encoding="utf-8", newline="\n") as handle:
            handle.write(serialized)
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(tmp_path, path)
    except Exception:
        try:
            if os.path.exists(tmp_path):
                os.unlink(tmp_path)
        except OSError:
            pass
        raise
    return payload


def check_status(
    repo_root: str,
    plat: str | None = None,
    arch: str | None = None,
    target: str = "template_debug",
) -> dict[str, Any]:
    """Check whether the native GDExtension library for (plat, arch, target) is fresh."""
    plat = plat or detect_platform()
    arch = arch or detect_arch()
    lib_name = expected_lib_name(plat, arch, target)
    expected_lib_rel = f"native/bin/{lib_name}"
    lib_abs = os.path.join(repo_root, "native", "bin", lib_name)
    gdext_abs = os.path.join(repo_root, GDEXT_REL_PATH)
    stamp_abs = stamp_path_for(repo_root)

    binary_present = os.path.isfile(lib_abs)
    gdext_present = os.path.isfile(gdext_abs)
    stamp_present = os.path.isfile(stamp_abs)
    current_sha = compute_source_hash(repo_root)
    built_sha = ""
    built_at_utc = ""

    status = "fresh"
    reason = "ok"
    exit_code = EXIT_FRESH

    if not binary_present:
        status = "missing"
        reason = "no_binary"
        exit_code = EXIT_MISSING
    elif not gdext_present:
        status = "missing"
        reason = "no_gdextension"
        exit_code = EXIT_MISSING
    elif not stamp_present:
        status = "stale"
        reason = "missing_stamp"
        exit_code = EXIT_STALE
    else:
        stamp = read_build_stamp(repo_root)
        if not stamp or stamp.get("schema") != STAMP_SCHEMA:
            status = "stale"
            reason = "invalid_stamp"
            exit_code = EXIT_STALE
        else:
            targets = stamp.get("targets")
            entry: dict[str, Any] | None = None
            if isinstance(targets, dict) and isinstance(targets.get(target), dict):
                entry = targets[target]
            elif stamp.get("target") in (None, "", target):
                entry = stamp

            if entry is None:
                status = "stale"
                reason = "target_not_stamped"
                exit_code = EXIT_STALE
            else:
                built_sha = str(entry.get("source_sha256", ""))
                built_at_utc = str(entry.get("built_at_utc", ""))
                stamped_plat = str(entry.get("platform", ""))
                stamped_arch = str(entry.get("arch", ""))
                stamped_lib = str(entry.get("lib_name", ""))
                arch_ok = (
                    not stamped_arch
                    or stamped_arch == arch
                    or (
                        plat == "macos"
                        and stamped_arch == "universal"
                        and arch in ("arm64", "x86_64", "universal")
                    )
                )
                lib_ok_stamp = not stamped_lib or stamped_lib == lib_name
                if stamped_plat and stamped_plat != plat:
                    status = "stale"
                    reason = "platform_mismatch"
                    exit_code = EXIT_STALE
                elif not arch_ok or not lib_ok_stamp:
                    status = "stale"
                    reason = "arch_mismatch"
                    exit_code = EXIT_STALE
                elif not built_sha or built_sha != current_sha:
                    status = "stale"
                    reason = "hash_mismatch"
                    exit_code = EXIT_STALE

    return {
        "status": status,
        "reason": reason,
        "exit_code": exit_code,
        "repo_root": os.path.abspath(repo_root),
        "platform": plat,
        "arch": arch,
        "target": target,
        "expected_lib": expected_lib_rel,
        "binary_present": binary_present,
        "gdextension_present": gdext_present,
        "stamp_present": stamp_present,
        "current_sha256": current_sha,
        "built_sha256": built_sha,
        "built_at_utc": built_at_utc,
        "fix_command": FIX_COMMAND,
    }


def _pid_is_alive(pid: int) -> bool:
    if pid <= 0:
        return False
    if os.name == "nt":
        try:
            proc = subprocess.run(
                ["tasklist", "/FI", f"PID eq {pid}", "/FO", "CSV", "/NH"],
                capture_output=True,
                text=True,
                timeout=2,
            )
            return f'"{pid}"' in proc.stdout
        except (OSError, subprocess.SubprocessError):
            return True
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    except OSError as exc:
        return exc.errno != errno.ESRCH


class BuildLock:
    """Atomic, non-corrupting per-repo lockfile under native/bin/.build.lock."""

    def __init__(
        self,
        repo_root: str,
        timeout_s: float = 600.0,
        poll_s: float = 0.2,
        stale_after_s: float = 1800.0,
    ) -> None:
        self.lock_path = os.path.join(repo_root, LOCK_REL_PATH)
        self.timeout_s = timeout_s
        self.poll_s = poll_s
        self.stale_after_s = stale_after_s
        self.token = uuid.uuid4().hex
        self._acquired = False

    def _is_lock_stale(self) -> bool:
        try:
            st = os.stat(self.lock_path)
        except FileNotFoundError:
            return False
        except OSError:
            return False

        age = time.time() - st.st_mtime
        if age > self.stale_after_s:
            return True

        try:
            with open(self.lock_path, "r", encoding="utf-8") as handle:
                data = json.load(handle)
        except (OSError, ValueError):
            # Allow a brief grace window for another process still writing the file.
            return age > 2.0

        if not isinstance(data, dict):
            return age > 2.0
        pid = data.get("pid")
        if isinstance(pid, int) and not _pid_is_alive(pid):
            return True
        started = data.get("started_at")
        if isinstance(started, (int, float)) and (time.time() - float(started)) > self.stale_after_s:
            return True
        return False

    def acquire(self) -> None:
        os.makedirs(os.path.dirname(self.lock_path), exist_ok=True)
        deadline = time.monotonic() + self.timeout_s
        payload = json.dumps(
            {
                "pid": os.getpid(),
                "token": self.token,
                "started_at": time.time(),
            }
        )
        while True:
            try:
                fd = os.open(self.lock_path, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o644)
                try:
                    os.write(fd, payload.encode("utf-8"))
                finally:
                    os.close(fd)
                self._acquired = True
                return
            except FileExistsError:
                if self._is_lock_stale():
                    try:
                        os.unlink(self.lock_path)
                    except OSError:
                        pass
                    continue
                if time.monotonic() >= deadline:
                    raise TimeoutError(
                        f"Timed out waiting for native build lock: {self.lock_path}"
                    )
                time.sleep(self.poll_s)

    def release(self) -> None:
        if not self._acquired:
            return
        self._acquired = False
        try:
            with open(self.lock_path, "r", encoding="utf-8") as handle:
                data = json.load(handle)
            if isinstance(data, dict) and data.get("token") == self.token:
                os.unlink(self.lock_path)
        except (OSError, ValueError):
            pass

    def __enter__(self) -> "BuildLock":
        self.acquire()
        return self

    def __exit__(self, _exc_type: Any, _exc: Any, _tb: Any) -> None:
        self.release()


def parse_command_override(override: str, posix: bool | None = None) -> list[str]:
    """Parse a TT_SCONS_CMD override string across POSIX and Windows quoting conventions."""
    is_posix = (os.name != "nt") if posix is None else posix
    tokens = shlex.split(override, posix=is_posix)
    if not is_posix:
        cleaned: list[str] = []
        for token in tokens:
            if len(token) >= 2 and token[0] == '"' and token[-1] == '"':
                cleaned.append(token[1:-1])
            else:
                cleaned.append(token)
        return cleaned
    return tokens


_MSYS_POSIX_PREFIX_RE = re.compile(
    r"^/(mingw32|mingw64|ucrt64|clang32|clang64|clangarm64|msys64|usr)(/|$)",
    re.IGNORECASE,
)
_MINGW_LLVM_COMPILERS = ("x86_64-w64-mingw32-clang++.exe",)
_MINGW_GCC_COMPILERS = ("x86_64-w64-mingw32-g++.exe",)
_CMD_QUOTE_TRIGGER_RE = re.compile(r'[\s&<>()@^|;"]')


def _resolve_windows_batch_exe(cmd: list[str]) -> list[str]:
    """On Windows, resolve an extensionless command to its .cmd/.bat shim path if present."""
    if os.name != "nt" or not cmd:
        return cmd
    exe = cmd[0]
    lower = exe.lower()
    if not lower.endswith((".cmd", ".bat", ".exe", ".com")):
        resolved = shutil.which(exe)
        if resolved and resolved.lower().endswith((".cmd", ".bat")):
            return [resolved, *cmd[1:]]
    return cmd


def _is_windows_abs_path(path: str) -> bool:
    return (
        os.path.isabs(path)
        or bool(re.match(r"^[A-Za-z]:[/\\]", path))
        or path.startswith("\\\\")
    )


def _quote_windows_cmd_arg(arg: str) -> str:
    """Quote one argument for inclusion inside cmd.exe /d /s /c \"...\"."""
    if not arg:
        return '""'
    if not _CMD_QUOTE_TRIGGER_RE.search(arg):
        return arg
    escaped = re.sub(r'(\\*)"', r'\1\1\\"', arg)
    escaped = re.sub(r"(\\+)$", r"\1\1", escaped)
    return f'"{escaped}"'


def _build_windows_batch_cmdline(
    cmd: list[str],
    env: dict[str, str] | None = None,
) -> tuple[str, str | None]:
    """Build a cmd.exe /d /s /c command line and optional executable for a .cmd/.bat command."""
    src_env = os.environ if env is None else env
    comspec = (src_env.get("ComSpec") or src_env.get("COMSPEC") or "cmd.exe").strip() or "cmd.exe"
    inner = " ".join(_quote_windows_cmd_arg(arg) for arg in cmd)
    cmdline = f'"{comspec}" /d /s /c "{inner}"'
    executable = comspec if _is_windows_abs_path(comspec) else None
    return cmdline, executable


def _inspect_mingw_prefix(path: str) -> tuple[bool, bool]:
    """Validate a Windows MinGW/llvm-mingw root and return (is_valid, use_llvm).

    Rejects MSYS2/Git Bash POSIX prefixes such as /mingw64 and requires an existing
    <root>/bin directory containing x86_64-w64-mingw32-clang++.exe or
    x86_64-w64-mingw32-g++.exe (matching native/godot-cpp/tools/windows.py).
    """
    raw = path.strip()
    if not raw:
        return False, False
    normalized = raw.replace("\\", "/")
    if _MSYS_POSIX_PREFIX_RE.match(normalized):
        return False, False
    if sys.platform == "win32" and normalized.startswith("/") and not normalized.startswith("//"):
        return False, False
    expanded = os.path.expanduser(raw)
    bin_dir = os.path.join(expanded, "bin")
    if not os.path.isdir(bin_dir):
        return False, False
    for compiler in _MINGW_LLVM_COMPILERS:
        if os.path.isfile(os.path.join(bin_dir, compiler)):
            return True, True
    for compiler in _MINGW_GCC_COMPILERS:
        if os.path.isfile(os.path.join(bin_dir, compiler)):
            return True, False
    return False, False


def _is_valid_mingw_prefix(path: str) -> bool:
    """Return True if path is a real Windows MinGW/llvm-mingw toolchain root."""
    valid, _ = _inspect_mingw_prefix(path)
    return valid


def _common_windows_mingw_dirs(env: dict[str, str]) -> list[str]:
    """Candidate Windows llvm-mingw install roots, preferring msvcrt Scoop installs."""
    candidates: list[str] = []
    scoop_roots: list[str] = []
    env_scoop = env.get("SCOOP", "").strip()
    if env_scoop:
        scoop_roots.append(os.path.expanduser(env_scoop))
    home_scoop = os.path.join(os.path.expanduser("~"), "scoop")
    if home_scoop not in scoop_roots:
        scoop_roots.append(home_scoop)

    for scoop_root in scoop_roots:
        for pkg in ("mingw-mstorsjo-llvm-msvcrt", "llvm-mingw"):
            cand = os.path.join(scoop_root, "apps", pkg, "current")
            if cand not in candidates:
                candidates.append(cand)
        apps_dir = os.path.join(scoop_root, "apps")
        if os.path.isdir(apps_dir):
            try:
                for entry in sorted(os.listdir(apps_dir)):
                    low = entry.lower()
                    if "llvm" in low and "mingw" in low:
                        cand = os.path.join(apps_dir, entry, "current")
                        if cand not in candidates:
                            candidates.append(cand)
            except OSError:
                pass

    for fixed in ("C:/llvm-mingw", "D:/llvm-mingw"):
        if fixed not in candidates:
            candidates.append(fixed)
    return candidates


def resolve_windows_mingw(env: dict[str, str] | None = None) -> tuple[str, bool] | None:
    """Resolve a validated Windows MinGW/llvm-mingw root and whether to use LLVM.

    Priority order:
      1. TT_MINGW_PREFIX (if valid)
      2. MINGW_PREFIX (if valid; rejects MSYS2/Git Bash POSIX values like /mingw64)
      3. x86_64-w64-mingw32-clang++ or x86_64-w64-mingw32-g++ on PATH whose parent
         directory is `bin`
      4. Common install roots (Scoop mingw-mstorsjo-llvm-msvcrt / llvm-mingw,
         C:/llvm-mingw, D:/llvm-mingw)
    """
    src_env = os.environ if env is None else env

    for var_name in ("TT_MINGW_PREFIX", "MINGW_PREFIX"):
        raw = src_env.get(var_name, "").strip()
        if not raw:
            continue
        valid, use_llvm = _inspect_mingw_prefix(raw)
        if valid:
            return os.path.expanduser(raw).rstrip("/\\"), use_llvm

    search_path = (src_env.get("PATH") or src_env.get("Path")) if env is not None else None
    for tool in ("x86_64-w64-mingw32-clang++", "x86_64-w64-mingw32-g++"):
        found = shutil.which(tool) if env is None else shutil.which(tool, path=search_path)
        if not found:
            continue
        parent = os.path.dirname(os.path.abspath(found))
        if os.path.basename(parent).lower() != "bin":
            continue
        root = os.path.dirname(parent)
        valid, use_llvm = _inspect_mingw_prefix(root)
        if valid:
            return root.rstrip("/\\"), use_llvm

    for cand in _common_windows_mingw_dirs(dict(src_env)):
        valid, use_llvm = _inspect_mingw_prefix(cand)
        if valid:
            return cand.rstrip("/\\"), use_llvm

    return None


def _prepare_windows_build_env(
    base_env: dict[str, str],
    mingw_info: tuple[str, bool] | None,
) -> dict[str, str]:
    """Prepare child environment for Windows SCons builds.

    Strips invalid POSIX MINGW_PREFIX (e.g. Git Bash's /mingw64) so godot-cpp's
    tools/windows.py never consumes it, and prepends <mingw_root>/bin to PATH
    when a validated MinGW/llvm-mingw root is active.
    """
    child_env = dict(base_env)
    raw_mingw = child_env.get("MINGW_PREFIX", "")
    if raw_mingw and not _is_valid_mingw_prefix(raw_mingw):
        child_env.pop("MINGW_PREFIX", None)
    if mingw_info is not None:
        mingw_root, _ = mingw_info
        bin_dir = os.path.join(mingw_root, "bin")
        path_sep = ";" if os.name == "nt" else os.pathsep
        path_key = "PATH" if ("PATH" in child_env or "Path" not in child_env) else "Path"
        existing = child_env.get(path_key, "")
        parts = [p for p in existing.split(path_sep) if p] if existing else []
        norm_bin = os.path.normcase(os.path.normpath(bin_dir))
        if not parts or os.path.normcase(os.path.normpath(parts[0])) != norm_bin:
            child_env[path_key] = f"{bin_dir}{path_sep}{existing}" if existing else bin_dir
    return child_env


def resolve_builder() -> list[str] | None:
    """Resolve SCons invocation: TT_SCONS_CMD -> scons -> uvx -> pipx."""
    override = os.environ.get("TT_SCONS_CMD", "").strip()
    if override:
        parsed = parse_command_override(override)
        return _resolve_windows_batch_exe(parsed) if parsed else None
    scons_path = shutil.which("scons")
    if scons_path:
        return [scons_path]
    uvx_path = shutil.which("uvx")
    if uvx_path:
        return [uvx_path, "--from", "scons", "scons"]
    pipx_path = shutil.which("pipx")
    if pipx_path:
        return [pipx_path, "run", "scons"]
    return None


def is_godot_running() -> bool:
    """Best-effort check for a running interactive (non-headless) Godot process."""
    try:
        if os.name == "nt":
            proc = subprocess.run(
                ["tasklist", "/FO", "CSV", "/NH"],
                capture_output=True,
                text=True,
                timeout=2,
            )
            if proc.returncode != 0:
                return False
            for line in proc.stdout.splitlines():
                lower = line.lower()
                if "godot" in lower and "console" not in lower:
                    return True
            return False

        proc = subprocess.run(
            ["ps", "-axo", "pid,args"],
            capture_output=True,
            text=True,
            timeout=2,
        )
        if proc.returncode != 0:
            return False
        my_pid = str(os.getpid())
        for raw_line in proc.stdout.splitlines():
            line = raw_line.strip()
            if not line:
                continue
            parts = line.split(None, 1)
            if len(parts) < 2 or parts[0] == my_pid:
                continue
            cmd = parts[1]
            if "--headless" in cmd:
                continue
            exe = cmd.split()[0]
            base = os.path.basename(exe).lower()
            if base in ("godot", "godot4", "godot-bin") or base.startswith("godot_v"):
                return True
    except (OSError, subprocess.SubprocessError):
        return False
    return False


def _skip_requested() -> bool:
    return os.environ.get("TT_SKIP_NATIVE_SYNC", "").strip() == "1"


def run_build(
    repo_root: str,
    plat: str | None = None,
    arch: str | None = None,
    target: str = "template_debug",
    jobs: int | None = None,
    force: bool = False,
    quiet: bool = False,
    json_output: bool = False,
) -> dict[str, Any]:
    """Build native/ if missing or stale (or if force=True), under a per-repo lockfile."""
    plat = plat or detect_platform()
    arch = arch or detect_arch()
    jobs = jobs if jobs and jobs > 0 else (os.cpu_count() or 4)
    log_stream = sys.stderr if json_output else sys.stdout

    if _skip_requested():
        if not quiet and not json_output:
            print("native_sync: skipped (TT_SKIP_NATIVE_SYNC=1)")
        return {
            "status": "skipped",
            "reason": "skipped_env",
            "exit_code": EXIT_FRESH,
            "rebuilt": False,
            "godot_running": False,
        }

    before = check_status(repo_root, plat=plat, arch=arch, target=target)
    if before["status"] == "fresh" and not force:
        if not quiet and not json_output:
            print(
                f"native_sync: fresh ({before['expected_lib']}, "
                f"sha256={before['current_sha256'][:12]})"
            )
        return {**before, "rebuilt": False, "godot_running": False}

    try:
        with BuildLock(repo_root):
            return _run_build_locked(
                repo_root=repo_root,
                plat=plat,
                arch=arch,
                target=target,
                jobs=jobs,
                force=force,
                quiet=quiet,
                json_output=json_output,
                log_stream=log_stream,
            )
    except (OSError, TimeoutError) as exc:
        print(f"native_sync: failed to acquire build lock: {exc}", file=sys.stderr)
        return {
            **before,
            "status": "error",
            "reason": "lock_error",
            "error": str(exc),
            "exit_code": EXIT_ERROR,
            "rebuilt": False,
            "godot_running": False,
        }


def _run_build_locked(
    repo_root: str,
    plat: str,
    arch: str,
    target: str,
    jobs: int,
    force: bool,
    quiet: bool,
    json_output: bool,
    log_stream: Any,
) -> dict[str, Any]:
    # Re-check after acquiring lock in case a concurrent build just finished.
    after_lock = check_status(repo_root, plat=plat, arch=arch, target=target)
    if after_lock["status"] == "fresh" and not force:
        if not quiet and not json_output:
            print(
                f"native_sync: fresh after waiting on concurrent build "
                f"({after_lock['expected_lib']}, sha256={after_lock['current_sha256'][:12]})"
            )
        return {**after_lock, "rebuilt": False, "godot_running": False}

    godot_cpp_sconstruct = os.path.join(repo_root, "native", "godot-cpp", "SConstruct")
    if not os.path.isfile(godot_cpp_sconstruct):
        msg = (
            "native_sync: native/godot-cpp is not initialized.\n"
            "  Run: git submodule update --init native/godot-cpp\n"
            "  (In a worktree, copy native/godot-cpp from the main checkout and remove "
            "its .git file — see docs/TESTING.md.)"
        )
        print(msg, file=sys.stderr)
        return {
            **after_lock,
            "status": "error",
            "reason": "missing_godot_cpp",
            "exit_code": EXIT_ERROR,
            "rebuilt": False,
            "godot_running": False,
        }

    builder = resolve_builder()
    if builder is None:
        msg = (
            "native_sync: no SCons builder found (tried: scons, uvx --from scons scons, "
            "pipx run scons).\n"
            "  Install uv (`brew install uv`) or SCons (`pip install scons`), then run:\n"
            f"  {FIX_COMMAND}"
        )
        print(msg, file=sys.stderr)
        return {
            **after_lock,
            "status": "error",
            "reason": "no_builder",
            "exit_code": EXIT_NO_BUILDER,
            "rebuilt": False,
            "godot_running": False,
        }

    native_dir = os.path.join(repo_root, "native")
    cmd = [
        *builder,
        "-C",
        native_dir,
        f"-j{jobs}",
        f"platform={plat}",
        f"arch={arch}",
        f"target={target}",
    ]
    child_env: dict[str, str] | None = None
    if plat == "windows":
        mingw_info = resolve_windows_mingw()
        child_env = _prepare_windows_build_env(dict(os.environ), mingw_info)
        if mingw_info is not None:
            mingw_root, use_llvm = mingw_info
            mingw_prefix_arg = mingw_root.replace("\\", "/")
            cmd.extend(
                [
                    "use_mingw=yes",
                    f"use_llvm={'yes' if use_llvm else 'no'}",
                    f"mingw_prefix={mingw_prefix_arg}",
                ]
            )

    run_args: list[str] | str = cmd
    run_executable: str | None = None
    if os.name == "nt" and cmd and cmd[0].lower().endswith((".cmd", ".bat")):
        run_args, run_executable = _build_windows_batch_cmdline(cmd, env=child_env)

    if not quiet:
        display = run_args if isinstance(run_args, str) else " ".join(cmd)
        print(f"native_sync: running {display}", file=log_stream)

    proc_stdout = subprocess.DEVNULL if quiet else (sys.stderr if json_output else None)
    proc_stderr = subprocess.DEVNULL if quiet else None
    try:
        proc = subprocess.run(
            run_args,
            executable=run_executable,
            shell=False,
            cwd=repo_root,
            env=child_env,
            stdout=proc_stdout,
            stderr=proc_stderr,
        )
    except OSError as exc:
        print(f"native_sync: failed to execute builder ({builder[0]}): {exc}", file=sys.stderr)
        return {
            **after_lock,
            "status": "error",
            "reason": "builder_exec_failed",
            "exit_code": EXIT_ERROR,
            "rebuilt": False,
            "godot_running": False,
        }

    if proc.returncode != 0:
        print(
            f"native_sync: build failed (exit {proc.returncode}). "
            "Existing build stamp was not marked fresh.",
            file=sys.stderr,
        )
        return {
            **after_lock,
            "status": "error",
            "reason": "build_failed",
            "exit_code": proc.returncode,
            "rebuilt": False,
            "godot_running": False,
        }

    verified = check_status(repo_root, plat=plat, arch=arch, target=target)
    godot_running = is_godot_running()
    if verified["status"] != "fresh":
        print(
            f"native_sync: build finished but verification reported {verified['status']} "
            f"({verified['reason']}).",
            file=sys.stderr,
        )
        return {
            **verified,
            "exit_code": EXIT_ERROR,
            "rebuilt": True,
            "godot_running": godot_running,
        }

    if not quiet and not json_output:
        print(
            f"native_sync: rebuilt {verified['expected_lib']} "
            f"(sha256={verified['current_sha256'][:12]})"
        )
    if godot_running and not quiet:
        print(
            "native_sync: Note: Godot appears to be running — restart Godot to reload the "
            "updated native library.",
            file=sys.stderr,
        )

    return {**verified, "rebuilt": True, "godot_running": godot_running}


def _git_native_changed(repo_root: str, old_ref: str, new_ref: str) -> bool:
    if not old_ref or not new_ref or old_ref == new_ref or old_ref == ZERO_SHA:
        return False
    try:
        proc = subprocess.run(
            ["git", "-C", repo_root, "diff", "--name-only", old_ref, new_ref, "--", "native/"],
            capture_output=True,
            text=True,
            timeout=5,
        )
        return proc.returncode == 0 and bool(proc.stdout.strip())
    except (OSError, subprocess.SubprocessError):
        return False


def _read_rewrite_pairs(stream: Any = None) -> list[tuple[str, str]]:
    """Read `<old-sha> <new-sha>` lines passed on stdin by git's post-rewrite hook."""
    src = sys.stdin if stream is None else stream
    if src is None:
        return []
    try:
        if hasattr(src, "isatty") and src.isatty():
            return []
        raw = src.read()
    except OSError:
        return []
    pairs: list[tuple[str, str]] = []
    for line in raw.splitlines():
        parts = line.split()
        if len(parts) >= 2:
            pairs.append((parts[0], parts[1]))
    return pairs


def run_hook(hook_name: str, hook_args: list[str], repo_root: str) -> int:
    """Entry point invoked by chained git hooks (post-checkout, post-merge, post-rewrite)."""
    if _skip_requested():
        return 0

    native_changed = False
    if hook_name == "post-checkout":
        prev_head = hook_args[0] if len(hook_args) > 0 else ""
        new_head = hook_args[1] if len(hook_args) > 1 else ""
        branch_flag = hook_args[2] if len(hook_args) > 2 else "1"
        if branch_flag == "0":
            return 0
        native_changed = _git_native_changed(repo_root, prev_head, new_head)
    elif hook_name == "post-merge":
        native_changed = _git_native_changed(repo_root, "ORIG_HEAD", "HEAD")
    elif hook_name == "post-rewrite":
        pairs = _read_rewrite_pairs()
        if pairs:
            native_changed = any(
                _git_native_changed(repo_root, old_sha, new_sha) for old_sha, new_sha in pairs
            )
        elif hook_args[:1] == ["rebase"]:
            native_changed = _git_native_changed(repo_root, "ORIG_HEAD", "HEAD")

    native_bin_dir = os.path.join(repo_root, "native", "bin")
    gdext_file = os.path.join(repo_root, GDEXT_REL_PATH)
    has_native_artifacts = os.path.isdir(native_bin_dir) or os.path.isfile(gdext_file)

    if not native_changed and not has_native_artifacts:
        return 0

    status = check_status(repo_root)
    if status["status"] == "fresh":
        return 0
    if status["status"] == "missing" and not native_changed:
        return 0

    mode = os.environ.get("TT_NATIVE_HOOK_MODE", "auto").strip().lower()
    if mode == "warn":
        print(
            f"[native-sync] WARNING: native library is {status['status']} ({status['reason']}). "
            f"Run: {FIX_COMMAND}",
            file=sys.stderr,
        )
        return 0

    print(
        f"[native-sync] {hook_name}: native library is {status['status']} ({status['reason']}) "
        "— rebuilding...",
        file=sys.stderr,
    )
    result = run_build(repo_root=repo_root)
    if result.get("exit_code", 1) != 0:
        print(
            f"[native-sync] WARNING: auto-rebuild failed (non-fatal to git). "
            f"Run manually: {FIX_COMMAND}",
            file=sys.stderr,
        )
    return 0


def _print_check_human(result: dict[str, Any], quiet: bool) -> None:
    if quiet:
        return
    status = result["status"]
    if status == "fresh":
        print(
            f"native_sync: fresh ({result['expected_lib']}, "
            f"sha256={result['current_sha256'][:12]})"
        )
    elif status == "missing":
        print(
            f"native_sync: missing ({result['reason']}: {result['expected_lib']}). "
            f"Build with: {result['fix_command']}",
            file=sys.stderr,
        )
    else:
        built = result["built_sha256"][:12] if result["built_sha256"] else "none"
        curr = result["current_sha256"][:12]
        print(
            f"native_sync: STALE ({result['reason']}: built={built}, source={curr}). "
            f"Rebuild with: {result['fix_command']}",
            file=sys.stderr,
        )


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Check and sync tt-sim's native GDExtension library against native/ sources."
    )
    mode_group = parser.add_mutually_exclusive_group()
    mode_group.add_argument(
        "--check", action="store_true", help="Check whether native/bin library matches sources."
    )
    mode_group.add_argument(
        "--build", action="store_true", help="Build or rebuild native/ when missing or stale."
    )
    mode_group.add_argument(
        "--auto",
        action="store_true",
        help="Auto-sync native/ (skips if fresh or TT_SKIP_NATIVE_SYNC=1).",
    )
    mode_group.add_argument(
        "--hook",
        choices=("post-checkout", "post-merge", "post-rewrite"),
        help="Internal entry point invoked by chained git hooks.",
    )
    parser.add_argument("--force", action="store_true", help="Rebuild even when already fresh.")
    parser.add_argument("--json", action="store_true", dest="json_output", help="Emit JSON output.")
    parser.add_argument("-q", "--quiet", action="store_true", help="Suppress informational output.")
    parser.add_argument("--repo-root", default=default_repo_root(), help="Repository root directory.")
    parser.add_argument("--platform", default=None, help="Target platform (macos, linux, windows).")
    parser.add_argument("--arch", default=None, help="Target CPU arch (arm64, x86_64, universal).")
    parser.add_argument(
        "--target",
        default="template_debug",
        choices=("template_debug", "template_release"),
        help="SCons build target (default: template_debug).",
    )
    parser.add_argument("-j", "--jobs", type=int, default=None, help="Parallel SCons jobs.")
    parser.add_argument("hook_args", nargs="*", help=argparse.SUPPRESS)

    args = parser.parse_args(argv)
    repo_root = os.path.abspath(args.repo_root)

    if args.hook:
        return run_hook(args.hook, args.hook_args, repo_root)

    if args.build or args.auto:
        result = run_build(
            repo_root=repo_root,
            plat=args.platform,
            arch=args.arch,
            target=args.target,
            jobs=args.jobs,
            force=args.force,
            quiet=args.quiet,
            json_output=args.json_output,
        )
        if args.json_output:
            print(json.dumps(result, sort_keys=True))
        return int(result.get("exit_code", EXIT_ERROR))

    # Default to --check when no mode is given.
    result = check_status(
        repo_root=repo_root,
        plat=args.platform,
        arch=args.arch,
        target=args.target,
    )
    if args.json_output:
        print(json.dumps(result, sort_keys=True))
    else:
        _print_check_human(result, args.quiet)
    return int(result["exit_code"])


if __name__ == "__main__":
    sys.exit(main())
