import { serve } from "./data.js";

const render = (entries) =>
  `<!DOCTYPE html><html><head><meta charset="utf-8"><title>Baseline HTML</title></head><body><table><tbody>${entries
    .map((e) => `<tr><td>${e.id}</td><td>${e.name}</td><td><a href="/server-side-rendered/${e.id}">View →</a></td></tr>`)
    .join("")}</tbody></table></body></html>`;

serve(() => "", {
  "/e18e": render,
  "/e18e-timer": (entries) => new Promise((resolve) => setTimeout(() => resolve(entries), 0)).then(render),
});
