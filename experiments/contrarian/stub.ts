import { build, type Plugin } from "esbuild";
import { gzipSync, constants } from "node:zlib";
import { resolve } from "node:path";

const root = resolve(import.meta.dirname, "../..");
const entry = resolve(root, process.argv[2]!);
const stubs: Record<string, string> = {
  url: `export const check = (t, l, n, v) => v, valid_name = () => true, valid_tag = () => true;`,
};
const wanted = process.argv.slice(3);

const plugin: Plugin = {
  name: "stub",
  setup(b) {
    b.onLoad({ filter: /node_modules\/yuka\/url\.js$/ }, () =>
      wanted.includes("url") ? { contents: stubs.url!, loader: "js" } : undefined,
    );
  },
};

const r = await build({
  entryPoints: [entry],
  bundle: true,
  minify: true,
  format: "iife",
  define: { __YUKA_DEV__: "false" },
  write: false,
  plugins: [plugin],
  logLevel: "warning",
});
const bytes = r.outputFiles[0]!.contents;
console.log(`stubbed [${wanted.join(",")}]: ${bytes.length} B ${gzipSync(bytes, { level: constants.Z_BEST_COMPRESSION }).length} B gzip`);
