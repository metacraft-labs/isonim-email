// tools/editor/serve.ts — `just email-editor-serve`: the reference email
// editor (examples/editor/) on loopback.
//
// It serves the editor bundle `just email-editor-build` writes into
// build/email-editor/ and the page that mounts it:
//
//   GET /                   the editor page (build/email-editor/index.html)
//   GET /email_editor.js    the bundle (any query string: the editor
//                           appends one to load a rebuilt bundle)
//   GET /__isonim/hmr       server-sent events, the IsoNim editor's
//                           hot-reload channel: `update` with the new
//                           bundle's URL after a rebuild, `error` with the
//                           compiler's output after a failed one
//
// The stories render in the browser, inside the bundle, when one is
// selected. With watching on (the default), a change under src/ or
// examples/ re-runs the build (`just email-editor-build`, the same recipe)
// and sends `update`: the open editor loads the new bundle, which re-runs
// `mountEditor` and swaps the project's data into the running editor, so
// the selected story re-renders from the changed source and the editor
// keeps its place. A build that fails sends `error`, which the editor shows
// in its status bar, and the last good bundle stays served.
//
// Bound to 127.0.0.1 only. Nothing is fetched from the network.

import { type ChildProcess, spawn } from "node:child_process";
import { existsSync, type FSWatcher, readFileSync, watch } from "node:fs";
import {
  createServer,
  type IncomingMessage,
  type Server,
  type ServerResponse,
} from "node:http";
import type { AddressInfo } from "node:net";
import { dirname, join, resolve } from "node:path";
import { pathToFileURL } from "node:url";

const scriptDir = dirname(new URL(import.meta.url).pathname);
const repoRoot = resolve(scriptDir, "..", "..");

export interface EditorServerOptions {
  /** The checkout whose sources are watched (default: this one). */
  root: string;
  /** The directory the build writes (index.html, email_editor.js). */
  out: string;
  /** Port on 127.0.0.1; 0 picks a free one. */
  port: number;
  /** Watch the sources and rebuild on change. */
  watch: boolean;
  /** The build command, run in `root` on a change. */
  build: string[];
  /** Debounce of a burst of changes, ms. */
  debounceMs: number;
  /** Progress lines (default: none). */
  log?: (line: string) => void;
}

export interface EditorServer {
  url: string;
  close(): Promise<void>;
}

export function defaultOptions(): EditorServerOptions {
  return {
    root: repoRoot,
    out: join(repoRoot, "build", "email-editor"),
    port: 4620,
    watch: true,
    build: ["just", "email-editor-build"],
    debounceMs: 250,
  };
}

/** One server-sent event; every line of `data` gets its own field. */
export function sseEvent(event: string, data: string): string {
  const lines = data.split(/\r?\n/).map((l) => `data: ${l}`);
  return `event: ${event}\n${lines.join("\n")}\n\n`;
}

