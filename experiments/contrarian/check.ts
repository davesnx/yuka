import { readFileSync } from "node:fs";
import { JSDOM } from "jsdom";

function check(file: string): string[] {
  const dom = new JSDOM(`<!doctype html><div id="main"></div>`, { runScripts: "outside-only" });
  const w = dom.window;
  w.eval(readFileSync(file, "utf8"));
  const d = w.document;
  const click = (el: Element | null) => (el as HTMLElement).click();
  const rows = () => [...d.querySelectorAll("tbody tr")];
  const ids = () => rows().map((r) => r.firstElementChild!.textContent);
  const errors: string[] = [];
  const expect = (cond: boolean, what: string) => cond || errors.push(what);

  click(d.getElementById("run"));
  expect(rows().length === 1000, `run: ${rows().length} rows`);
  const before = ids();
  click(d.getElementById("update"));
  expect(rows()[0]!.querySelector("a")!.textContent!.endsWith(" !!!"), "update row 0");
  expect(!rows()[1]!.querySelector("a")!.textContent!.endsWith(" !!!"), "update row 1 untouched");
  click(d.getElementById("swaprows"));
  const after = ids();
  expect(after[1] === before[998] && after[998] === before[1], "swap");
  click(rows()[5]!.querySelector("td:nth-child(2) a"));
  expect(rows()[5]!.className === "danger" && rows()[4]!.className === "", "select");
  const removed = ids()[3];
  click(rows()[3]!.querySelector("td:nth-child(3) a"));
  expect(rows().length === 999 && !ids().includes(removed), "remove");
  click(d.getElementById("add"));
  expect(rows().length === 1999, `add: ${rows().length}`);
  click(d.getElementById("clear"));
  expect(rows().length === 0, "clear");
  click(d.getElementById("runlots"));
  expect(rows().length === 10000, "runlots");
  return errors;
}

let failed = false;
for (const f of process.argv.slice(2)) {
  const e = check(f);
  console.log(`${f}: ${e.length === 0 ? "ok" : e.join(", ")}`);
  failed ||= e.length > 0;
}
process.exit(failed ? 1 : 0);
