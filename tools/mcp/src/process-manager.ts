import { ChildProcess, execFile, spawn } from "node:child_process";
import { existsSync } from "node:fs";
import { join } from "node:path";
import { BridgeClient } from "./bridge-client.js";

/**
 * How long launch() waits for the bridge to listen. A windowed start opens the port after 5.0 s
 * (measured twice on the dev machine); the first start after an import, a busy GPU or a slow disk
 * takes longer, and 45 s covers about nine times the measured start.
 */
const BRIDGE_START_TIMEOUT_MS = 45_000;
const BRIDGE_RETRY_DELAY_MS = 500;
const NATIVE_CHECK_TIMEOUT_MS = 10_000;
const NATIVE_BUILD_TIMEOUT_MS = 600_000;

interface NativeSyncCheck {
  status?: string;
  reason?: string;
  expected_lib?: string;
  binary_present?: boolean;
  gdextension_present?: boolean;
  current_sha256?: string;
  built_sha256?: string;
  fix_command?: string;
}

export interface LaunchOptions {
  scene?: string;
}

export class ProcessManager {
  private process: ChildProcess | null = null;
  private _stdout = "";
  private _stderr = "";
  private readonly godotPath: string;
  private readonly projectPath: string;
  private readonly bridgePort: number;
  readonly bridge: BridgeClient;

  constructor() {
    this.godotPath = process.env.GODOT_PATH ?? "godot";
    this.projectPath = process.env.GODOT_PROJECT_PATH ?? process.cwd();
    this.bridgePort = parseInt(process.env.VALIDATION_BRIDGE_PORT ?? "7777", 10);
    this.bridge = new BridgeClient();
  }

  get isRunning(): boolean {
    return this.process !== null && this.process.exitCode === null;
  }

  get stdout(): string {
    return this._stdout;
  }

  get stderr(): string {
    return this._stderr;
  }

  async launch(options: LaunchOptions = {}): Promise<string> {
    if (this.isRunning) {
      return "Game is already running. Use game_reload to restart.";
    }

    await this.checkNativeSync();

    const args = ["--path", this.projectPath, "--windowed"];

    if (options.scene) {
      args.push(options.scene);
    }

    args.push("--", "--validation-bridge");

    this._stdout = "";
    this._stderr = "";

    this.process = spawn(this.godotPath, args, {
      stdio: ["ignore", "pipe", "pipe"],
    });

    this.process.stdout?.on("data", (d: Buffer) => {
      this._stdout += d.toString();
    });
    this.process.stderr?.on("data", (d: Buffer) => {
      this._stderr += d.toString();
    });

    this.process.on("exit", () => {
      this.bridge.disconnect();
      this.process = null;
    });

    // Retry connecting to the bridge until it is listening, failing at once if Godot exits.
    const startedAt = Date.now();
    while (Date.now() - startedAt < BRIDGE_START_TIMEOUT_MS) {
      await sleep(BRIDGE_RETRY_DELAY_MS);

      if (!this.isRunning) {
        throw new Error(
          `Godot exited during startup.\nstdout:\n${this._stdout}\nstderr:\n${this._stderr}`
        );
      }

      try {
        await this.bridge.connect(this.bridgePort);
        return "Game launched and bridge connected.";
      } catch {
        // Bridge not ready yet, retry
      }
    }

    // Timed out -- kill the process and report
    const waitedS = ((Date.now() - startedAt) / 1000).toFixed(1);
    this.process?.kill();
    throw new Error(
      `Bridge did not connect within ${waitedS}s.\n` +
        `stdout:\n${this._stdout}\nstderr:\n${this._stderr}`
    );
  }

  async stop(): Promise<string> {
    if (!this.isRunning) {
      return "Game is not running.";
    }

    this.bridge.disconnect();

    const proc = this.process;
    const exitPromise = new Promise<void>((resolve) => {
      if (proc) {
        proc.on("exit", () => resolve());
      } else {
        resolve();
      }
    });

    proc?.kill();
    await exitPromise;
    this.process = null;
    return "Game stopped.";
  }

  async reload(options: LaunchOptions = {}): Promise<string> {
    await this.stop();
    await sleep(500); // Brief pause for port to free
    return this.launch(options);
  }

  getErrors(): string[] {
    const lines = (this._stdout + "\n" + this._stderr).split("\n");
    return lines.filter(
      (l) =>
        l.includes("ERROR") ||
        l.includes("SCRIPT ERROR") ||
        l.includes("Parse Error") ||
        l.includes("Invalid get index") ||
        l.includes("Invalid call") ||
        l.includes("Invalid operands") ||
        (l.includes("push_error") && !l.includes("ValidationBridge"))
    );
  }