export async function startEditorServer(
  o: EditorServerOptions,
): Promise<EditorServer> {
  const out = resolve(o.out);
  const page = join(out, "index.html");
  const bundle = join(out, "email_editor.js");
  for (const f of [page, bundle])
    if (!existsSync(f))
      throw new Error(`${f} is missing: run \`just email-editor-build\``);
  if (o.watch && o.build.length === 0)
    throw new Error("watching needs a build command (`build`)");
  const say = o.log ?? (() => {});
  const clients = new Set<ServerResponse>();
  const children = new Set<ChildProcess>();
  let generation = 0;
  let building = false;
  let dirty = false;
  let closed = false;

  const broadcast = (data: string): void => {
    for (const c of clients) c.write(data);
  };

  // One build at a time; a change during a build runs one more after it.
  function build(): void {
    if (closed) return;
    if (building) {
      dirty = true;
      return;
    }
    building = true;
    const [cmd, ...args] = o.build;
    if (cmd === undefined) return; // refused when the server started
    const child = spawn(cmd, args, {
      cwd: o.root,
      stdio: ["ignore", "pipe", "pipe"],
    });
    children.add(child);
    let log = "";
    child.stdout?.on("data", (b: Buffer) => (log += b.toString()));
    child.stderr?.on("data", (b: Buffer) => (log += b.toString()));
    child.on("close", (code) => {
      children.delete(child);
      building = false;
      if (closed) return;
      if (code === 0) {
        generation++;
        say(`email-editor: build ${generation} done`);
        broadcast(sseEvent("update", `/email_editor.js?build=${generation}`));
      } else {
        say(`email-editor: build failed (exit ${code})\n${log}`);
        broadcast(
          sseEvent("error", log.trim().split("\n").slice(-40).join("\n")),
        );
      }
      if (dirty) {
        dirty = false;
        build();
      }
    });
  }

  const send = (
    res: ServerResponse,
    status: number,
    type: string,
    body: string | Buffer,
  ): void => {
    res.writeHead(status, {
      "content-type": type,
      "cache-control": "no-store",
    });
    res.end(body);
  };

  function handle(req: IncomingMessage, res: ServerResponse): void {
    const url = new URL(req.url ?? "/", "http://127.0.0.1");
    if (req.method !== "GET") return send(res, 405, "text/plain", "GET only\n");
    switch (url.pathname) {
      case "/":
      case "/index.html":
        return send(res, 200, "text/html; charset=utf-8", readFileSync(page));
      case "/email_editor.js":
        return send(
          res,
          200,
          "text/javascript; charset=utf-8",
          readFileSync(bundle),
        );
      case "/__isonim/hmr":
        res.writeHead(200, {
          "content-type": "text/event-stream",
          "cache-control": "no-store",
          connection: "keep-alive",
        });
        res.write(": connected\n\n");
        clients.add(res);
        req.on("close", () => clients.delete(res));
        return;
      default:
        return send(res, 404, "text/plain", "not found\n");
    }
  }

  const server: Server = createServer((req, res) => {
    try {
      handle(req, res);
    } catch (e: unknown) {
      if (!res.headersSent) send(res, 500, "text/plain", `${String(e)}\n`);
    }
  });
  await new Promise<void>((done, fail) => {
    server.once("error", fail);
    server.listen(o.port, "127.0.0.1", () => done());
  });

  const watchers: FSWatcher[] = [];
  let timer: NodeJS.Timeout | null = null;
  if (o.watch) {
    for (const d of ["src", "examples"]) {
      const dir = join(o.root, d);
      if (!existsSync(dir)) continue;
      watchers.push(
        watch(dir, { recursive: true }, (_event, file) => {
          if (closed) return;
          if (file !== null && /(^|[/\\])\.|~$|\.swp$/.test(String(file)))
            return;
          if (timer !== null) clearTimeout(timer);
          timer = setTimeout(() => {
            timer = null;
            say(
              `email-editor: ${join(d, String(file ?? ""))} changed, rebuilding`,
            );
            build();
          }, o.debounceMs);
        }),
      );
    }
  }

  const { port } = server.address() as AddressInfo;
  return {
    url: `http://127.0.0.1:${port}/`,
    async close(): Promise<void> {
      closed = true;
      if (timer !== null) clearTimeout(timer);
      for (const w of watchers) w.close();
      for (const c of children) c.kill("SIGTERM");
      for (const c of clients) c.end();
      clients.clear();
      server.closeAllConnections();
      await new Promise<void>((done) => server.close(() => done()));
    },
  };
}

const USAGE = `usage: node tools/editor/serve.ts [--port N] [--no-watch]

Serves the reference email editor (examples/editor/, built by
\`just email-editor-build\` into build/email-editor/) on
http://127.0.0.1:4620/ (--port N; 0 picks a free port). A change under src/
or examples/ rebuilds the bundle and the open editor loads it in place,
keeping the selected story; --no-watch serves the bundle as built. Stop it
with Ctrl-C.
`;

async function main(): Promise<number> {
  const o = defaultOptions();
  o.log = (line) => process.stdout.write(`${line}\n`);
  const args = process.argv.slice(2);
  for (let i = 0; i < args.length; i++) {
    const a = args[i];
    switch (a) {
      case "--help":
        process.stdout.write(USAGE);
        return 0;
      case "--port": {
        const v = args[++i];
        if (v === undefined) throw new Error("--port needs a value");
        o.port = Number(v);
        break;
      }
      case "--no-watch":
        o.watch = false;
        break;
      default:
        process.stderr.write(`email-editor: unknown argument ${a}\n${USAGE}`);
        return 2;
    }
  }
  if (!Number.isInteger(o.port) || o.port < 0 || o.port > 65535) {
    process.stderr.write("email-editor: bad --port\n");
    return 2;
  }
  const server = await startEditorServer(o);
  process.stdout.write(`email-editor: ${server.url}\n`);
  await new Promise<void>((done) => {
    const stop = (): void => {
      process.off("SIGINT", stop);
      process.off("SIGTERM", stop);
      void server.close().then(done);
    };
    process.on("SIGINT", stop);
    process.on("SIGTERM", stop);
  });
  return 0;
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? "").href)
  process.exit(await main());
