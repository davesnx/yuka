import resolve from "@rollup/plugin-node-resolve";
import { babel } from "@rollup/plugin-babel";
import terser from "@rollup/plugin-terser";

const hydratable = process.env.HYDRATABLE === "1";
const min = process.env.MIN !== "0";
export default {
  input: process.env.ENTRY,
  output: { file: process.env.OUT, format: "iife" },
  plugins: [
    babel({
      babelHelpers: "bundled",
      exclude: "node_modules/**",
      presets: [["solid", { omitNestedClosingTags: true, generate: "dom", hydratable }]],
    }),
    resolve({ extensions: [".js", ".jsx"], exportConditions: ["browser", "solid"] }),
    min && terser({ module: true, compress: { passes: 3 }, mangle: true }),
  ].filter(Boolean),
};