  clearOutput(): void {
    this._stdout = "";
    this._stderr = "";
  }

  private async checkNativeSync(): Promise<void> {
    if (process.env.TT_SKIP_NATIVE_SYNC === "1") {
      return;
    }

    const scriptPath = join(this.projectPath, "tools", "native_sync.py");
    if (!existsSync(scriptPath)) {
      return;
    }

    const hasNativeBin = existsSync(join(this.projectPath, "native", "bin"));
    const hasGdext = existsSync(join(this.projectPath, "native", "tt_scatter.gdextension"));
    if (!hasNativeBin && !hasGdext) {
      return;
    }

    const checkResult = await runPythonScript(
      [scriptPath, "--check", "--json", "--repo-root", this.projectPath],
      this.projectPath,
      NATIVE_CHECK_TIMEOUT_MS
    );
    if (!checkResult) {
      return;
    }

    let check: NativeSyncCheck;
    try {
      check = JSON.parse(checkResult.stdout.trim()) as NativeSyncCheck;
    } catch {
      return;
    }

    const fix = check.fix_command ?? "python3 tools/native_sync.py --build";

    if (check.status === "fresh") {
      return;
    }

    if (check.status === "missing") {
      if (check.gdextension_present && !check.binary_present) {
        throw new Error(
          `Native GDExtension descriptor exists without compiled library (${check.expected_lib ?? "native/bin"}).\n` +
            `Rebuild before launching Godot:\n  ${fix}\n` +
            `(Set TT_SKIP_NATIVE_SYNC=1 to bypass.)`
        );
      }
      return;
    }

    if (check.status === "stale") {
      if (process.env.TT_AUTO_NATIVE_SYNC === "1") {
        const buildResult = await runPythonScript(
          [scriptPath, "--build", "--repo-root", this.projectPath],
          this.projectPath,
          NATIVE_BUILD_TIMEOUT_MS,
          checkResult.python
        );
        if (!buildResult || buildResult.exitCode !== 0) {
          const detail = buildResult?.stderr?.trim() || buildResult?.stdout?.trim() || "unknown error";
          throw new Error(
            `Auto-rebuild of native GDExtension failed:\n${detail}\n` +
              `Run manually:\n  ${fix}`
          );
        }
        return;
      }

      const built = check.built_sha256 ? check.built_sha256.slice(0, 12) : "none";
      const current = check.current_sha256 ? check.current_sha256.slice(0, 12) : "unknown";
      throw new Error(
        `Native GDExtension library is out of date (${check.reason ?? "stale"}: ` +
          `built=${built}, source=${current}).\n` +
          `Rebuild before launching Godot:\n  ${fix}\n` +
          `(Set TT_AUTO_NATIVE_SYNC=1 to auto-rebuild on launch, or TT_SKIP_NATIVE_SYNC=1 to bypass.)`
      );
    }
  }
}

interface PythonRunResult {
  python: string;
  exitCode: number;
  stdout: string;
  stderr: string;
}

function runPythonScript(
  args: string[],
  cwd: string,
  timeoutMs: number,
  preferredPython?: string
): Promise<PythonRunResult | null> {
  const candidates = preferredPython
    ? [preferredPython]
    : process.platform === "win32"
      ? ["python3", "python", "py"]
      : ["python3", "python"];

  const tryIndex = (idx: number): Promise<PythonRunResult | null> => {
    if (idx >= candidates.length) {
      return Promise.resolve(null);
    }
    const python = candidates[idx];
    return new Promise((resolve) => {
      execFile(
        python,
        args,
        { cwd, timeout: timeoutMs, maxBuffer: 4 * 1024 * 1024 },
        (err, stdout, stderr) => {
          if (err && (err as NodeJS.ErrnoException).code === "ENOENT") {
            resolve(tryIndex(idx + 1));
            return;
          }
          const code =
            err && typeof (err as { code?: unknown }).code === "number"
              ? ((err as { code: number }).code)
              : err
                ? 1
                : 0;
          // On Windows, a Microsoft Store alias stub fails with empty stdout; fall through.
          if (code !== 0 && !stdout.trim() && process.platform === "win32" && idx + 1 < candidates.length) {
            resolve(tryIndex(idx + 1));
            return;
          }
          resolve({ python, exitCode: code, stdout, stderr });
        }
      );
    });
  };

  return tryIndex(0);
}

function sleep(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms));
}
