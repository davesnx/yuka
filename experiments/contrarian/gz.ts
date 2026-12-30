import { readFileSync } from "node:fs";
import { gzipSync, constants } from "node:zlib";

for (const f of process.argv.slice(2)) {
  const b = readFileSync(f);
  const gz = gzipSync(b, { level: constants.Z_BEST_COMPRESSION }).length;
  console.log(`${f.padEnd(40)} ${String(b.length).padStart(7)} B ${String(gz).padStart(6)} B gzip`);
}
