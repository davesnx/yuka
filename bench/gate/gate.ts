import { existsSync } from "node:fs";
import { join, resolve } from "node:path";
import { parseArgs } from "node:util";
import { z } from "zod";
import { readJson } from "../lib.ts";

const { values: options } = parseArgs({
  options: {
    "build-dir": { type: "string", default: process.env.BUILD_DIR ?? "_build" },
    limits: { type: "string", default: "bench/gate/limits.json" },
    keyed: { type: "string" },
    ssr: { type: "string" },
    pages: { type: "string" },
    checks: { type: "string", default: "keyed,ssr,pages" },
  },
});

const Limits = z.object({
  keyed: z.object({ max_yuka_solid_ratio: z.number() }),
  ssr: z.object({ candidate: z.string(), min_ratio: z.record(z.string(), z.number()) }),
  pages: z.object({ max_lcp_ratio: z.number(), max_tbt_over_plain_ms: z.number(), max_js_raw: z.record(z.string(), z.number()) }),
});
const KeyedResult = z.object({ runs: z.number(), yukaSolidRatio: z.number().nullable() });
const SsrResult = z.object({
  results: z.array(z.object({ name: z.string(), rps: z.number(), rounds: z.array(z.object({ errors: z.number() })) })),
  skipped: z.array(z.string()),
});
const Timing = z.object({ lcp: z.number(), tbt: z.number() });
const PagesResult = z.object({
  pages: z.array(z.object({ path: z.string(), js: z.object({ total: z.object({ raw: z.number() }) }), page: Timing, plain: Timing })),
  zeroJs: z.array(z.object({ path: z.string(), ok: z.boolean(), bytes: z.number().nullable() })),
});

const root = resolve(import.meta.dirname, "../..");
const buildDir = resolve(root, options["build-dir"]);
const limits = readJson(Limits, resolve(root, options.limits));
const paths = {
  keyed: options.keyed ?? join(buildDir, "bench-keyed/result.json"),
  ssr: options.ssr ?? join(buildDir, "bench-ssr/result.json"),
  pages: options.pages ?? join(buildDir, "measure-pages/result.json"),
};

const checks = options.checks.split(",");
for (const c of checks) if (!(c in paths)) throw new Error(`unknown check ${c}; known: ${Object.keys(paths).join(", ")}`);

let failed = false;
const report = (status: "PASS" | "FAIL" | "SKIP", text: string) => {
  if (status === "FAIL") failed = true;
  console.log(`${status}  ${text}`);
};
const check = (ok: boolean, text: string) => report(ok ? "PASS" : "FAIL", text);

function gate<T>(name: keyof typeof paths, schema: z.ZodType<T>, verify: (result: T) => void): void {
  if (!checks.includes(name)) return;
  if (existsSync(paths[name])) verify(readJson(schema, paths[name]));
  else report("FAIL", `${name}: ${paths[name]} not found`);
}

gate("keyed", KeyedResult, (keyed) => {
  const ratio = keyed.yukaSolidRatio;
  const max = limits.keyed.max_yuka_solid_ratio;
  check(ratio !== null && ratio <= max, `keyed: yuka/solid weighted ratio ${ratio?.toFixed(3) ?? "missing"} <= ${max} (${keyed.runs} runs)`);
});

gate("ssr", SsrResult, (ssr) => {
  const rps = (name: string) => ssr.results.find((r) => r.name === name)?.rps;
  const own = rps(limits.ssr.candidate);
  const errors = (name: string) => ssr.results.find((r) => r.name === name)?.rounds.reduce((sum, r) => sum + r.errors, 0) ?? 0;
  check(errors(limits.ssr.candidate) === 0, `ssr: ${limits.ssr.candidate} request errors ${errors(limits.ssr.candidate)} = 0`);
  for (const [reference, min] of Object.entries(limits.ssr.min_ratio)) {
    if (ssr.skipped.includes(reference)) {
      report("SKIP", `ssr: ${reference} was not built`);
      continue;
    }
    check(errors(reference) === 0, `ssr: ${reference} request errors ${errors(reference)} = 0`);
    const other = rps(reference);
    const ratio = own !== undefined && other !== undefined ? own / other : undefined;
    check(ratio !== undefined && ratio >= min, `ssr: ${limits.ssr.candidate}/${reference} req/s ${ratio?.toFixed(3) ?? "missing"} >= ${min}`);
  }
});

gate("pages", PagesResult, (pages) => {
  for (const z of pages.zeroJs) check(z.ok, `pages: 0 bytes of JavaScript files on ${z.path} (${z.bytes})`);
  const p = limits.pages;
  for (const path of Object.keys(p.max_js_raw))
    if (!pages.pages.some((r) => r.path === path)) report("FAIL", `pages: ${path} was not measured`);
  for (const r of pages.pages) {
    const max = p.max_js_raw[r.path];
    check(max !== undefined && r.js.total.raw <= max, `pages: ${r.path} JavaScript ${r.js.total.raw} bytes <= ${max ?? "no limit recorded"}`);
    const tbt = r.page.tbt - r.plain.tbt;
    check(tbt <= p.max_tbt_over_plain_ms, `pages: ${r.path} TBT ${r.page.tbt.toFixed(0)} ms, plain HTML ${r.plain.tbt.toFixed(0)} ms, over by ${tbt.toFixed(0)} <= ${p.max_tbt_over_plain_ms}`);
    const lcp = r.page.lcp / r.plain.lcp;
    check(lcp <= p.max_lcp_ratio, `pages: ${r.path} LCP ${r.page.lcp.toFixed(0)} ms / plain HTML ${r.plain.lcp.toFixed(0)} ms = ${lcp.toFixed(2)} <= ${p.max_lcp_ratio}`);
  }
});

process.exitCode = failed ? 1 : 0;
