import { build } from "esbuild";
import { resolve } from "node:path";

const root = resolve(import.meta.dirname, "../..");
const entry = resolve(root, process.argv[2]!);
const r = await build({
  entryPoints: [entry],
  bundle: true,
  minify: true,
  format: "esm",
  splitting: true,
  outdir: resolve(import.meta.dirname, "out/closure"),
  define: { __YUKA_DEV__: "false" },
  write: false,
  metafile: true,
  logLevel: "error",
});
const inputs = r.metafile.inputs;
const start = Object.keys(inputs).find((k) => resolve(root, k) === entry)!;
const seen = new Map<string, string>();
const queue = [start];
seen.set(start, "");
while (queue.length > 0) {
  const k = queue.shift()!;
  for (const i of inputs[k]!.imports)
    if (i.kind === "import-statement" && !seen.has(i.path)) {
      seen.set(i.path, k);
      queue.push(i.path);
    }
}
const short = (p: string) => p.replace(/^.*node_modules\//, "");
for (const m of process.argv.slice(3)) {
  const k = [...seen.keys()].find((p) => p.endsWith(m));
  if (!k) {
    console.log(`${m}: not reached statically from the entry`);
    continue;
  }
  const path = [];
  for (let p: string | undefined = k; p; p = seen.get(p) || undefined) path.unshift(short(p));
  console.log(`${m}: ${path.join(" -> ")}`);
}
