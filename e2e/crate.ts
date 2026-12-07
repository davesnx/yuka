import type { Page } from "/home/me/workplace/davesnx/sancho.dev/node_modules/playwright-core/index.js";

const playwrightPath =
  process.env.PLAYWRIGHT_CORE ??
  "/home/me/workplace/davesnx/sancho.dev/node_modules/playwright-core/index.mjs";
const { chromium } = await import(playwrightPath);

const app = process.argv[2] ?? "http://127.0.0.1:8125/crate";
const base = new URL(app).pathname.replace(/\/$/, "");
const shelf = base || "/";

let failures = 0;
const check = (name: string, ok: boolean, evidence = "") => {
  if (!ok) failures++;
  console.log(`${ok ? "PASS" : "FAIL"}  ${name}${evidence ? "  [" + evidence + "]" : ""}`);
};

const browser = await chromium.launch({ headless: true });
const problems: string[] = [];

const at = (p: Page) => {
  const url = new URL(p.url());
  return url.protocol === "about:" ? p.url() : url.pathname + url.search;
};
const settled = async (p: Page, path: string) => {
  await p.waitForFunction(
    ([path, shelf]) =>
      location.pathname + location.search === path &&
      !!document.querySelector(location.pathname === shelf ? ".grid" : ".album") &&
      !document.querySelector(".progress.on") &&
      !document.documentElement.hasAttribute("data-yuka-nav") &&
      [...document.querySelectorAll("yuka-island")].every((i) => (i as any).__yuka_started),
    [path, shelf],
    { timeout: 5000 },
  );
};
const open = async (p: Page, path: string) => {
  await p.goto(new URL(path, app).href);
  await settled(p, path);
};
const click = async (p: Page, selector: string, path: string) => {
  await p.locator(selector).click();
  await settled(p, path);
};
const back = async (p: Page, path: string) => {
  await p.evaluate(() => history.back());
  await settled(p, path);
};
const index = (p: Page) => p.evaluate(() => (window as any).navigation.currentEntry.index as number);
const album = (id: number) => `${base}/album/${id}`;
const card = (id: number) => `.card[href="${album(id)}"]`;

const scenario = async (name: string, run: (p: Page) => Promise<void>) => {
  const ctx = await browser.newContext({ viewport: { width: 900, height: 500 } });
  const p: Page = await ctx.newPage();
  p.on("console", (m) => m.type() === "error" && problems.push(m.text()));
  p.on("pageerror", (e) => problems.push(String(e)));
  try {
    await run(p);
  } catch (e) {
    check(name, false, `at ${at(p)}: ${String((e as Error).message).split("\n")[0]}`);
  }
  await ctx.close();
};
const allRecords = async (p: Page, name: string, path: string, entry: number) => {
  await click(p, "a.back", path);
  const now = await index(p);
  check(name, now === entry, `at ${at(p)}, entry ${now}, expected ${entry}`);
};

await scenario("c1 direct album, shelf, Back, All records shows the shelf", async (p) => {
  await open(p, album(3));
  await click(p, ".brand", shelf);
  await back(p, album(3));
  await allRecords(p, "c1 direct album, shelf, Back, All records shows the shelf", shelf, 1);
});

const fromShelf = async (p: Page, name: string, leave: (p: Page) => Promise<void>) => {
  await open(p, shelf);
  await click(p, ".tab:has-text('Jazz')", `${shelf}?genre=Jazz`);
  const id = Number((await p.locator(".card").last().getAttribute("href"))!.split("/").pop());
  await p.locator(card(id)).scrollIntoViewIfNeeded();
  const y = await p.evaluate(() => scrollY);
  await click(p, card(id), album(id));
  await leave(p);
  await allRecords(p, name, `${shelf}?genre=Jazz`, 1);
  const after = await p.evaluate(() => scrollY);
  check(`${name}, with its scroll`, y > 0 && Math.abs(after - y) <= 2, `before ${y}, after ${after}`);
};

await scenario("c2 shelf, album, All records goes back to the genre", (p) =>
  fromShelf(p, "c2 shelf, album, All records goes back to the genre", async () => {}),
);

await scenario("c3 shelf, album, Next, arrow key, track, All records goes back to the genre", (p) =>
  fromShelf(p, "c3 shelf, album, Next, arrow key, track, All records goes back to the genre", async (p) => {
    const next = (await p.locator(".neighbour").last().getAttribute("href"))!;
    await click(p, ".neighbour >> nth=1", next);
    const after = (await p.locator(".neighbour").last().getAttribute("href"))!;
    await p.keyboard.press("ArrowRight");
    await settled(p, after);
    await click(p, ".track >> nth=0", `${after}?track=1`);
  }),
);

await scenario("c4 direct album, shelf, record, Back, Back, All records shows the shelf", async (p) => {
  await open(p, album(3));
  await click(p, ".brand", shelf);
  await click(p, card(5), album(5));
  await back(p, shelf);
  await back(p, album(3));
  await allRecords(p, "c4 direct album, shelf, record, Back, Back, All records shows the shelf", shelf, 1);
});

await scenario("c5 shelf, album, reload, All records goes back to the genre", (p) =>
  fromShelf(p, "c5 shelf, album, reload, All records goes back to the genre", async (p) => {
    const path = at(p);
    await p.reload();
    await settled(p, path);
  }),
);

await scenario("c6 direct album, reload, All records shows the shelf", async (p) => {
  await open(p, album(3));
  await p.reload();
  await settled(p, album(3));
  await allRecords(p, "c6 direct album, reload, All records shows the shelf", shelf, 1);
});

await scenario("c7 without the Navigation API, All records shows the shelf", async (p) => {
  await p.addInitScript(() => Object.defineProperty(window, "navigation", { value: undefined }));
  await open(p, `${shelf}?genre=Jazz`);
  await p.locator(".card").first().click();
  await p.waitForSelector(".album");
  await click(p, "a.back", shelf);
  check("c7 without the Navigation API, All records shows the shelf", at(p) === shelf, at(p));
});

check("c8 no console errors or page errors", problems.length === 0, problems.join(" | "));

await browser.close();
console.log(failures === 0 ? "\nCRATE ALL PASS" : `\n${failures} FAILED (crate)`);
process.exit(failures === 0 ? 0 : 1);
