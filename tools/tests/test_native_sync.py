"""Unit and integration tests for tools/native_sync.py and tools/hooks/install.py."""

from __future__ import annotations

import contextlib
import io
import json
import os
from pathlib import Path
import shlex
import subprocess
import sys
import tempfile
import time
import unittest
from unittest import mock

TOOLS_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
HOOKS_DIR = os.path.join(TOOLS_DIR, "hooks")
if TOOLS_DIR not in sys.path:
    sys.path.insert(0, TOOLS_DIR)
if HOOKS_DIR not in sys.path:
    sys.path.insert(0, HOOKS_DIR)

import install as hooks_install  # noqa: E402
import native_sync  # noqa: E402


def _make_fake_native_tree(root: str, crlf: bool = False) -> None:
    nl = "\r\n" if crlf else "\n"
    os.makedirs(os.path.join(root, "native", "src", "kinds"), exist_ok=True)
    os.makedirs(os.path.join(root, "native", "core"), exist_ok=True)
    os.makedirs(os.path.join(root, "native", "thirdparty"), exist_ok=True)
    os.makedirs(os.path.join(root, "native", "godot-cpp"), exist_ok=True)

    files = {
        "native/SConstruct": f"# sconstruct{nl}env = None{nl}",
        "native/build_profile.json": f'{{"enabled_classes": ["Object"]}}{nl}',
        "native/src/register_types.cpp": f"// reg{nl}int x = 1;{nl}",
        "native/src/kinds/terra_kind_hill.cpp": f"// hill{nl}int h = 2;{nl}",
        "native/core/fire_core.cpp": f"// fire{nl}int f = 3;{nl}",
        "native/core/fire_core.h": f"#pragma once{nl}",
        "native/thirdparty/FastNoiseLite.h": f"#pragma once{nl}",
        "native/godot-cpp/SConstruct": f"# godot-cpp{nl}",
    }
    for rel, text in files.items():
        full = os.path.join(root, *rel.split("/"))
        with open(full, "wb") as handle:
            handle.write(text.encode("utf-8"))


def _write_fake_artifacts(
    root: str,
    plat: str = "macos",
    arch: str = "arm64",
    target: str = "template_debug",
    write_stamp: bool = True,
    write_gdext: bool = True,
    write_bin: bool = True,
) -> str:
    lib_name = native_sync.expected_lib_name(plat, arch, target)
    bin_dir = os.path.join(root, "native", "bin")
    os.makedirs(bin_dir, exist_ok=True)
    if write_bin:
        with open(os.path.join(bin_dir, lib_name), "wb") as handle:
            handle.write(b"fake-binary")
    if write_gdext:
        with open(os.path.join(root, "native", "tt_scatter.gdextension"), "w", encoding="utf-8") as handle:
            handle.write("[configuration]\n")
    if write_stamp:
        native_sync.write_build_stamp(root, plat=plat, arch=arch, target=target, lib_name=lib_name)
    return lib_name


def _init_git_repo(path: str, env: dict[str, str] | None = None) -> None:
    run_env = dict(os.environ)
    if env:
        run_env.update(env)
    subprocess.run(["git", "init", "-q", path], check=True, env=run_env)
    subprocess.run(
        ["git", "-C", path, "config", "user.email", "test@example.com"],
        check=True,
        env=run_env,
    )
    subprocess.run(
        ["git", "-C", path, "config", "user.name", "Test User"],
        check=True,
        env=run_env,
    )


