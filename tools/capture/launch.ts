// tools/capture/launch.ts — browser launch options per engine and host.
//
// Linux (where the pinned reference hashes are recorded) launches every
// engine with Playwright's defaults, plus the forced-dark switch for
// Chromium: nothing here may change a Linux pixel.
//
// Forced dark is Blink's own automatic dark mode, switched on through
// its settings (`FORCED_DARK_ARGS`). The `WebContentsForceDark` feature
// switch used before does nothing in headless Chromium (measured,
// Chromium 147, 2026-10-03: a white page stayed white with it, and
// turned #121212 with the Blink setting): that feature is the
// browser's way of setting the same Blink setting, and the headless
// browser never sets it. The capture asks for the light scheme with
// it (browser_emulation.ts), so the darkening is a client's forced
// inversion of the light design: Blink skips a page whose used colour
// scheme is dark, which a message declaring `color-scheme: light dark`
// has only when the reader prefers dark.
//
// macOS CI runners are launchd daemons: no GUI login session, no GPU
// access, and no unlocked user keychain. There, headless Firefox
// launched with Playwright's defaults never finished its startup
// handshake (the launch timed out after 180 s) and logged
//   GraphicsCriticalError: RenderCompositorSWGL failed mapping default
//   framebuffer, no dt
// Playwright's bundled Firefox profile turns on
// `security.enterprise_roots.enabled`, which makes Firefox read trust
// roots from the macOS keychain at startup, and client-certificate
// autoload opens the keychain too; outside a login session those calls
// can block. The darwin profile below therefore:
//   - keeps Firefox away from the keychain (enterprise roots and
//     client-certificate autoload off — captures load no TLS content
//     that needs either);
//   - forces the software paths throughout (software WebRender without
//     the native compositor, no layer/canvas acceleration, no WebGL,
//     no hardware video decoding), so nothing probes for a GPU;
//   - sets MOZ_HEADLESS and an explicit headless window size, so the
//     software compositor always has a non-empty framebuffer to map,
//     and disables the crash reporter.
// Chromium on macOS gets --disable-gpu for the same no-GPU session.
// WebKit launched fine there and keeps its defaults.
//
// Every browser is launched through launchBrowser(), which gives it a
// temp directory of its own (its TMPDIR) and removes that directory when
// the browser is gone. Playwright launches Chromium with
// --disable-dev-shm-usage, so Chromium backs its shared memory with
// files it creates in $TMPDIR and unlinks at once; a Chromium process
// that dies between the two (a renderer ended while the browser closes
// on a loaded host) leaves `.org.chromium.Chromium.XXXXXX` behind. In a
// directory of the browser's own, whatever it leaves goes with it. The
// launch's switches, and so its pixels, are unchanged. And where a CLI
// has installed its signal teardown (providers/services.ts), the
// browser leaves SIGINT and SIGTERM to it: the teardown closes every
// open browser before the process exits, and Playwright's own handlers
// would race it (a second close of a closing browser is a SIGKILL).

import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { onSignalTeardown, signalTeardownActive } from "./signal_cleanup.ts";

export interface LaunchOptions {
  args?: string[];
  env?: Record<string, string | undefined>;
  firefoxUserPrefs?: Record<string, string | number | boolean>;
  timeout?: number;
  handleSIGINT?: boolean;
  handleSIGTERM?: boolean;
}

/** Chromium's forced-dark switch: Blink's automatic dark mode. */
export const FORCED_DARK_ARGS = ["--blink-settings=forceDarkModeEnabled=true"];

/** Launch timeout: a wedged browser fails the run with a named engine
 *  well before a CI step timeout would. */
export const LAUNCH_TIMEOUT_MS = 120_000;

export const DARWIN_FIREFOX_PREFS: Record<string, string | number | boolean> = {
  "security.enterprise_roots.enabled": false,
  "security.osclientcerts.autoload": false,
  "gfx.webrender.software": true,
  "gfx.webrender.compositor": false,
  "layers.acceleration.disabled": true,
  "gfx.canvas.accelerated": false,
  "webgl.disabled": true,
  "media.hardware-video-decoding.enabled": false,
};

export const DARWIN_FIREFOX_ENV: Record<string, string> = {
  MOZ_HEADLESS: "1",
  MOZ_HEADLESS_WIDTH: "1280",
  MOZ_HEADLESS_HEIGHT: "800",
  MOZ_CRASHREPORTER_DISABLE: "1",
};

export function launchOptions(
  engine: string,
  forcedDark: boolean,
  platform: string,
  baseEnv: Record<string, string | undefined> = {},
): LaunchOptions {
  const opts: LaunchOptions = { timeout: LAUNCH_TIMEOUT_MS };
  const args: string[] = [];
  if (engine === "chromium" && forcedDark) args.push(...FORCED_DARK_ARGS);
  if (platform === "darwin") {
    if (engine === "chromium") args.push("--disable-gpu");
    if (engine === "firefox") {
      opts.firefoxUserPrefs = { ...DARWIN_FIREFOX_PREFS };
      opts.env = { ...baseEnv, ...DARWIN_FIREFOX_ENV };
    }
  }
  if (args.length > 0) opts.args = args;
  return opts;
}

/** The prefix of the temp directory launchBrowser() gives each browser. */
export const BROWSER_TMP_PREFIX = "isonim-browser-";

/** What launchBrowser() needs of a launched browser (a Playwright
 *  `Browser`). */
export interface LaunchedBrowser {
  on(event: "disconnected", listener: () => void): unknown;
  close(): Promise<void>;
}

// The temp directories of the browsers still open, removed at process
// exit too (after Playwright's own exit handler has killed them).
const openTmpDirs = new Set<string>();
let exitSweepInstalled = false;

function removeTmp(dir: string): void {
  openTmpDirs.delete(dir);
  rmSync(dir, { recursive: true, force: true, maxRetries: 5 });
}

/** Launches a browser (`launch` is e.g. `(o) => pw.chromium.launch(o)`)
 *  with `opts` plus a temp directory of its own, as its TMPDIR, removed
 *  once the browser has closed (or the process exits). The browser's
 *  environment is `opts.env`, else `baseEnv`. Under a CLI's signal
 *  teardown, the browser is closed by that teardown, not Playwright's
 *  signal handlers. */
export async function launchBrowser<B extends LaunchedBrowser>(
  launch: (opts: LaunchOptions) => Promise<B>,
  opts: LaunchOptions = {},
  baseEnv: Record<string, string | undefined> = process.env,
): Promise<B> {
  const dir = mkdtempSync(join(tmpdir(), BROWSER_TMP_PREFIX));
  openTmpDirs.add(dir);
  const withTmp: LaunchOptions = {
    ...opts,
    env: { ...(opts.env ?? baseEnv), TMPDIR: dir },
  };
  if (signalTeardownActive()) {
    withTmp.handleSIGINT = false;
    withTmp.handleSIGTERM = false;
  }
  let browser: B;
  try {
    browser = await launch(withTmp);
  } catch (err) {
    removeTmp(dir);
    throw err;
  }
  // Installed after the first launch, so that it runs after the exit
  // handler Playwright installs when it launches a browser (which kills
  // the browsers still open): their directories go after them.
  if (!exitSweepInstalled) {
    exitSweepInstalled = true;
    process.on("exit", () => {
      for (const d of [...openTmpDirs]) {
        try {
          removeTmp(d);
        } catch {
          // Exiting: nothing more can be done about it.
        }
      }
    });
  }
  const untrack = onSignalTeardown(() => browser.close().catch(() => {}));
  browser.on("disconnected", () => {
    untrack();
    removeTmp(dir);
  });
  return browser;
}
