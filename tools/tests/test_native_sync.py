"""Unit and integration tests for tools/native_sync.py and tools/hooks/install.py."""

from __future__ import annotations

import contextlib
import io
import json
import os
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
                self.assertEqual(native_sync.resolve_builder(), ["scons"])
            with mock.patch.object(native_sync.shutil, "which", side_effect=lambda x: "/bin/uvx" if x == "uvx" else None):
                self.assertEqual(native_sync.resolve_builder(), ["uvx", "--from", "scons", "scons"])
            with mock.patch.object(native_sync.shutil, "which", side_effect=lambda x: "/bin/pipx" if x == "pipx" else None):
                self.assertEqual(native_sync.resolve_builder(), ["pipx", "run", "scons"])
            with mock.patch.object(native_sync.shutil, "which", return_value=None):
                self.assertIsNone(native_sync.resolve_builder())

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


class TestGitHooksInstallAndExecution(unittest.TestCase):
    def test_install_idempotent_preserves_existing_content_check_and_uninstall(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = os.path.join(tmp, "repo")
            global_cfg = os.path.join(tmp, "gitconfig")
            global_hooks = os.path.join(tmp, "global_hooks")
            os.makedirs(global_hooks, exist_ok=True)
            with open(global_cfg, "w", encoding="utf-8") as handle:
                handle.write(f"[core]\n\thookspath = {global_hooks}\n")

            env = {"GIT_CONFIG_GLOBAL": global_cfg}
            with mock.patch.dict(os.environ, env):
                _init_git_repo(repo, env=env)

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
                self.assertEqual(hooks_install.main(["--quiet", "--repo-root", wt]), 0)
                self.assertEqual(hooks_install.main(["--check", "--quiet", "--repo-root", wt]), 0)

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
            env = {
                **os.environ,
                "GIT_CONFIG_GLOBAL": os.devnull,
                "TT_SCONS_CMD": f"{sys.executable} {fake_builder}",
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


if __name__ == "__main__":
    unittest.main()
