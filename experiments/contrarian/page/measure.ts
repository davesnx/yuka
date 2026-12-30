import { build } from "esbuild";
import { resolve, basename } from "node:path";
import { gzipSync, constants } from "node:zlib";

const root = resolve(import.meta.dirname, "../../..");
const nodePaths = [resolve(root, "_build_contra/default/demo/client/out/node_modules")];
for (const f of process.argv.slice(2)) {
  const r = await build({
    entryPoints: [resolve(f)],
    bundle: true,
    minify: true,
    format: "esm",
    splitting: true,
    outdir: resolve(import.meta.dirname, "out", basename(f, ".js")),
    define: { __YUKA_DEV__: "false" },
    nodePaths,
    write: false,
    metafile: true,
    logLevel: "error",
  });
  let raw = 0;
  let gz = 0;
  for (const o of r.outputFiles.filter((o) => o.path.endsWith(".js"))) {
    raw += o.contents.length;
    gz += gzipSync(o.contents, { level: constants.Z_BEST_COMPRESSION }).length;
  }
  console.log(`${basename(f)}: ${r.outputFiles.length} files, ${raw} B, ${gz} B gzip (sum of chunks)`);
  if (process.env.MODULES) {
    const t = new Map<string, number>();
    for (const o of Object.values(r.metafile!.outputs))
      for (const [k, v] of Object.entries(o.inputs)) t.set(k, (t.get(k) ?? 0) + v.bytesInOutput);
    for (const [k, v] of [...t].sort((a, b) => b[1] - a[1]).slice(0, 30))
      console.log(`  ${String(v).padStart(6)} ${k.replace(/.*node_modules\//, "")}`);
  }
}
