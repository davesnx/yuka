import { existsSync, readFileSync } from "node:fs";
import { join, resolve } from "node:path";
import { parseArgs } from "node:util";

const { values: options } = parseArgs({
  options: {
    "build-dir": { type: "string", default: process.env.BUILD_DIR ?? "_build" },
    limits: { type: "string", default: "bench/gate/limits.json" },
    keyed: { type: "string" },
    ssr: { type: "string" },
    pages: { type: "string" },
  },
});

interface Limits {
  keyed: { max_yuka_solid_ratio: number };
  ssr: { candidate: string; max_drop: number; baseline: Record<string, number> };
  pages: { max_tbt_ms: number; max_lcp_over_plain_ms: number; max_lcp_over_plain_ratio: number };
}

const root = resolve(import.meta.dirname, "../..");
const buildDir = resolve(root, options["build-dir"]!);
const limits: Limits = JSON.parse(readFileSync(resolve(root, options.limits!), "utf8"));
const paths = {
  keyed: options.keyed ?? join(buildDir, "bench-keyed/result.json"),
  ssr: options.ssr ?? join(buildDir, "bench-ssr/result.json"),
  pages: options.pages ?? join(buildDir, "measure-pages/result.json"),
};

const lines: string[] = [];
let failed = false;
const check = (ok: boolean, text: string) => {
  if (!ok) failed = true;
  lines.push(`${ok ? "PASS" : "FAIL"}  ${text}`);
};
const read = (name: keyof typeof paths) => {
  const path = paths[name];
  if (!existsSync(path)) {
    check(false, `${name}: ${path} not found`);
    return undefined;
  }
  return JSON.parse(readFileSync(path, "utf8"));
};

const keyed = read("keyed");
if (keyed !== undefined) {
  const ratio: number | null = keyed.yukaSolidRatio;
  check(
    ratio !== null && ratio <= limits.keyed.max_yuka_solid_ratio,
    `keyed: yuka/solid ${ratio?.toFixed(3) ?? "missing"} <= ${limits.keyed.max_yuka_solid_ratio} (${keyed.runs} runs)`,
  );
}

const ssr = read("ssr");
if (ssr !== undefined) {
  const rps = (name: string): number | undefined => ssr.results.find((r: { name: string }) => r.name === name)?.rps;
  const own = rps(limits.ssr.candidate);
  for (const [reference, base] of Object.entries(limits.ssr.baseline)) {
    const other = rps(reference);
    if (ssr.skipped.includes(reference)) {
      lines.push(`SKIP  ssr: ${reference} was not built`);
      continue;
    }
    const ratio = own !== undefined && other !== undefined ? own / other : undefined;
    const floor = base * (1 - limits.ssr.max_drop);
    check(
      ratio !== undefined && ratio >= floor,
      `ssr: ${limits.ssr.candidate}/${reference} req/s ${ratio?.toFixed(3) ?? "missing"} >= ${floor.toFixed(3)} (baseline ${base}, max drop ${limits.ssr.max_drop})`,
    );
  }
}

const pages = read("pages");
if (pages !== undefined) {
  for (const z of pages.zeroJs as { path: string; ok: boolean; bytes: number }[])
    check(z.ok, `pages: 0 bytes of JavaScript on ${z.path} (${z.bytes})`);
  for (const p of pages.pages as { path: string; page: { tbt: number; lcp: number }; plain: { lcp: number } }[]) {
    check(p.page.tbt <= limits.pages.max_tbt_ms, `pages: ${p.path} TBT ${p.page.tbt.toFixed(0)} ms <= ${limits.pages.max_tbt_ms}`);
    const allowed = Math.max(limits.pages.max_lcp_over_plain_ms, p.plain.lcp * (limits.pages.max_lcp_over_plain_ratio - 1));
    const over = p.page.lcp - p.plain.lcp;
    check(over <= allowed, `pages: ${p.path} LCP ${p.page.lcp.toFixed(0)} ms, plain HTML ${p.plain.lcp.toFixed(0)} ms, over by ${over.toFixed(0)} <= ${allowed.toFixed(0)}`);
  }
}

console.log(lines.join("\n"));
process.exitCode = failed ? 1 : 0;
