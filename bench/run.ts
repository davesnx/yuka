import { createServer } from "node:http";
import { readdirSync, readFileSync, statSync } from "node:fs";
import { join, extname } from "node:path";
import { setTimeout as wait } from "node:timers/promises";
import { chromium } from "playwright-core";
import { listen } from "./lib.ts";

const out = process.argv[2] ?? "_build/default/bench/out";
const imports = Object.fromEntries(readdirSync(join(out, "node_modules")).map((p) => [`${p}/`, `/out/node_modules/${p}/`]));

const page = `<!doctype html><html><head><meta charset="utf-8"><title>bench</title>
<script type="importmap">${JSON.stringify({ imports })}</script></head>
<body><script type="module" src="/out/bench/bench.js"></script></body></html>`;

const server = createServer((req, res) => {
  const url = (req.url ?? "/").replace(/\?.*/, "");
  if (url === "/") {
    res.writeHead(200, { "content-type": "text/html" });
    res.end(page);
    return;
  }
  const file = join(out, url.replace(/^\/out\//, ""));
  try {
    if (!statSync(file).isFile()) throw new Error("not a file");
    res.writeHead(200, { "content-type": extname(file) === ".js" ? "text/javascript" : "text/plain" });
    res.end(readFileSync(file));
  } catch {
    res.writeHead(404);
    res.end("not found");
  }
});

const port = await listen(server);

const browser = await chromium.launch();
const tab = await browser.newPage();
const done = new Promise<void>((resolve) => {
  tab.on("console", (message) => {
    const text = message.text();
    console.log(text);
    if (text === "DONE") resolve();
  });
  tab.on("pageerror", (error) => {
    console.log("PAGE ERROR " + error.message);
    resolve();
  });
});
await tab.goto(`http://127.0.0.1:${port}/`);
await Promise.race([done, wait(120_000)]);
console.log("browser: " + browser.version());
await browser.close();
server.close();