class TestSourceHashAndCheck(unittest.TestCase):
    def test_hash_is_deterministic_and_normalizes_crlf(self) -> None:
        with tempfile.TemporaryDirectory() as lf_dir, tempfile.TemporaryDirectory() as crlf_dir:
            _make_fake_native_tree(lf_dir, crlf=False)
            _make_fake_native_tree(crlf_dir, crlf=True)

            h1 = native_sync.compute_source_hash(lf_dir)
            h2 = native_sync.compute_source_hash(lf_dir)
            h_crlf = native_sync.compute_source_hash(crlf_dir)

            self.assertEqual(len(h1), 64)
            self.assertEqual(h1, h2)
            self.assertEqual(h1, h_crlf)

    def test_hash_changes_on_source_or_godot_cpp_mutation_and_ignores_unrelated_files(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            _make_fake_native_tree(tmp)
            base = native_sync.compute_source_hash(tmp)

            # Unrelated non-source file must not perturb the hash.
            with open(os.path.join(tmp, "native", "src", "notes.txt"), "w", encoding="utf-8") as f:
                f.write("ignore me\n")
            self.assertEqual(native_sync.compute_source_hash(tmp), base)

            # Editing a nested C++ source must change the hash.
            hill = os.path.join(tmp, "native", "src", "kinds", "terra_kind_hill.cpp")
            with open(hill, "a", encoding="utf-8") as f:
                f.write("// changed\n")
            after_cpp = native_sync.compute_source_hash(tmp)
            self.assertNotEqual(after_cpp, base)

            # Changing godot-cpp HEAD SHA must change the hash.
            sub_git = os.path.join(tmp, "native", "godot-cpp", ".git")
            os.makedirs(sub_git, exist_ok=True)
            with open(os.path.join(sub_git, "HEAD"), "w", encoding="utf-8") as f:
                f.write("a" * 40 + "\n")
            after_sub1 = native_sync.compute_source_hash(tmp)
            self.assertNotEqual(after_sub1, after_cpp)

            with open(os.path.join(sub_git, "HEAD"), "w", encoding="utf-8") as f:
                f.write("b" * 40 + "\n")
            after_sub2 = native_sync.compute_source_hash(tmp)
            self.assertNotEqual(after_sub2, after_sub1)

    def test_check_exit_codes_missing_stale_fresh_and_multi_target(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            _make_fake_native_tree(tmp)

            # Nothing built -> missing (exit 2).
            res = native_sync.check_status(tmp, plat="macos", arch="arm64")
            self.assertEqual(res["status"], "missing")
            self.assertEqual(res["reason"], "no_binary")
            self.assertEqual(res["exit_code"], native_sync.EXIT_MISSING)

            # Binary without gdextension -> missing (exit 2).
            _write_fake_artifacts(tmp, write_stamp=False, write_gdext=False, write_bin=True)
            res = native_sync.check_status(tmp, plat="macos", arch="arm64")
            self.assertEqual(res["status"], "missing")
            self.assertEqual(res["reason"], "no_gdextension")
            self.assertEqual(res["exit_code"], native_sync.EXIT_MISSING)

            # Binary + gdextension without stamp -> stale (exit 3).
            _write_fake_artifacts(tmp, write_stamp=False, write_gdext=True, write_bin=True)
            res = native_sync.check_status(tmp, plat="macos", arch="arm64")
            self.assertEqual(res["status"], "stale")
            self.assertEqual(res["reason"], "missing_stamp")
            self.assertEqual(res["exit_code"], native_sync.EXIT_STALE)

            # Corrupt stamp -> stale (exit 3).
            with open(native_sync.stamp_path_for(tmp), "w", encoding="utf-8") as handle:
                handle.write("{not valid json")
            res = native_sync.check_status(tmp, plat="macos", arch="arm64")
            self.assertEqual(res["status"], "stale")
            self.assertEqual(res["reason"], "invalid_stamp")
            self.assertEqual(res["exit_code"], native_sync.EXIT_STALE)

            # Valid stamp -> fresh (exit 0).
            _write_fake_artifacts(tmp, target="template_debug")
            res = native_sync.check_status(tmp, plat="macos", arch="arm64", target="template_debug")
            self.assertEqual(res["status"], "fresh")
            self.assertEqual(res["exit_code"], native_sync.EXIT_FRESH)

            # Mutate source -> debug becomes stale; build only release -> debug stays stale!
            with open(os.path.join(tmp, "native", "core", "fire_core.cpp"), "a", encoding="utf-8") as f:
                f.write("// v2\n")
            _write_fake_artifacts(tmp, target="template_release")
            rel_res = native_sync.check_status(tmp, plat="macos", arch="arm64", target="template_release")
            dbg_res = native_sync.check_status(tmp, plat="macos", arch="arm64", target="template_debug")
            self.assertEqual(rel_res["status"], "fresh")
            self.assertEqual(dbg_res["status"], "stale")
            self.assertEqual(dbg_res["reason"], "hash_mismatch")

    def test_cli_check_json_output(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            _make_fake_native_tree(tmp)
            _write_fake_artifacts(tmp, plat="linux", arch="x86_64")
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                code = native_sync.main(
                    ["--check", "--json", "--repo-root", tmp, "--platform", "linux", "--arch", "x86_64"]
                )
            self.assertEqual(code, 0)
            parsed = json.loads(buf.getvalue())
            self.assertEqual(parsed["status"], "fresh")
            self.assertEqual(
                parsed["expected_lib"], "native/bin/libttscatter.linux.template_debug.x86_64.so"
            )

    def test_check_validates_arch_and_lib_name_including_macos_universal(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            _make_fake_native_tree(tmp)
            _write_fake_artifacts(tmp, plat="macos", arch="arm64")

            # arm64 stamp matches arm64, but mismatches x86_64 and universal.
            self.assertEqual(
                native_sync.check_status(tmp, plat="macos", arch="arm64")["status"], "fresh"
            )
            for other_arch in ("x86_64", "universal"):
                res = native_sync.check_status(tmp, plat="macos", arch=other_arch)
                self.assertEqual(res["status"], "stale", other_arch)
                self.assertEqual(res["reason"], "arch_mismatch", other_arch)
                self.assertEqual(res["exit_code"], native_sync.EXIT_STALE, other_arch)

            # macOS universal stamp satisfies arm64, x86_64, and universal.
            _write_fake_artifacts(tmp, plat="macos", arch="universal")
            for req_arch in ("arm64", "x86_64", "universal"):
                res = native_sync.check_status(tmp, plat="macos", arch=req_arch)
                self.assertEqual(res["status"], "fresh", req_arch)
                self.assertEqual(res["exit_code"], native_sync.EXIT_FRESH, req_arch)

            # Stamped lib_name mismatch marks build stale.
            stamp = native_sync.read_build_stamp(tmp)
            assert stamp is not None
            stamp["lib_name"] = "libttscatter.macos.wrong.dylib"
            stamp["targets"]["template_debug"]["lib_name"] = "libttscatter.macos.wrong.dylib"
            with open(native_sync.stamp_path_for(tmp), "w", encoding="utf-8") as handle:
                json.dump(stamp, handle)
            bad_lib = native_sync.check_status(tmp, plat="macos", arch="arm64")
            self.assertEqual(bad_lib["status"], "stale")
            self.assertEqual(bad_lib["reason"], "arch_mismatch")
            self.assertEqual(bad_lib["exit_code"], native_sync.EXIT_STALE)


class TestBuildAndLockfile(unittest.TestCase):
    def test_skip_env_bypasses_build(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            _make_fake_native_tree(tmp)
            with mock.patch.dict(os.environ, {"TT_SKIP_NATIVE_SYNC": "1"}):
                with mock.patch.object(native_sync, "resolve_builder") as mock_builder:
                    code = native_sync.main(["--build", "--quiet", "--repo-root", tmp])
                    self.assertEqual(code, 0)
                    mock_builder.assert_not_called()

    def test_builder_fallback_order(self) -> None:
        with mock.patch.dict(os.environ, {"TT_SCONS_CMD": ""}):
            with mock.patch.object(native_sync.shutil, "which", side_effect=lambda x: "/bin/scons" if x == "scons" else None):
                self.assertEqual(native_sync.resolve_builder(), ["/bin/scons"])
            with mock.patch.object(native_sync.shutil, "which", side_effect=lambda x: "/bin/uvx" if x == "uvx" else None):
                self.assertEqual(native_sync.resolve_builder(), ["/bin/uvx", "--from", "scons", "scons"])
            with mock.patch.object(native_sync.shutil, "which", side_effect=lambda x: "/bin/pipx" if x == "pipx" else None):
                self.assertEqual(native_sync.resolve_builder(), ["/bin/pipx", "run", "scons"])
            with mock.patch.object(native_sync.shutil, "which", return_value=None):
                self.assertIsNone(native_sync.resolve_builder())

    def test_parse_command_override_windows_backslashes_and_spaces(self) -> None:
        win_cmd = r'"C:\Program Files\Python 312\python.exe" "C:\Users\My Name\fake scons.py" --flag'
        self.assertEqual(
            native_sync.parse_command_override(win_cmd, posix=False),
            [
                r"C:\Program Files\Python 312\python.exe",
                r"C:\Users\My Name\fake scons.py",
                "--flag",
            ],
        )
        win_unquoted = r"C:\Python312\python.exe C:\work\tools\fake_scons.py"
        self.assertEqual(
            native_sync.parse_command_override(win_unquoted, posix=False),
            [r"C:\Python312\python.exe", r"C:\work\tools\fake_scons.py"],
        )
        posix_cmd = '"/opt/my python/bin/python3" "/tmp/my dir/fake_scons.py"'
        self.assertEqual(
            native_sync.parse_command_override(posix_cmd, posix=True),
            ["/opt/my python/bin/python3", "/tmp/my dir/fake_scons.py"],
        )

    def test_run_build_returns_structured_lock_error_on_timeout_and_oserror(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            _make_fake_native_tree(tmp)
            for exc in (TimeoutError("lock busy"), PermissionError("read-only dir")):
                with mock.patch.object(native_sync.BuildLock, "acquire", side_effect=exc):
                    out = io.StringIO()
                    err = io.StringIO()
                    with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
                        code = native_sync.main(["--build", "--json", "--repo-root", tmp])
                self.assertEqual(code, native_sync.EXIT_ERROR)
                parsed = json.loads(out.getvalue())
                self.assertEqual(parsed["status"], "error")
                self.assertEqual(parsed["reason"], "lock_error")
                self.assertIn(str(exc), parsed["error"])

    def test_failed_build_never_corrupts_or_refreshes_stamp(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            _make_fake_native_tree(tmp)
            _write_fake_artifacts(tmp, plat="macos", arch="arm64")
            old_stamp = native_sync.read_build_stamp(tmp)
            # Make sources stale.
            with open(os.path.join(tmp, "native", "src", "register_types.cpp"), "a", encoding="utf-8") as f:
                f.write("// dirty\n")

            fake_fail = subprocess.CompletedProcess(args=["scons"], returncode=2)
            with mock.patch.object(native_sync, "resolve_builder", return_value=["scons"]):
                with mock.patch.object(native_sync.subprocess, "run", return_value=fake_fail):
                    err = io.StringIO()
                    with contextlib.redirect_stderr(err):
                        res = native_sync.run_build(tmp, plat="macos", arch="arm64")
            self.assertEqual(res["exit_code"], 2)
            self.assertEqual(native_sync.read_build_stamp(tmp), old_stamp)
            self.assertFalse(os.path.exists(os.path.join(tmp, native_sync.LOCK_REL_PATH)))

    def test_successful_build_warns_when_godot_is_running_and_cleans_lock(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            _make_fake_native_tree(tmp)
            orig_run = subprocess.run

            def fake_run(cmd, *args, **kwargs):
                if cmd and cmd[0] == "uvx":
                    _write_fake_artifacts(tmp, plat="macos", arch="arm64")
                    return subprocess.CompletedProcess(args=cmd, returncode=0)
                return orig_run(cmd, *args, **kwargs)

            with mock.patch.object(native_sync, "resolve_builder", return_value=["uvx", "--from", "scons", "scons"]):
                with mock.patch.object(native_sync.subprocess, "run", side_effect=fake_run):
                    with mock.patch.object(native_sync, "is_godot_running", return_value=True):
                        err = io.StringIO()
                        out = io.StringIO()
                        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
                            res = native_sync.run_build(tmp, plat="macos", arch="arm64")
            self.assertEqual(res["exit_code"], 0)
            self.assertTrue(res["rebuilt"])
            self.assertTrue(res["godot_running"])
            self.assertIn("restart Godot", err.getvalue())
            self.assertFalse(os.path.exists(os.path.join(tmp, native_sync.LOCK_REL_PATH)))

    def test_lockfile_recovers_dead_pid_and_blocks_live_holder(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            lock_path = os.path.join(tmp, native_sync.LOCK_REL_PATH)
            os.makedirs(os.path.dirname(lock_path), exist_ok=True)
            # Dead PID lock should be recovered automatically.
            with open(lock_path, "w", encoding="utf-8") as handle:
                json.dump({"pid": 99999999, "token": "dead", "started_at": time.time()}, handle)

            with native_sync.BuildLock(tmp, timeout_s=1.0, poll_s=0.05) as lock:
                self.assertTrue(os.path.isfile(lock_path))
                # A second contender while live must time out without removing the active lock.
                contender = native_sync.BuildLock(tmp, timeout_s=0.15, poll_s=0.05)
                with self.assertRaises(TimeoutError):
                    contender.acquire()
                self.assertTrue(os.path.isfile(lock_path))
                with open(lock_path, "r", encoding="utf-8") as handle:
                    self.assertEqual(json.load(handle)["token"], lock.token)

            self.assertFalse(os.path.exists(lock_path))


def _make_fake_mingw_root(root: str, compilers: tuple[str, ...]) -> str:
    bin_dir = os.path.join(root, "bin")
    os.makedirs(bin_dir, exist_ok=True)
    for name in compilers:
        with open(os.path.join(bin_dir, name), "wb") as handle:
            handle.write(b"MZ-fake")
    return root


class TestWindowsShimAndMinGW(unittest.TestCase):
    def test_windows_resolve_builder_preserves_full_paths_and_resolves_tt_scons_cmd_shim(self) -> None:
        with mock.patch.object(native_sync.os, "name", "nt"):
            with mock.patch.dict(os.environ, {"TT_SCONS_CMD": ""}):
                scons_cmd = r"C:\Users\hshore\scoop\shims\scons.cmd"
                with mock.patch.object(
                    native_sync.shutil,
                    "which",
                    side_effect=lambda x: scons_cmd if x == "scons" else None,
                ):
                    self.assertEqual(native_sync.resolve_builder(), [scons_cmd])

                uvx_cmd = r"C:\Users\hshore\scoop\shims\uvx.CMD"
                with mock.patch.object(
                    native_sync.shutil,
                    "which",
                    side_effect=lambda x: uvx_cmd if x == "uvx" else None,
                ):
                    self.assertEqual(
                        native_sync.resolve_builder(),
                        [uvx_cmd, "--from", "scons", "scons"],
                    )

                pipx_bat = r"C:\tools\pipx.bat"
                with mock.patch.object(
                    native_sync.shutil,
                    "which",
                    side_effect=lambda x: pipx_bat if x == "pipx" else None,
                ):
                    self.assertEqual(
                        native_sync.resolve_builder(),
                        [pipx_bat, "run", "scons"],
                    )

                scons_exe = r"C:\Python312\Scripts\scons.exe"
                with mock.patch.object(
                    native_sync.shutil,
                    "which",
                    side_effect=lambda x: scons_exe if x == "scons" else None,
                ):
                    self.assertEqual(native_sync.resolve_builder(), [scons_exe])

            shim = r"C:\Users\hshore\scoop\shims\scons.cmd"
            with mock.patch.dict(os.environ, {"TT_SCONS_CMD": f'"{shim}" --verbose'}):
                self.assertEqual(native_sync.resolve_builder(), [shim, "--verbose"])

            with mock.patch.dict(os.environ, {"TT_SCONS_CMD": "scons --quiet"}):
                with mock.patch.object(
                    native_sync.shutil,
                    "which",
                    side_effect=lambda x: shim if x == "scons" else None,
                ):
                    self.assertEqual(native_sync.resolve_builder(), [shim, "--quiet"])

            with mock.patch.dict(
                os.environ,
                {"TT_SCONS_CMD": r'"C:\Python312\python.exe" "C:\tools\fake scons.py"'},
            ):
                self.assertEqual(
                    native_sync.resolve_builder(),
                    [r"C:\Python312\python.exe", r"C:\tools\fake scons.py"],
                )

    def test_build_windows_batch_cmdline_quotes_spaces_and_metacharacters_under_d_s_c(self) -> None:
        comspec = r"C:\Windows\System32\cmd.exe"
        spaced_cmd = [
            r"C:\Users\Jane Doe\scoop\shims\scons.cmd",
            "-C",
            r"C:\My Projects\tt sim\native",
            "-j8",
            "platform=windows",
            "use_mingw=yes",
            "use_llvm=yes",
            "mingw_prefix=C:/Program Files (x86)/llvm-mingw",
        ]
        cmdline, executable = native_sync._build_windows_batch_cmdline(
            spaced_cmd, env={"ComSpec": comspec}
        )
        self.assertEqual(executable, comspec)
        expected_inner = (
            r'"C:\Users\Jane Doe\scoop\shims\scons.cmd" '
            r'-C "C:\My Projects\tt sim\native" '
            r"-j8 platform=windows use_mingw=yes use_llvm=yes "
            r'"mingw_prefix=C:/Program Files (x86)/llvm-mingw"'
        )
        self.assertEqual(cmdline, f'"{comspec}" /d /s /c "{expected_inner}"')

        # Fallback when ComSpec is absent uses bare "cmd.exe" with executable=None.
        fallback_line, fallback_exe = native_sync._build_windows_batch_cmdline(
            [r"C:\Program Files (x86)\Scoop\scons.bat", "a&b", "x;y", "p^q"],
            env={},
        )
        self.assertIsNone(fallback_exe)
        self.assertEqual(
            fallback_line,
            r'"cmd.exe" /d /s /c ""C:\Program Files (x86)\Scoop\scons.bat" "a&b" "x;y" "p^q""',
        )

    def test_windows_build_exe_builder_passes_argv_list_without_cmd_exe(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            _make_fake_native_tree(tmp)
            captured: dict[str, object] = {}
            scons_exe = r"C:\Python312\Scripts\scons.exe"
            orig_run = subprocess.run

            def fake_run(cmd, *args, **kwargs):
                if isinstance(cmd, list) and cmd and cmd[0] == scons_exe:
                    captured["cmd"] = list(cmd)
                    captured["executable"] = kwargs.get("executable")
                    captured["shell"] = kwargs.get("shell")
                    _write_fake_artifacts(tmp, plat="windows", arch="x86_64")
                    return subprocess.CompletedProcess(args=cmd, returncode=0)
                return orig_run(cmd, *args, **kwargs)

            with mock.patch.object(native_sync.os, "name", "nt"):
                with mock.patch.dict(
                    os.environ,
                    {"TT_SCONS_CMD": "", "TT_MINGW_PREFIX": "", "MINGW_PREFIX": "/mingw64"},
                    clear=False,
                ):
                    with mock.patch.object(native_sync, "resolve_builder", return_value=[scons_exe]):
                        with mock.patch.object(native_sync, "resolve_windows_mingw", return_value=None):
                            with mock.patch.object(native_sync.subprocess, "run", side_effect=fake_run):
                                with mock.patch.object(native_sync, "is_godot_running", return_value=False):
                                    res = native_sync.run_build(
                                        tmp, plat="windows", arch="x86_64", quiet=True
                                    )

            self.assertEqual(res["exit_code"], 0)
            self.assertIsInstance(captured["cmd"], list)
            self.assertEqual(captured["cmd"][0], scons_exe)
            self.assertIsNone(captured["executable"])
            self.assertFalse(captured["shell"])

    def test_is_valid_mingw_prefix_rejects_posix_msys_and_classifies_compilers(self) -> None:
        for bogus in ("", "   ", "/mingw64", "/mingw64/", "/ucrt64", "/clang64", "/usr"):
            self.assertFalse(native_sync._is_valid_mingw_prefix(bogus), bogus)

        with tempfile.TemporaryDirectory() as tmp:
            empty_root = os.path.join(tmp, "empty")
            os.makedirs(os.path.join(empty_root, "bin"), exist_ok=True)
            self.assertFalse(native_sync._is_valid_mingw_prefix(empty_root))

            llvm_root = _make_fake_mingw_root(
                os.path.join(tmp, "llvm"),
                ("x86_64-w64-mingw32-clang++.exe", "x86_64-w64-mingw32-g++.exe"),
            )
            self.assertTrue(native_sync._is_valid_mingw_prefix(llvm_root))
            self.assertEqual(native_sync._inspect_mingw_prefix(llvm_root), (True, True))

            # Bare clang++.exe alone (e.g. standalone MSVC LLVM) is NOT a MinGW toolchain.
            clang_only_root = _make_fake_mingw_root(
                os.path.join(tmp, "clang_only"),
                ("clang++.exe",),
            )
            self.assertFalse(native_sync._is_valid_mingw_prefix(clang_only_root))
            self.assertEqual(native_sync._inspect_mingw_prefix(clang_only_root), (False, False))

            # Bare clang++.exe + MinGW g++.exe (e.g. MSYS2 GCC + clang) must use GCC (use_llvm=False).
            msys_gcc_plus_clang = _make_fake_mingw_root(
                os.path.join(tmp, "msys_gcc_clang"),
                ("clang++.exe", "x86_64-w64-mingw32-g++.exe"),
            )
            self.assertTrue(native_sync._is_valid_mingw_prefix(msys_gcc_plus_clang))
            self.assertEqual(native_sync._inspect_mingw_prefix(msys_gcc_plus_clang), (True, False))

            gcc_root = _make_fake_mingw_root(
                os.path.join(tmp, "gcc"),
                ("x86_64-w64-mingw32-g++.exe",),
            )
            self.assertTrue(native_sync._is_valid_mingw_prefix(gcc_root))
            self.assertEqual(native_sync._inspect_mingw_prefix(gcc_root), (True, False))

    def test_windows_build_scrubs_git_bash_mingw_prefix_when_no_mingw_installed(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            _make_fake_native_tree(tmp)
            captured: dict[str, object] = {}
            scons_shim = r"C:\Users\hshore\scoop\shims\scons.cmd"
            comspec = r"C:\Windows\System32\cmd.exe"
            orig_run = subprocess.run

            def fake_run(cmd, *args, **kwargs):
                if isinstance(cmd, str):
                    captured["cmd"] = cmd
                    captured["executable"] = kwargs.get("executable")
                    captured["shell"] = kwargs.get("shell")
                    captured["env"] = dict(kwargs.get("env") or {})
                    _write_fake_artifacts(tmp, plat="windows", arch="x86_64")
                    return subprocess.CompletedProcess(args=cmd, returncode=0)
                return orig_run(cmd, *args, **kwargs)

            env_patch = {
                "ComSpec": comspec,
                "TT_SCONS_CMD": "",
                "TT_MINGW_PREFIX": "",
                "MINGW_PREFIX": "/mingw64",
                "PATH": r"C:\Windows\System32",
            }
            with mock.patch.object(native_sync.os, "name", "nt"):
                with mock.patch.dict(os.environ, env_patch, clear=False):
                    with mock.patch.object(
                        native_sync.shutil,
                        "which",
                        side_effect=lambda x: scons_shim if x == "scons" else None,
                    ):
                        with mock.patch.object(
                            native_sync, "_common_windows_mingw_dirs", return_value=[]
                        ):
                            with mock.patch.object(native_sync.subprocess, "run", side_effect=fake_run):
                                with mock.patch.object(native_sync, "is_godot_running", return_value=False):
                                    res = native_sync.run_build(
                                        tmp, plat="windows", arch="x86_64", quiet=True
                                    )

            self.assertEqual(res["exit_code"], 0)
            cmdline = captured["cmd"]
            assert isinstance(cmdline, str)
            self.assertTrue(cmdline.startswith(f'"{comspec}" /d /s /c "'), cmdline)
            self.assertIn(scons_shim, cmdline)
            self.assertEqual(captured["executable"], comspec)
            self.assertFalse(captured["shell"])
            self.assertNotIn("use_mingw=yes", cmdline)
            self.assertNotIn("mingw_prefix=", cmdline)
            child_env = captured["env"]
            assert isinstance(child_env, dict)
            self.assertNotIn("MINGW_PREFIX", child_env)

    def test_windows_build_spaced_paths_and_program_files_x86_mingw_prefix(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = os.path.join(tmp, "my repo dir")
            _make_fake_native_tree(repo)
            llvm_root = _make_fake_mingw_root(
                os.path.join(tmp, "Program Files (x86)", "llvm-mingw"),
                ("x86_64-w64-mingw32-clang++.exe",),
            )
            gcc_root = _make_fake_mingw_root(
                os.path.join(tmp, "Program Files (x86)", "gcc-mingw"),
                ("x86_64-w64-mingw32-g++.exe",),
            )
            spaced_shim = r"C:\Users\Jane Doe\scoop\shims\scons.cmd"
            comspec = r"C:\Windows\System32\cmd.exe"
            orig_run = subprocess.run

            for root, expected_llvm in ((llvm_root, "yes"), (gcc_root, "no")):
                captured: dict[str, object] = {}

                def fake_run(cmd, *args, **kwargs):
                    if isinstance(cmd, str):
                        captured["cmd"] = cmd
                        captured["executable"] = kwargs.get("executable")
                        captured["shell"] = kwargs.get("shell")
                        captured["env"] = dict(kwargs.get("env") or {})
                        _write_fake_artifacts(repo, plat="windows", arch="x86_64")
                        return subprocess.CompletedProcess(args=cmd, returncode=0)
                    return orig_run(cmd, *args, **kwargs)

                env_patch = {
                    "ComSpec": comspec,
                    "TT_SCONS_CMD": "",
                    "TT_MINGW_PREFIX": root,
                    "MINGW_PREFIX": "/mingw64",
                    "PATH": r"C:\Windows\System32",
                }
                with mock.patch.object(native_sync.os, "name", "nt"):
                    with mock.patch.dict(os.environ, env_patch, clear=False):
                        with mock.patch.object(
                            native_sync,
                            "resolve_builder",
                            return_value=[spaced_shim],
                        ):
                            with mock.patch.object(native_sync.subprocess, "run", side_effect=fake_run):
                                with mock.patch.object(native_sync, "is_godot_running", return_value=False):
                                    res = native_sync.run_build(
                                        repo, plat="windows", arch="x86_64", force=True, quiet=True
                                    )

                self.assertEqual(res["exit_code"], 0)
                cmdline = captured["cmd"]
                assert isinstance(cmdline, str)
                self.assertTrue(cmdline.startswith(f'"{comspec}" /d /s /c "'), cmdline)
                self.assertTrue(cmdline.endswith('"'), cmdline)
                self.assertEqual(captured["executable"], comspec)
                self.assertFalse(captured["shell"])
                self.assertIn(f'"{spaced_shim}"', cmdline)
                self.assertIn(f'-C "{os.path.join(repo, "native")}"', cmdline)
                self.assertIn("use_mingw=yes", cmdline)
                self.assertIn(f"use_llvm={expected_llvm}", cmdline)
                expected_prefix_arg = f'"mingw_prefix={root.replace(chr(92), "/")}"'
                self.assertIn(expected_prefix_arg, cmdline)
                child_env = captured["env"]
                assert isinstance(child_env, dict)
                self.assertNotIn("MINGW_PREFIX", child_env)
                expected_bin = os.path.join(root, "bin")
                self.assertTrue(
                    child_env["PATH"].startswith(expected_bin + ";"),
                    child_env["PATH"],
                )

    def test_windows_mingw_discovery_priority_path_and_scoop_roots(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            fake_home = os.path.join(tmp, "home")
            scoop_llvm = _make_fake_mingw_root(
                os.path.join(fake_home, "scoop", "apps", "llvm-mingw", "current"),
                ("x86_64-w64-mingw32-clang++.exe",),
            )
            scoop_shim_dir = os.path.join(fake_home, "scoop", "shims")
            os.makedirs(scoop_shim_dir, exist_ok=True)
            shim_clang = os.path.join(scoop_shim_dir, "x86_64-w64-mingw32-clang++.exe")
            with open(shim_clang, "wb") as handle:
                handle.write(b"MZ-shim")

            # A Scoop shim in scoop/shims/ (parent != bin) is skipped so discovery falls through
            # cleanly to Scoop's llvm-mingw/current.
            with mock.patch.dict(
                os.environ,
                {"TT_MINGW_PREFIX": "", "MINGW_PREFIX": "/mingw64", "SCOOP": ""},
                clear=False,
            ):
                with mock.patch.object(
                    native_sync.shutil,
                    "which",
                    side_effect=lambda tool: shim_clang if tool == "x86_64-w64-mingw32-clang++" else None,
                ):
                    with mock.patch.object(
                        native_sync.os.path,
                        "expanduser",
                        side_effect=lambda p: fake_home if p == "~" else p,
                    ):
                        resolved = native_sync.resolve_windows_mingw()
            self.assertEqual(resolved, (scoop_llvm, True))

            # Scoop's mingw-mstorsjo-llvm-msvcrt takes priority over generic llvm-mingw.
            scoop_msvcrt = _make_fake_mingw_root(
                os.path.join(fake_home, "scoop", "apps", "mingw-mstorsjo-llvm-msvcrt", "current"),
                ("x86_64-w64-mingw32-clang++.exe",),
            )
            with mock.patch.dict(
                os.environ,
                {"TT_MINGW_PREFIX": "", "MINGW_PREFIX": "/mingw64", "SCOOP": ""},
                clear=False,
            ):
                with mock.patch.object(native_sync.shutil, "which", return_value=None):
                    with mock.patch.object(
                        native_sync.os.path,
                        "expanduser",
                        side_effect=lambda p: fake_home if p == "~" else p,
                    ):
                        self.assertEqual(
                            native_sync.resolve_windows_mingw(),
                            (scoop_msvcrt, True),
                        )

            # PATH discovery picks up x86_64-w64-mingw32-clang++ when parent dir is bin.
            path_mingw = _make_fake_mingw_root(
                os.path.join(tmp, "path-mingw"),
                ("x86_64-w64-mingw32-clang++.exe",),
            )
            path_clang = os.path.join(path_mingw, "bin", "x86_64-w64-mingw32-clang++.exe")
            with mock.patch.dict(
                os.environ,
                {"TT_MINGW_PREFIX": "", "MINGW_PREFIX": "/mingw64", "SCOOP": ""},
                clear=False,
            ):
                with mock.patch.object(
                    native_sync.shutil,
                    "which",
                    side_effect=lambda tool: path_clang if tool == "x86_64-w64-mingw32-clang++" else None,
                ):
                    self.assertEqual(
                        native_sync.resolve_windows_mingw(),
                        (path_mingw, True),
                    )


class TestGitHooksInstallAndExecution(unittest.TestCase):
    def test_install_idempotent_preserves_existing_content_check_and_uninstall(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = os.path.join(tmp, "repo")
            global_cfg = os.path.join(tmp, "gitconfig")
            global_hooks = os.path.join(tmp, "global_hooks")
            os.makedirs(global_hooks, exist_ok=True)
            global_hooks_posix = Path(global_hooks).as_posix()
            with open(global_cfg, "w", encoding="utf-8", newline="\n") as handle:
                handle.write(f"[core]\n\thookspath = {global_hooks_posix}\n")

            env = {"GIT_CONFIG_GLOBAL": global_cfg}
            with mock.patch.dict(os.environ, env):
                _init_git_repo(repo, env=env)
                read_global_hp = subprocess.run(
                    ["git", "-C", repo, "config", "--global", "--get", "core.hookspath"],
                    capture_output=True,
                    text=True,
                    env={**os.environ, **env},
                )
                self.assertEqual(read_global_hp.returncode, 0, read_global_hp.stderr)
                self.assertEqual(read_global_hp.stdout.strip(), global_hooks_posix)

                # Create an existing custom post-checkout hook.
                local_hooks = os.path.join(repo, ".git", "hooks")
                custom_pc = os.path.join(local_hooks, "post-checkout")
                custom_body = "#!/usr/bin/env bash\nset -eu\necho 'custom user hook'\n"
                with open(custom_pc, "w", encoding="utf-8", newline="\n") as handle:
                    handle.write(custom_body)
                os.chmod(custom_pc, 0o755)

                # Check fails before install.
                self.assertEqual(hooks_install.main(["--check", "--quiet", "--repo-root", repo]), 1)

                # Install writes into .git/hooks, NOT global_hooks, and leaves core.hookspath untouched.
                self.assertEqual(hooks_install.main(["--quiet", "--repo-root", repo]), 0)
                self.assertEqual(os.listdir(global_hooks), [])
                local_hp = subprocess.run(
                    ["git", "-C", repo, "config", "--local", "--get", "core.hookspath"],
                    capture_output=True,
                    text=True,
                    env={**os.environ, **env},
                )
                self.assertNotEqual(local_hp.returncode, 0, "must not set local core.hookspath")

                self.assertEqual(hooks_install.main(["--check", "--quiet", "--repo-root", repo]), 0)

                with open(custom_pc, "r", encoding="utf-8") as handle:
                    after_first = handle.read()
                self.assertIn("echo 'custom user hook'", after_first)
                self.assertIn(hooks_install.BLOCK_START, after_first)
                self.assertIn(hooks_install.BLOCK_END, after_first)

                # Idempotency: second install produces identical bytes.
                self.assertEqual(hooks_install.main(["--quiet", "--repo-root", repo]), 0)
                with open(custom_pc, "r", encoding="utf-8") as handle:
                    after_second = handle.read()
                self.assertEqual(after_first, after_second)

                # Uninstall removes generated-only hooks and restores custom post-checkout cleanly.
                self.assertEqual(hooks_install.main(["--uninstall", "--quiet", "--repo-root", repo]), 0)
                self.assertEqual(hooks_install.main(["--check", "--quiet", "--repo-root", repo]), 1)
                self.assertFalse(os.path.exists(os.path.join(local_hooks, "post-merge")))
                self.assertFalse(os.path.exists(os.path.join(local_hooks, "post-rewrite")))
                self.assertTrue(os.path.isfile(custom_pc))
                with open(custom_pc, "r", encoding="utf-8") as handle:
                    restored = handle.read()
                self.assertEqual(restored, custom_body)

    def test_install_resolves_common_hooks_dir_from_worktree(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = os.path.join(tmp, "repo")
            wt = os.path.join(tmp, "wt")
            env = {"GIT_CONFIG_GLOBAL": os.devnull}
            with mock.patch.dict(os.environ, env):
                _init_git_repo(repo, env=env)
                with open(os.path.join(repo, "README.md"), "w", encoding="utf-8") as handle:
                    handle.write("hello\n")
                subprocess.run(["git", "-C", repo, "add", "README.md"], check=True, env={**os.environ, **env})
                subprocess.run(["git", "-C", repo, "commit", "-qm", "init"], check=True, env={**os.environ, **env})
                subprocess.run(["git", "-C", repo, "worktree", "add", "-q", wt, "-b", "wt-branch"], check=True, env={**os.environ, **env})

                resolved = hooks_install.resolve_hooks_dir(wt)
                self.assertEqual(os.path.realpath(resolved), os.path.realpath(os.path.join(repo, ".git", "hooks")))
                # Add a pre-commit hook script in the worktree and install from the worktree:
                # must write a portable wrapper instead of a worktree-pointing symlink.
                os.makedirs(os.path.join(wt, "tools", "hooks"), exist_ok=True)
                with open(os.path.join(wt, "tools", "hooks", "pre-commit"), "w", encoding="utf-8") as handle:
                    handle.write("#!/usr/bin/env python3\n")
                self.assertEqual(hooks_install.main(["--quiet", "--repo-root", wt]), 0)
                self.assertEqual(hooks_install.main(["--check", "--quiet", "--repo-root", wt]), 0)
                pre_commit = os.path.join(repo, ".git", "hooks", "pre-commit")
                self.assertTrue(os.path.isfile(pre_commit))
                self.assertFalse(os.path.islink(pre_commit), "must not create a worktree symlink")
                with open(pre_commit, "r", encoding="utf-8") as handle:
                    pc_text = handle.read()
                self.assertIn("git rev-parse --show-toplevel", pc_text)
                self.assertIn(hooks_install.PRE_COMMIT_START, pc_text)
                # Removing the worktree leaves <main>/.git/hooks/pre-commit intact and non-dangling.
                subprocess.run(
                    ["git", "-C", repo, "worktree", "remove", "--force", wt],
                    check=True,
                    env={**os.environ, **env},
                )
                self.assertTrue(os.path.isfile(pre_commit))

    def test_hook_triggers_auto_rebuild_respects_warn_skip_and_is_nonfatal_on_failure(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = os.path.join(tmp, "repo")
            env = {"GIT_CONFIG_GLOBAL": os.devnull}
            full_env = {**os.environ, **env}
            _init_git_repo(repo, env=env)
            _make_fake_native_tree(repo)
            subprocess.run(["git", "-C", repo, "add", "native"], check=True, env=full_env)
            subprocess.run(["git", "-C", repo, "commit", "-qm", "base"], check=True, env=full_env)
            sha1 = subprocess.run(
                ["git", "-C", repo, "rev-parse", "HEAD"], capture_output=True, text=True, check=True, env=full_env
            ).stdout.strip()

            with open(os.path.join(repo, "native", "src", "register_types.cpp"), "a", encoding="utf-8") as handle:
                handle.write("// change\n")
            subprocess.run(["git", "-C", repo, "add", "native"], check=True, env=full_env)
            subprocess.run(["git", "-C", repo, "commit", "-qm", "touch native"], check=True, env=full_env)
            sha2 = subprocess.run(
                ["git", "-C", repo, "rev-parse", "HEAD"], capture_output=True, text=True, check=True, env=full_env
            ).stdout.strip()

            # File checkout (flag=0) must do nothing.
            with mock.patch.object(native_sync, "run_build") as mock_build:
                self.assertEqual(native_sync.run_hook("post-checkout", [sha1, sha2, "0"], repo), 0)
                mock_build.assert_not_called()

            # TT_SKIP_NATIVE_SYNC=1 must do nothing.
            with mock.patch.dict(os.environ, {"TT_SKIP_NATIVE_SYNC": "1"}):
                with mock.patch.object(native_sync, "run_build") as mock_build:
                    self.assertEqual(native_sync.run_hook("post-checkout", [sha1, sha2, "1"], repo), 0)
                    mock_build.assert_not_called()

            # TT_NATIVE_HOOK_MODE=warn warns without rebuilding.
            with mock.patch.dict(os.environ, {"TT_NATIVE_HOOK_MODE": "warn"}, clear=False):
                with mock.patch.object(native_sync, "run_build") as mock_build:
                    err = io.StringIO()
                    with contextlib.redirect_stderr(err):
                        self.assertEqual(native_sync.run_hook("post-checkout", [sha1, sha2, "1"], repo), 0)
                    mock_build.assert_not_called()
                    self.assertIn("WARNING", err.getvalue())
                    self.assertIn("python3 tools/native_sync.py --build", err.getvalue())

            # Default auto mode invokes run_build; even if build fails, hook exits 0 (non-fatal!).
            with mock.patch.dict(os.environ, {"TT_NATIVE_HOOK_MODE": "auto", "TT_SKIP_NATIVE_SYNC": "0"}):
                with mock.patch.object(native_sync, "run_build", return_value={"exit_code": 1}) as mock_build:
                    err = io.StringIO()
                    with contextlib.redirect_stderr(err):
                        self.assertEqual(native_sync.run_hook("post-checkout", [sha1, sha2, "1"], repo), 0)
                    mock_build.assert_called_once()
                    self.assertIn("non-fatal", err.getvalue())

    def test_post_rewrite_reads_stdin_pairs_for_amend_and_falls_back_only_for_rebase(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = os.path.join(tmp, "repo")
            full_env = {**os.environ, "GIT_CONFIG_GLOBAL": os.devnull}
            _init_git_repo(repo, env={"GIT_CONFIG_GLOBAL": os.devnull})
            _make_fake_native_tree(repo)
            with open(os.path.join(repo, "README.md"), "w", encoding="utf-8") as handle:
                handle.write("v1\n")
            subprocess.run(["git", "-C", repo, "add", "."], check=True, env=full_env)
            subprocess.run(["git", "-C", repo, "commit", "-qm", "c1"], check=True, env=full_env)
            c1 = subprocess.run(
                ["git", "-C", repo, "rev-parse", "HEAD"], capture_output=True, text=True, check=True, env=full_env
            ).stdout.strip()

            # Commit c2 changes native/.
            with open(os.path.join(repo, "native", "src", "register_types.cpp"), "a", encoding="utf-8") as handle:
                handle.write("// c2\n")
            subprocess.run(["git", "-C", repo, "add", "native"], check=True, env=full_env)
            subprocess.run(["git", "-C", repo, "commit", "-qm", "c2 native"], check=True, env=full_env)
            c2 = subprocess.run(
                ["git", "-C", repo, "rev-parse", "HEAD"], capture_output=True, text=True, check=True, env=full_env
            ).stdout.strip()

            # Commit c3 changes only README.md.
            with open(os.path.join(repo, "README.md"), "a", encoding="utf-8") as handle:
                handle.write("v2\n")
            subprocess.run(["git", "-C", repo, "add", "README.md"], check=True, env=full_env)
            subprocess.run(["git", "-C", repo, "commit", "-qm", "c3 docs"], check=True, env=full_env)
            c3 = subprocess.run(
                ["git", "-C", repo, "rev-parse", "HEAD"], capture_output=True, text=True, check=True, env=full_env
            ).stdout.strip()

            # Plant a stale ORIG_HEAD at c1 (so ORIG_HEAD..HEAD includes c2's native/ change).
            subprocess.run(["git", "-C", repo, "update-ref", "ORIG_HEAD", c1], check=True, env=full_env)

            # Amend touching only README.md (c2 -> c3): stdin pair has no native/ diff -> no rebuild!
            with mock.patch.dict(os.environ, {"TT_NATIVE_HOOK_MODE": "auto", "TT_SKIP_NATIVE_SYNC": "0"}):
                with mock.patch.object(sys, "stdin", io.StringIO(f"{c2} {c3}\n")):
                    with mock.patch.object(native_sync, "run_build") as mock_build:
                        self.assertEqual(native_sync.run_hook("post-rewrite", ["amend"], repo), 0)
                        mock_build.assert_not_called()

            # Amend with empty stdin must NOT fall back to stale ORIG_HEAD!
            with mock.patch.dict(os.environ, {"TT_NATIVE_HOOK_MODE": "auto", "TT_SKIP_NATIVE_SYNC": "0"}):
                with mock.patch.object(sys, "stdin", io.StringIO("")):
                    with mock.patch.object(native_sync, "run_build") as mock_build:
                        self.assertEqual(native_sync.run_hook("post-rewrite", ["amend"], repo), 0)
                        mock_build.assert_not_called()

            # Amend touching native/ (c1 -> c2 on stdin): triggers rebuild!
            with mock.patch.dict(os.environ, {"TT_NATIVE_HOOK_MODE": "auto", "TT_SKIP_NATIVE_SYNC": "0"}):
                with mock.patch.object(sys, "stdin", io.StringIO(f"{c1} {c2}\n")):
                    with mock.patch.object(native_sync, "run_build", return_value={"exit_code": 0}) as mock_build:
                        err = io.StringIO()
                        with contextlib.redirect_stderr(err):
                            self.assertEqual(native_sync.run_hook("post-rewrite", ["amend"], repo), 0)
                        mock_build.assert_called_once()

            # Rebase with empty stdin falls back to ORIG_HEAD..HEAD and triggers rebuild!
            with mock.patch.dict(os.environ, {"TT_NATIVE_HOOK_MODE": "auto", "TT_SKIP_NATIVE_SYNC": "0"}):
                with mock.patch.object(sys, "stdin", io.StringIO("")):
                    with mock.patch.object(native_sync, "run_build", return_value={"exit_code": 0}) as mock_build:
                        err = io.StringIO()
                        with contextlib.redirect_stderr(err):
                            self.assertEqual(native_sync.run_hook("post-rewrite", ["rebase"], repo), 0)
                        mock_build.assert_called_once()

    def test_installed_post_checkout_shell_hook_runs_on_real_git_checkout(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = os.path.join(tmp, "repo")
            marker_log = os.path.join(tmp, "builder.log")
            fake_builder = os.path.join(tmp, "fake_scons.py")
            with open(fake_builder, "w", encoding="utf-8") as handle:
                handle.write(
                    "import os, sys\n"
                    f"with open({marker_log!r}, 'a', encoding='utf-8') as f:\n"
                    "    f.write(' '.join(sys.argv[1:]) + '\\n')\n"
                )
            quoted_cmd = (
                f'"{sys.executable}" "{fake_builder}"'
                if os.name == "nt"
                else shlex.join([sys.executable, fake_builder])
            )
            env = {
                **os.environ,
                "GIT_CONFIG_GLOBAL": os.devnull,
                "TT_SCONS_CMD": quoted_cmd,
                "TT_NATIVE_HOOK_MODE": "auto",
                "TT_SKIP_NATIVE_SYNC": "0",
            }
            _init_git_repo(repo, env=env)
            _make_fake_native_tree(repo)
            # Copy tools/native_sync.py into the temp repo so the shell hook finds it.
            os.makedirs(os.path.join(repo, "tools"), exist_ok=True)
            with open(os.path.join(TOOLS_DIR, "native_sync.py"), "rb") as src:
                with open(os.path.join(repo, "tools", "native_sync.py"), "wb") as dst:
                    dst.write(src.read())

            subprocess.run(["git", "-C", repo, "add", "native", "tools"], check=True, env=env)
            subprocess.run(["git", "-C", repo, "commit", "-qm", "base"], check=True, env=env)
            subprocess.run(["git", "-C", repo, "checkout", "-qb", "feature"], check=True, env=env)
            with open(os.path.join(repo, "native", "src", "register_types.cpp"), "a", encoding="utf-8") as handle:
                handle.write("// feature change\n")
            subprocess.run(["git", "-C", repo, "add", "native"], check=True, env=env)
            subprocess.run(["git", "-C", repo, "commit", "-qm", "feature native"], check=True, env=env)

            # Install hooks into the temp repo.
            with mock.patch.dict(os.environ, {"GIT_CONFIG_GLOBAL": os.devnull}):
                self.assertEqual(hooks_install.main(["--quiet", "--repo-root", repo]), 0)

            # Switch back to initial branch -> real git runs .git/hooks/post-checkout!
            proc = subprocess.run(
                ["git", "-C", repo, "checkout", "-"],
                capture_output=True,
                text=True,
                env=env,
            )
            self.assertEqual(proc.returncode, 0, proc.stderr)
            self.assertTrue(os.path.isfile(marker_log), "post-checkout hook invoked builder")
            with open(marker_log, "r", encoding="utf-8") as handle:
                args_logged = handle.read()
            self.assertIn("-C", args_logged)
            self.assertIn("target=template_debug", args_logged)


LEGACY_WINDOWS_PRE_COMMIT_WRAPPER = (
    "#!/bin/sh\n"
    'PY=""\n'
    "for candidate in python3 python py; do\n"
    '    if "$candidate" --version >/dev/null 2>&1; then\n'
    '        PY="$candidate"\n'
    "        break\n"
    "    fi\n"
    "done\n"
    'if [ -z "$PY" ]; then\n'
    '    echo "Warning: no working Python interpreter found on PATH --'
    ' skipping pre-commit hook (audio normalization)." >&2\n'
    "    exit 0\n"
    "fi\n"
    '"$PY" "tools/hooks/pre-commit" "$@"\n'
)


def _setup_pre_commit_spy_repo(repo: str, env: dict[str, str]) -> str:
    """Create a temp git repo with a spy tools/hooks/pre-commit that logs each run."""
    _init_git_repo(repo, env=env)
    hooks_src_dir = os.path.join(repo, "tools", "hooks")
    os.makedirs(hooks_src_dir, exist_ok=True)
    spy_path = os.path.join(hooks_src_dir, "pre-commit")
    with open(spy_path, "w", encoding="utf-8", newline="\n") as handle:
        handle.write(
            "#!/usr/bin/env python3\n"
            "with open('.hook_run.log', 'a', encoding='utf-8') as f:\n"
            "    f.write('audio-hook\\n')\n"
        )
    os.chmod(spy_path, 0o755)
    return os.path.join(repo, ".git", "hooks", "pre-commit")


def _commit_and_read_hook_log(repo: str, filename: str, content: str, env: dict[str, str]) -> list[str]:
    log_path = os.path.join(repo, ".hook_run.log")
    if os.path.exists(log_path):
        os.unlink(log_path)
    full_env = {**os.environ, **env}
    with open(os.path.join(repo, filename), "w", encoding="utf-8", newline="\n") as handle:
        handle.write(content)
    subprocess.run(["git", "-C", repo, "add", filename], check=True, env=full_env)
    proc = subprocess.run(
        ["git", "-C", repo, "commit", "-qm", f"commit {filename}"],
        capture_output=True,
        text=True,
        env=full_env,
    )
    if proc.returncode != 0:
        raise AssertionError(f"git commit failed: {proc.stderr or proc.stdout}")
    if not os.path.isfile(log_path):
        return []
    with open(log_path, "r", encoding="utf-8") as handle:
        return [line.strip() for line in handle.read().splitlines() if line.strip()]


class TestPreCommitHookDeduplication(unittest.TestCase):
    def test_upgrades_legacy_copied_python_script_and_corrupted_appended_copy(self) -> None:
        real_pre_commit_path = os.path.join(HOOKS_DIR, "pre-commit")
        with open(real_pre_commit_path, "r", encoding="utf-8") as handle:
            real_python_hook = handle.read()

        variants = (
            ("unmarked_python_copy", real_python_hook),
            (
                "corrupted_python_copy_plus_marked_block",
                real_python_hook.rstrip("\n")
                + "\n\n"
                + hooks_install.render_pre_commit_block("tools/hooks/pre-commit")
                + "\n",
            ),
        )
        for label, initial_content in variants:
            with self.subTest(variant=label), tempfile.TemporaryDirectory() as tmp:
                repo = os.path.join(tmp, "repo")
                env = {"GIT_CONFIG_GLOBAL": os.devnull}
                with mock.patch.dict(os.environ, env):
                    dest = _setup_pre_commit_spy_repo(repo, env)
                    with open(dest, "w", encoding="utf-8", newline="\n") as handle:
                        handle.write(initial_content)
                    os.chmod(dest, 0o755)

                    self.assertEqual(hooks_install.main(["--quiet", "--repo-root", repo]), 0)
                    self.assertEqual(hooks_install.main(["--check", "--quiet", "--repo-root", repo]), 0)

                    with open(dest, "r", encoding="utf-8") as handle:
                        installed_text = handle.read()
                    self.assertTrue(installed_text.startswith("#!/bin/sh\n"))
                    self.assertEqual(installed_text.count(hooks_install.PRE_COMMIT_START), 1)
                    self.assertNotIn("get_staged_audio_files", installed_text)
                    self.assertNotIn("normalize_audio.py", installed_text)

                    # Idempotent on re-run.
                    self.assertEqual(hooks_install.main(["--quiet", "--repo-root", repo]), 0)
                    with open(dest, "r", encoding="utf-8") as handle:
                        self.assertEqual(handle.read(), installed_text)

                    # Real git commit runs the audio hook exactly once.
                    entries = _commit_and_read_hook_log(repo, "file.txt", "hello\n", env)
                    self.assertEqual(entries, ["audio-hook"])

                    # Uninstall removes the generated-only pre-commit file cleanly.
                    self.assertEqual(hooks_install.main(["--uninstall", "--quiet", "--repo-root", repo]), 0)
                    self.assertFalse(os.path.exists(dest))

    def test_self_heals_duplicated_windows_legacy_wrapper_and_marked_block(self) -> None:
        marked_block = hooks_install.render_pre_commit_block("tools/hooks/pre-commit")
        duplicated_lf = LEGACY_WINDOWS_PRE_COMMIT_WRAPPER.rstrip("\n") + "\n\n" + marked_block + "\n"
        duplicated_crlf = duplicated_lf.replace("\n", "\r\n")

        with tempfile.TemporaryDirectory() as tmp:
            repo = os.path.join(tmp, "repo")
            env = {"GIT_CONFIG_GLOBAL": os.devnull}
            with mock.patch.dict(os.environ, env):
                dest = _setup_pre_commit_spy_repo(repo, env)
                with open(dest, "w", encoding="utf-8", newline="\n") as handle:
                    handle.write(duplicated_lf)
                os.chmod(dest, 0o755)

                # Confirm the pre-fix duplicated file actually invokes the hook twice.
                before_entries = _commit_and_read_hook_log(repo, "before.txt", "v1\n", env)
                self.assertEqual(before_entries, ["audio-hook", "audio-hook"])

                # Running install.py self-heals the duplicated file back to a single marked block.
                self.assertEqual(hooks_install.main(["--quiet", "--repo-root", repo]), 0)
                self.assertEqual(hooks_install.main(["--check", "--quiet", "--repo-root", repo]), 0)
                with open(dest, "r", encoding="utf-8") as handle:
                    healed = handle.read()
                self.assertTrue(healed.startswith("#!/bin/sh\n"))
                self.assertEqual(healed.count(hooks_install.PRE_COMMIT_START), 1)
                self.assertNotIn("for candidate in python3 python py", healed)

                # Real git commit now runs the hook exactly once.
                after_entries = _commit_and_read_hook_log(repo, "after.txt", "v2\n", env)
                self.assertEqual(after_entries, ["audio-hook"])

                # Standalone legacy wrapper (not yet appended) and CRLF duplicated file heal to identical bytes.
                for label, raw in (
                    ("standalone_legacy_wrapper", LEGACY_WINDOWS_PRE_COMMIT_WRAPPER),
                    ("duplicated_crlf", duplicated_crlf),
                ):
                    with self.subTest(variant=label):
                        with open(dest, "wb") as handle:
                            handle.write(raw.encode("utf-8"))
                        os.chmod(dest, 0o755)
                        self.assertEqual(hooks_install.main(["--quiet", "--repo-root", repo]), 0)
                        with open(dest, "r", encoding="utf-8") as handle:
                            self.assertEqual(handle.read(), healed)

                # Uninstall removes the self-healed file cleanly.
                self.assertEqual(hooks_install.main(["--uninstall", "--quiet", "--repo-root", repo]), 0)
                self.assertFalse(os.path.exists(dest))

    def test_deduplicates_legacy_invocations_while_preserving_custom_user_lines(self) -> None:
        marked_block = hooks_install.render_pre_commit_block("tools/hooks/pre-commit")
        cases = (
            (
                "single_line_rel_from_root",
                "#!/bin/sh\n"
                'echo "custom-before" >> .hook_run.log\n'
                'python "tools/hooks/pre-commit" "$@"\n'
                'echo "custom-after" >> .hook_run.log\n',
            ),
            (
                "single_line_relative_from_hooks_dir",
                "#!/bin/sh\n"
                'echo "custom-before" >> .hook_run.log\n'
                'python "../../tools/hooks/pre-commit" "$@"\n'
                'echo "custom-after" >> .hook_run.log\n',
            ),
            (
                "legacy_windows_wrapper_plus_marked_block_with_custom_lines",
                "#!/bin/sh\n"
                'echo "custom-before" >> .hook_run.log\n'
                + LEGACY_WINDOWS_PRE_COMMIT_WRAPPER.split("\n", 1)[1]
                + "\n"
                + marked_block
                + "\n\n"
                + 'echo "custom-after" >> .hook_run.log\n',
            ),
            (
                "if_guard_wrapper_with_custom_lines",
                "#!/bin/sh\n"
                'echo "custom-before" >> .hook_run.log\n'
                'if [ -f "tools/hooks/pre-commit" ]; then\n'
                '    python3 "tools/hooks/pre-commit" "$@"\n'
                "fi\n"
                'echo "custom-after" >> .hook_run.log\n',
            ),
        )

        for label, initial in cases:
            with self.subTest(variant=label), tempfile.TemporaryDirectory() as tmp:
                repo = os.path.join(tmp, "repo")
                env = {"GIT_CONFIG_GLOBAL": os.devnull}
                with mock.patch.dict(os.environ, env):
                    dest = _setup_pre_commit_spy_repo(repo, env)
                    with open(dest, "w", encoding="utf-8", newline="\n") as handle:
                        handle.write(initial)
                    os.chmod(dest, 0o755)

                    self.assertEqual(hooks_install.main(["--quiet", "--repo-root", repo]), 0)
                    self.assertEqual(hooks_install.main(["--check", "--quiet", "--repo-root", repo]), 0)

                    with open(dest, "r", encoding="utf-8") as handle:
                        after_install = handle.read()
                    self.assertIn('echo "custom-before" >> .hook_run.log', after_install)
                    self.assertIn('echo "custom-after" >> .hook_run.log', after_install)
                    self.assertEqual(after_install.count(hooks_install.PRE_COMMIT_START), 1)
                    self.assertNotIn("for candidate in python3 python py", after_install)

                    # Idempotent on second install.
                    self.assertEqual(hooks_install.main(["--quiet", "--repo-root", repo]), 0)
                    with open(dest, "r", encoding="utf-8") as handle:
                        self.assertEqual(handle.read(), after_install)

                    # Real git commit runs both custom lines and audio-hook exactly once.
                    entries = _commit_and_read_hook_log(repo, "item.txt", "data\n", env)
                    self.assertEqual(entries.count("custom-before"), 1, entries)
                    self.assertEqual(entries.count("custom-after"), 1, entries)
                    self.assertEqual(entries.count("audio-hook"), 1, entries)

                    # Uninstall strips only the marked block and keeps both custom lines.
                    self.assertEqual(hooks_install.main(["--uninstall", "--quiet", "--repo-root", repo]), 0)
                    self.assertTrue(os.path.isfile(dest))
                    with open(dest, "r", encoding="utf-8") as handle:
                        restored = handle.read()
                    self.assertIn('echo "custom-before" >> .hook_run.log', restored)
                    self.assertIn('echo "custom-after" >> .hook_run.log', restored)
                    self.assertNotIn(hooks_install.PRE_COMMIT_START, restored)

        # Direct helper checks for additional legacy invocation forms & duplicate marked blocks.
        extra_invocations = (
            './tools/hooks/pre-commit "$@"',
            'exec python3 "$(git rev-parse --show-toplevel)/tools/hooks/pre-commit" "$@"',
            r'python "C:\dev\tt-sim\tools\hooks\pre-commit" "$@"',
            'py -3 tools/hooks/pre-commit "$@" || exit 1',
        )
        for line in extra_invocations:
            with self.subTest(invocation=line):
                raw = f"#!/bin/sh\necho custom\n{line}\n"
                cleaned = hooks_install.deduplicate_pre_commit(raw)
                self.assertEqual(cleaned, "#!/bin/sh\necho custom\n")

        dup_marked = f"#!/bin/sh\n\n{marked_block}\n\n{marked_block}\n"
        self.assertIsNone(hooks_install.deduplicate_pre_commit(dup_marked))

    def test_preserves_unrelated_custom_pre_commit_hook_untouched(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = os.path.join(tmp, "repo")
            env = {"GIT_CONFIG_GLOBAL": os.devnull}
            with mock.patch.dict(os.environ, env):
                dest = _setup_pre_commit_spy_repo(repo, env)
                custom_body = (
                    "#!/bin/sh\n"
                    "# note: tools/hooks/pre-commit is managed by tt-sim\n"
                    'echo "mentions tools/hooks/pre-commit" >> .hook_run.log\n'
                    'echo "custom-only" >> .hook_run.log\n'
                )
                with open(dest, "w", encoding="utf-8", newline="\n") as handle:
                    handle.write(custom_body)
                os.chmod(dest, 0o755)

                self.assertEqual(hooks_install.main(["--quiet", "--repo-root", repo]), 0)
                self.assertEqual(hooks_install.main(["--check", "--quiet", "--repo-root", repo]), 0)

                with open(dest, "r", encoding="utf-8") as handle:
                    installed_text = handle.read()
                self.assertTrue(installed_text.startswith(custom_body))
                self.assertEqual(installed_text.count(hooks_install.PRE_COMMIT_START), 1)

                # Idempotent on second install.
                self.assertEqual(hooks_install.main(["--quiet", "--repo-root", repo]), 0)
                with open(dest, "r", encoding="utf-8") as handle:
                    self.assertEqual(handle.read(), installed_text)

                entries = _commit_and_read_hook_log(repo, "custom.txt", "ok\n", env)
                self.assertEqual(
                    entries,
                    ["mentions tools/hooks/pre-commit", "custom-only", "audio-hook"],
                )

                # Uninstall restores the exact custom pre-commit hook byte-for-byte.
                self.assertEqual(hooks_install.main(["--uninstall", "--quiet", "--repo-root", repo]), 0)
                self.assertTrue(os.path.isfile(dest))
                with open(dest, "r", encoding="utf-8") as handle:
                    self.assertEqual(handle.read(), custom_body)


if __name__ == "__main__":
    unittest.main()
