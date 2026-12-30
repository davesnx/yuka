import { spawn, execFileSync } from "node:child_process";
import { request as httpRequest } from "node:http";
import { randomBytes } from "node:crypto";
import { existsSync, mkdirSync, readdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { cpus, loadavg, platform } from "node:os";
import { createInterface } from "node:readline";
import type { Socket } from "node:net";
import { parseArgs } from "node:util";

const { values: options } = parseArgs({
  options: {
    "build-dir": { type: "string", default: process.env.BUILD_DIR ?? "_build" },
    duration: { type: "string", default: "3600" },
    warmup: { type: "string", default: "300" },
    interval: { type: "string", default: "10" },
    port: { type: "string", default: "8230" },
    ssr: { type: "string", default: "16" },
    nav: { type: "string", default: "8" },
    actions: { type: "string", default: "4" },
    sockets: { type: "string", default: "8" },
    hold: { type: "string", default: "1000" },
    pause: { type: "string", default: "10" },
    "close-wait": { type: "string", default: "5000" },
    "skip-publish": { type: "boolean", default: false },
    "max-growth": { type: "string", default: "10" },
    "max-fd-growth": { type: "string", default: "20" },
    "max-drop": { type: "string", default: "30" },
    "max-errors": { type: "string", default: "0" },
    out: { type: "string" },
  },
});

function count(name: keyof typeof options, min: number): number {
  const n = Number(options[name]);
  if (!Number.isFinite(n) || n < min) throw new Error(`--${name} must be a number >= ${min}, got ${String(options[name])}`);
  return n;
}

const duration = count("duration", 1);
const warmup = count("warmup", 0);
const interval = count("interval", 1);
const hold = count("hold", 0);
const pause = count("pause", 0);
const closeWait = count("close-wait", 0);
const limits = { growth: count("max-growth", 0), fds: count("max-fd-growth", 0), drop: count("max-drop", 0), errors: count("max-errors", 0) };
const pools = { ssr: count("ssr", 0), nav: count("nav", 0), action: count("actions", 0), live: count("sockets", 0) };
if ((duration - warmup) / interval < 6) throw new Error("the run after warm-up must hold at least 6 samples: raise --duration or lower --warmup or --interval");

const buildDir = resolve(options["build-dir"]);
const server = join(buildDir, "default/demo/server/demo_server.exe");
const outDir = options.out ?? join(buildDir, "soak");
const base = `http://127.0.0.1:${options.port}`;
const issues = Array.from({ length: 20 }, (_, i) => `YUK-${i + 1}`);
const statuses = ["Todo", "In_progress", "Backlog"];
const wait = (ms: number) => new Promise<void>((r) => setTimeout(r, ms));
const pick = <T>(xs: T[], i: number): T => xs[i % xs.length];

if (!existsSync(server)) throw new Error(`${server} not found: run make demo-build`);

type Kind = keyof typeof pools;
const done: Record<Kind, number> = { ssr: 0, nav: 0, action: 0, live: 0 };
let errors = 0;
let serverErrors = 0;
let unansweredCloses = 0;
const serverCloses: Record<number, number> = {};
let liveMessages = 0;
const errorSamples = new Map<string, number>();
let running = true;

function fail(kind: string, message: string) {
  errors++;
  const key = `${kind}: ${message.slice(0, 200)}`;
  errorSamples.set(key, (errorSamples.get(key) ?? 0) + 1);
}

async function get(path: string, headers: Record<string, string> = {}): Promise<{ status: number; body: string; cookie: string }> {
  const r = await fetch(base + path, { headers, signal: AbortSignal.timeout(30_000), redirect: "manual" });
  const body = await r.text();
  return { status: r.status, body, cookie: r.headers.getSetCookie().map((c) => c.split(";")[0]).join("; ") };
}

async function post(path: string, type: string, body: string): Promise<{ status: number; body: string }> {
  const r = await fetch(base + path, {
    method: "POST",
    headers: { "content-type": type, origin: base },
    body,
    signal: AbortSignal.timeout(30_000),
    redirect: "manual",
  });
  return { status: r.status, body: await r.text() };
}

type Check = (status: number, body: string) => string | null;
const page: Check = (s, b) => (s !== 200 ? `status ${s}` : !b.includes("</html>") ? "no </html>" : b.includes("Could not load") ? "an Await failed" : null);
const answer: Check = (s, b) => (s !== 200 ? `status ${s}` : b.includes("<!DOCTYPE") ? "a full page for Yuka-Navigate" : null);
const ok: Check = (s, b) => (s !== 200 ? `status ${s} ${b.slice(0, 120)}` : b.startsWith('{"ok":') ? null : `no ok: ${b.slice(0, 120)}`);
const refused: Check = (s, b) => (s !== 422 ? `status ${s}` : b.includes("Title is required") ? null : "no field error");

const steps: Record<Exclude<Kind, "live">, ((i: number) => Promise<[number, string, Check]>)[]> = {
  ssr: [async (i) => { const r = await get(`/issue/${pick(issues, i)}`); return [r.status, r.body, page]; }],
  nav: [
    async (i) => { const r = await get(pick(["/", "/my", "/insights", "/report"], i), { "yuka-navigate": "L0" }); return [r.status, r.body, answer]; },
    async (i) => { const r = await get(`/issue/${pick(issues, i)}`, { "yuka-navigate": "L0" }); return [r.status, r.body, answer]; },
    async (i) => { const r = await get(`/issue/${pick(issues, i)}`, { "yuka-navigate": "L0", "yuka-overlay": "1" }); return [r.status, r.body, answer]; },
  ],
  action: [
    async () => { const r = await post("/_yuka/action/labels", "application/json", '"Yuka"'); return [r.status, r.body, ok]; },
    ...(options["skip-publish"]
      ? []
      : [
          async (i: number): Promise<[number, string, Check]> => {
            const r = await post("/_yuka/action/update_issue", "application/json", JSON.stringify({ id: pick(issues, i), status: pick(statuses, i >> 2), priority: null }));
            return [r.status, r.body, ok];
          },
        ]),
    async () => {
      const r = await post("/new", "application/x-www-form-urlencoded", "_yuka_action=create_issue&workspace=yuka&title=&description=&status=todo&priority=low");
      return [r.status, r.body, refused];
    },
  ],
};

async function httpLoop(kind: Exclude<Kind, "live">, seed: number) {
  const list = steps[kind];
  for (let i = seed; running; i++) {
    try {
      const [status, body, check] = await pick(list, i)(i);
      const problem = check(status, body);
      if (problem === null) done[kind]++;
      else fail(kind, problem);
      await wait(pause);
    } catch (e) {
      fail(kind, String(e));
      await wait(100);
    }
  }
}

function frame(opcode: number, payload: Buffer): Buffer {
  const mask = randomBytes(4);
  const n = payload.length;
  const head = n < 126 ? Buffer.from([0x80 | opcode, 0x80 | n]) : Buffer.from([0x80 | opcode, 0x80 | 126, n >> 8, n & 0xff]);
  const body = Buffer.from(payload.map((b, i) => b ^ mask[i & 3]));
  return Buffer.concat([head, mask, body]);
}

interface Live {
  send: (value: unknown) => void;
  next: () => Promise<{ opcode: number; text: string }>;
  drop: () => number;
  close: () => Promise<boolean>;
}

function connect(cookie: string): Promise<Live> {
  return new Promise((ok, no) => {
    const req = httpRequest(base + "/_yuka/live", {
      headers: {
        connection: "Upgrade",
        upgrade: "websocket",
        "sec-websocket-version": "13",
        "sec-websocket-key": randomBytes(16).toString("base64"),
        origin: base,
        cookie,
      },
      timeout: 30_000,
    });
    req.on("response", (r) => no(new Error(`live socket answered ${r.statusCode}`)));
    req.on("timeout", () => req.destroy(new Error("live socket upgrade timed out")));
    req.on("error", no);
    req.on("upgrade", (_res, socket: Socket, head: Buffer) => {
      let buffer = head;
      const queue: { opcode: number; text: string }[] = [];
      const waiters: { ok: (m: { opcode: number; text: string }) => void; no: (e: Error) => void }[] = [];
      let ended: Error | null = null;
      let closed: (answered: boolean) => void = () => {};
      const answer = new Promise<boolean>((r) => { closed = r; });
      const parse = () => {
        for (;;) {
          if (buffer.length < 2) return;
          let n = buffer[1] & 0x7f;
          let at = 2;
          if (n === 126) { if (buffer.length < 4) return; n = buffer.readUInt16BE(2); at = 4; }
          else if (n === 127) { if (buffer.length < 10) return; n = Number(buffer.readBigUInt64BE(2)); at = 10; }
          if (buffer.length < at + n) return;
          const opcode = buffer[0] & 0x0f;
          const payload = buffer.subarray(at, at + n);
          buffer = buffer.subarray(at + n);
          if (opcode === 8) {
            const code = payload.length >= 2 ? payload.readUInt16BE(0) : 1005;
            serverCloses[code] = (serverCloses[code] ?? 0) + 1;
            closed(true);
            end(new Error(`live socket closed by the server with ${code}`));
            continue;
          }
          if (opcode !== 1) continue;
          const m = { opcode, text: payload.toString("utf8") };
          const w = waiters.shift();
          if (w) w.ok(m); else queue.push(m);
        }
      };
      const end = (e: Error) => { ended ??= e; for (const w of waiters.splice(0)) w.no(ended); };
      socket.on("data", (d: Buffer) => { buffer = Buffer.concat([buffer, d]); parse(); });
      socket.on("close", () => { closed(false); end(new Error("live socket closed")); });
      socket.on("error", (e) => end(e));
      parse();
      ok({
        send: (value) => socket.write(frame(1, Buffer.from(JSON.stringify(value)))),
        drop: () => queue.splice(0).length,
        next: () => {
          const m = queue.shift();
          if (m) return Promise.resolve(m);
          if (ended) return Promise.reject(ended);
          return new Promise((ok, no) => {
            const timer = setTimeout(() => no(new Error("no live message in 30 s")), 30_000);
            waiters.push({ ok: (m) => { clearTimeout(timer); ok(m); }, no: (e) => { clearTimeout(timer); no(e); } });
          });
        },
        close: async () => {
          socket.write(frame(8, Buffer.from([0x03, 0xe8])));
          const answered = await Promise.race([answer, wait(closeWait).then(() => false)]);
          socket.destroy();
          return answered;
        },
      });
    });
    req.end();
  });
}

const closing = new Set<Promise<void>>();

async function liveLoop(seed: number) {
  await wait(((seed / 5) * (hold + 300)) / Math.max(1, pools.live));
  for (let i = seed; running; i++) {
    try {
      const token = await get("/_yuka/csrf", { origin: base });
      if (token.status !== 200 || token.cookie === "") throw new Error(`csrf status ${token.status}, cookie "${token.cookie}"`);
      const live = await connect(token.cookie);
      try {
        live.send({ t: "hello", v: 1, csrf: (JSON.parse(token.body) as { csrf: string }).csrf });
        const hello = JSON.parse((await live.next()).text) as { t: string };
        if (hello.t !== "hello") throw new Error(`expected hello, got ${hello.t}`);
        live.send({ t: "sub", id: 1, topic: "issue", key: pick(issues, i) });
        live.send({ t: "sub", id: 2, topic: "issues", key: { workspace: "Yuka", view: pick(["All", "Mine"], i) } });
        const states = new Set<number>();
        while (states.size < 2) {
          const m = JSON.parse((await live.next()).text) as { t: string; id: number };
          if (m.t === "state" || m.t === "resumed") states.add(m.id);
          else if (m.t !== "patch") throw new Error(`unexpected ${m.t}`);
        }
        await wait(hold);
        liveMessages += live.drop();
        live.send({ t: "unsub", id: 1 });
      } finally {
        const c: Promise<void> = live.close().then((answered) => { if (!answered) unansweredCloses++; });
        closing.add(c);
        void c.finally(() => closing.delete(c));
      }
      done.live++;
      await wait(pause);
    } catch (e) {
      fail("live", String(e));
      await wait(100);
    }
  }
}

function rssKb(pid: number): number {
  if (platform() === "linux") {
    const m = /^VmRSS:\s+(\d+) kB/m.exec(readFileSync(`/proc/${pid}/status`, "utf8"));
    if (m === null) throw new Error(`no VmRSS for ${pid}`);
    return Number(m[1]);
  }
  return Number(execFileSync("ps", ["-o", "rss=", "-p", String(pid)], { encoding: "utf8" }).trim());
}

const fdCount = (pid: number): number | null => (platform() === "linux" ? readdirSync(`/proc/${pid}/fd`).length : null);

interface Sample { t: number; rssMb: number; fds: number | null; http: number; live: number; ssr: number; nav: number; action: number; errors: number; load: number }

const median = (xs: number[]) => { const s = [...xs].sort((a, b) => a - b); const m = s.length >> 1; return s.length % 2 === 1 ? s[m] : (s[m - 1] + s[m]) / 2; };

function slope(points: [number, number][]): number {
  const n = points.length;
  const mx = points.reduce((s, [x]) => s + x, 0) / n;
  const my = points.reduce((s, [, y]) => s + y, 0) / n;
  const num = points.reduce((s, [x, y]) => s + (x - mx) * (y - my), 0);
  const den = points.reduce((s, [x]) => s + (x - mx) ** 2, 0);
  return den === 0 ? 0 : num / den;
}

const child = spawn(server, ["--port", options.port, "--interface", "127.0.0.1"], { stdio: ["ignore", "ignore", "pipe"] });
const pid = child.pid;
if (pid === undefined) throw new Error(`cannot start ${server}`);
const serverErrorLines: string[] = [];
createInterface({ input: child.stderr! }).on("line", (line) => {
  if (/\bERROR\b/.test(line)) { serverErrors++; if (serverErrorLines.length < 10) serverErrorLines.push(line); }
});
let exited: number | null = null;
child.on("exit", (code, signal) => { exited = code ?? (signal === null ? -1 : 128); running = false; });

for (let i = 0; ; i++) {
  if (exited !== null) throw new Error(`demo_server exited with ${exited}`);
  const up = await fetch(base + "/").then((r) => r.ok, () => false);
  if (up) break;
  if (i > 300) throw new Error("demo_server did not start");
  await wait(100);
}

const started = Date.now();
console.error(`soak: pid ${pid}, ${duration} s (warm-up ${warmup} s), sample every ${interval} s; loops: ${JSON.stringify(pools)}${options["skip-publish"] ? "; no update_issue, so no live publishes" : ""}`);
const loops: Promise<void>[] = [];
for (const kind of ["ssr", "nav", "action"] as const) for (let i = 0; i < pools[kind]; i++) loops.push(httpLoop(kind, i * 7));
for (let i = 0; i < pools.live; i++) loops.push(liveLoop(i * 5));

mkdirSync(outDir, { recursive: true });
const csv = join(outDir, "samples.csv");
const header = "t,rss_mb,fds,http_rps,live_per_s,ssr_rps,nav_rps,action_rps,errors,load1";
const lines = [header];
writeFileSync(csv, header + "\n");
const samples: Sample[] = [];
let last = { ...done, errors: 0, at: started };
while (running && Date.now() - started < duration * 1000) {
  await wait(Math.max(0, started + (samples.length + 1) * interval * 1000 - Date.now()));
  if (exited !== null) break;
  const now = Date.now();
  const dt = (now - last.at) / 1000;
  const rate = (k: Kind) => (done[k] - last[k]) / dt;
  const s: Sample = {
    t: Math.round((now - started) / 1000),
    rssMb: rssKb(pid) / 1024,
    fds: fdCount(pid),
    http: rate("ssr") + rate("nav") + rate("action"),
    live: rate("live"),
    ssr: rate("ssr"),
    nav: rate("nav"),
    action: rate("action"),
    errors: errors - last.errors,
    load: loadavg()[0],
  };
  last = { ...done, errors, at: now };
  samples.push(s);
  const row = [s.t, s.rssMb.toFixed(1), s.fds ?? "", s.http.toFixed(1), s.live.toFixed(2), s.ssr.toFixed(1), s.nav.toFixed(1), s.action.toFixed(1), s.errors, s.load.toFixed(1)].join(",");
  lines.push(row);
  writeFileSync(csv, lines.join("\n") + "\n");
  console.error(`${String(s.t).padStart(5)} s  rss ${s.rssMb.toFixed(1)} MB  fds ${s.fds ?? "-"}  http ${s.http.toFixed(0)}/s  live ${s.live.toFixed(1)}/s  errors ${errors}  load ${s.load.toFixed(0)}`);
}
running = false;
const earlyExit = exited;
await Promise.race([Promise.all([...loops, ...closing]), wait(35_000)]);
child.kill();
await Promise.race([new Promise((r) => child.once("exit", r)), wait(5000)]);
const stuck = child.exitCode === null && child.signalCode === null;
if (stuck) child.kill("SIGKILL");

const failures: string[] = [];
const after = samples.filter((s) => s.t > warmup);
const window = Math.max(3, Math.floor(after.length / 10));
const first = after.slice(0, window);
const lastWindow = after.slice(-window);
const med = (xs: Sample[], f: (s: Sample) => number) => median(xs.map(f));
const rss = { start: med(first, (s) => s.rssMb), end: med(lastWindow, (s) => s.rssMb), min: Math.min(...after.map((s) => s.rssMb)), max: Math.max(...after.map((s) => s.rssMb)) };
const growth = ((rss.end - rss.start) / rss.start) * 100;
const mbPerHour = slope(after.map((s) => [s.t / 3600, s.rssMb]));
const fds = first[0]?.fds === null ? null : { start: med(first, (s) => s.fds ?? 0), end: med(lastWindow, (s) => s.fds ?? 0) };
const mean = (xs: Sample[], f: (s: Sample) => number) => xs.reduce((sum, s) => sum + f(s), 0) / xs.length;
const http = { start: mean(first, (s) => s.http), end: mean(lastWindow, (s) => s.http) };
const live = { start: mean(first, (s) => s.live), end: mean(lastWindow, (s) => s.live) };
const drop = (r: { start: number; end: number }) => (r.start === 0 ? 0 : ((r.start - r.end) / r.start) * 100);

if (stuck) failures.push("demo_server did not stop within 5 s of SIGTERM; killed it");
if (earlyExit !== null) failures.push(`demo_server exited with ${earlyExit} during the run`);
if (after.length < 6) failures.push(`only ${after.length} samples after warm-up`);
if (growth > limits.growth) failures.push(`RSS grew ${growth.toFixed(1)}% after warm-up (limit ${limits.growth}%)`);
if (fds !== null && fds.end - fds.start > limits.fds) failures.push(`open files grew from ${fds.start} to ${fds.end} (limit +${limits.fds})`);
if (drop(http) > limits.drop) failures.push(`HTTP req/s fell ${drop(http).toFixed(1)}% (limit ${limits.drop}%)`);
if (pools.live > 0 && drop(live) > limits.drop) failures.push(`live cycles/s fell ${drop(live).toFixed(1)}% (limit ${limits.drop}%)`);
if (errors > limits.errors) failures.push(`${errors} failed requests or sockets (limit ${limits.errors})`);
if (serverErrors > limits.errors) failures.push(`${serverErrors} ERROR lines in the server log (limit ${limits.errors})`);

const totals = { ...done, liveMessages, unansweredCloses, serverCloses, errors, serverErrors };
const summary = [
  `soak of demo_server${options["skip-publish"] ? " (--skip-publish)" : ""}: ${samples.at(-1)?.t ?? 0} s, warm-up ${warmup} s, ${after.length} samples after it, windows of ${window}; cpu ${cpus()[0]?.model ?? "unknown"} x${cpus().length}`,
  `RSS MB          start ${rss.start.toFixed(1)}  end ${rss.end.toFixed(1)}  growth ${growth.toFixed(1)}%  slope ${mbPerHour.toFixed(2)} MB/h  min ${rss.min.toFixed(1)}  max ${rss.max.toFixed(1)}`,
  fds === null ? "open files      not measured on this platform" : `open files      start ${fds.start}  end ${fds.end}`,
  `HTTP req/s      start ${http.start.toFixed(1)}  end ${http.end.toFixed(1)}  change ${(-drop(http)).toFixed(1)}%`,
  `live cycles/s   start ${live.start.toFixed(2)}  end ${live.end.toFixed(2)}  change ${(-drop(live)).toFixed(1)}%`,
  `done            ssr ${done.ssr}  nav ${done.nav}  action ${done.action}  live ${done.live} (pushed messages ${liveMessages}, closes with no answer ${unansweredCloses}, close frames from the server by code ${JSON.stringify(serverCloses)})`,
  `errors          ${errors} client, ${serverErrors} server log`,
  ...[...errorSamples].slice(0, 10).map(([m, n]) => `  ${n}x ${m}`),
  ...serverErrorLines.map((l) => `  server: ${l}`),
  failures.length === 0 ? "PASS" : `FAIL\n${failures.map((f) => `  ${f}`).join("\n")}`,
];
console.log(summary.join("\n"));
writeFileSync(
  join(outDir, "result.json"),
  JSON.stringify({ date: new Date(started).toISOString(), duration, warmup, interval, pools, hold, pause, closeWait, skipPublish: options["skip-publish"], limits, rss, growth, mbPerHour, fds, http, live, totals, errorSamples: Object.fromEntries(errorSamples), serverErrorLines, failures, samples }, null, 2) + "\n",
);
console.error(`wrote ${csv} and ${join(outDir, "result.json")}`);
process.exit(failures.length === 0 ? 0 : 1);
