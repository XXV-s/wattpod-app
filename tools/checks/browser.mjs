// Drives the built web app in the installed Chrome, the way a person would: by what is on screen.
import http from "node:http";
import { mkdirSync, readFileSync, existsSync } from "node:fs";
import { extname, join } from "node:path";
import { fileURLToPath } from "node:url";
import puppeteer from "puppeteer-core";

const root = fileURLToPath(new URL("../..", import.meta.url));
const web = join(root, "app/build/web");
export const shots = join(root, "shots");
mkdirSync(shots, { recursive: true });

const types = { ".html": "text/html", ".js": "text/javascript", ".mjs": "text/javascript", ".json": "application/json", ".wasm": "application/wasm", ".ttf": "font/ttf", ".otf": "font/otf", ".png": "image/png" };
export const PHONE = { width: 390, height: 844, deviceScaleFactor: 3, isMobile: false, hasTouch: false };
export const DESKTOP = { width: 1280, height: 800, deviceScaleFactor: 1 };
export const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

export async function launch() {
  const server = http.createServer((q, s) => {
    const path = join(web, decodeURIComponent(new URL(q.url, "http://x").pathname));
    const file = existsSync(path) && extname(path) ? path : join(web, "index.html");
    s.setHeader("Content-Type", types[extname(file)] ?? "application/octet-stream");
    s.end(readFileSync(file));
  });
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const chrome = process.env.CHROME ?? "C:/Program Files/Google/Chrome/Application/chrome.exe";
  // Uses the graphics chip, as a real browser does. Drawing in software (SOFTWARE_GL=1, for a PC without one)
  // takes so much CPU that it freezes the simulated pod and spoils every timing.
  const browser = await puppeteer.launch({ executablePath: chrome, headless: true, args: process.env.SOFTWARE_GL ? ["--use-angle=swiftshader", "--enable-unsafe-swiftshader"] : ["--use-angle=d3d11", "--enable-gpu"] });
  return { browser, url: `http://127.0.0.1:${server.address().port}/`, close: async () => { await browser.close(); server.close(); } };
}

export class App {
  /** A fresh browser profile, so nothing carries over between checks. */
  static async open(env, viewport = PHONE, { offline = false, clockAheadMs = 0 } = {}) {
    const context = await env.browser.createBrowserContext();
    const page = await context.newPage();
    const a = new App();
    Object.assign(a, { page, context, errors: [], outside: [] });
    page.on("pageerror", (e) => a.errors.push(String(e)));
    page.on("console", (m) => m.type() === "error" && a.errors.push(`${m.text()} ${m.location()?.url ?? ""}`.trim()));
    await page.setRequestInterception(true);
    page.on("request", (r) => {
      const host = new URL(r.url()).host;
      if (/^(data|blob):/.test(r.url()) || r.url().startsWith(env.url)) return r.continue();
      if (!host.startsWith("127.0.0.1")) a.outside.push(r.url());
      return offline ? r.abort() : r.continue();
    });
    if (clockAheadMs) await page.evaluateOnNewDocument((ms) => {
      const Real = Date;
      globalThis.Date = class extends Real { constructor(...a) { a.length ? super(...a) : super(Real.now() + ms); } static now() { return Real.now() + ms; } };
    }, clockAheadMs);
    await page.setViewport(viewport);
    await page.goto(env.url);
    await page.waitForSelector("flt-semantics", { timeout: 30000 });
    return a;
  }

  /** Everything a screen reader would find, with where it is. */
  nodes() {
    return this.page.evaluate(() => {
      const out = [];
      const walk = (n) => {
        for (const e of n.querySelectorAll("flt-semantics, h1, h2, input, textarea, flt-semantics span")) {
          const own = [...e.childNodes].filter((c) => c.nodeType === 3 || c.nodeName === "SPAN").map((c) => c.textContent).join("");
          const text = (e.getAttribute("aria-label") || own || "").trim();
          const b = e.getBoundingClientRect();
          if (b.width) out.push({ text, role: e.getAttribute("role") ?? e.tagName.toLowerCase(), checked: e.getAttribute("aria-checked"), disabled: e.getAttribute("aria-disabled"), x: b.x, y: b.y, w: b.width, h: b.height });
        }
        for (const e of n.querySelectorAll("*")) if (e.shadowRoot) walk(e.shadowRoot);
      };
      walk(document);
      return out;
    });
  }
  async text() { return (await this.nodes()).map((n) => n.text).filter(Boolean).join("\n"); }
  async has(t) { return (await this.nodes()).some((n) => (t instanceof RegExp ? t.test(n.text) : n.text.includes(t))); }
  async see(t, ms = 8000) {
    for (const end = Date.now() + ms; Date.now() < end; await sleep(150)) if (await this.has(t)) return true;
    throw new Error(`never saw ${t}\n--- on screen:\n${await this.text()}`);
  }
  async gone(t, ms = 8000) {
    for (const end = Date.now() + ms; Date.now() < end; await sleep(150)) if (!(await this.has(t))) return true;
    throw new Error(`${t} never went away`);
  }
  async find(t, role) {
    const all = (await this.nodes()).filter((n) => (t instanceof RegExp ? t.test(n.text) : n.text.includes(t)) && (!role || n.role === role));
    return all.sort((a, b) => a.w * a.h - b.w * b.h)[0]; // the smallest match is the control itself
  }
  /** Scrolls until the target is clear of the navigation bar, then clicks it. */
  async tap(t, { role, dx = 0.5 } = {}) {
    const view = this.page.viewport();
    for (let i = 0; i < 40; i++) {
      const n = await this.find(t, role);
      const hasNav = await this.find(/^Breakdown$/, "button"); // sign-in, consent and dialogs have no bar
      const nav = n && role === "button" && /^(Today|Breakdown|Control|Settings)$/.test(n.text); // by name: a button half hidden under the bar can be any size
      const top = 10, bottom = view.height - (nav || !hasNav ? 0 : 95);
      const y = n && n.y + n.h / 2;
      if (n && y > top && y < bottom) { await this.page.mouse.click(n.x + n.w * dx, y); await sleep(350); return; }
      await this.page.mouse.move(view.width / 2, view.height / 2);
      await this.wheel(n && y < top ? -250 : 250);
      await sleep(180);
    }
    throw new Error(`could not reach ${t}\n${await this.text()}`);
  }
  /** Chrome divides wheel movement by the pixel ratio, so undo that. */
  wheel(px) { return this.page.mouse.wheel({ deltaY: px * (this.page.viewport().deviceScaleFactor ?? 1) }); }
  tab(name) { return this.tap(new RegExp(`^${name}$`), { role: "button" }); }
  async type(label, value) {
    await this.tap(label);
    await this.page.keyboard.down("Control"); await this.page.keyboard.press("a"); await this.page.keyboard.up("Control");
    await this.page.keyboard.type(value);
  }
  async top() {
    const v = this.page.viewport();
    await this.page.mouse.move(v.width / 2, v.height / 2);
    await this.wheel(-9000);
    await sleep(500);
  }
  shot(name) { return this.page.screenshot({ path: join(shots, name + ".png") }); }
  /** One picture per screenful, from top to bottom. */
  async shotAll(name) {
    await this.top();
    const v = this.page.viewport();
    let last = "";
    for (let i = 1; i <= 8; i++) {
      await this.shot(`${name}-${i}`);
      const before = JSON.stringify((await this.nodes()).filter((n) => n.y < v.height - 100).map((n) => [Math.round(n.y), n.w]));
      if (before === last) break;
      last = before;
      await this.wheel(v.height - 200);
      await sleep(700);
      const after = JSON.stringify((await this.nodes()).filter((n) => n.y < v.height - 100).map((n) => [Math.round(n.y), n.w]));
      if (after === before) break;
    }
    await this.top();
  }
  async enterDemo() {
    await this.tap("Open the demo", { role: "button" });
    await this.see("I understand and consent");
    await this.tap("I understand and consent");
    await this.tap("Accept & Continue", { role: "button" });
    await this.see(/This billing month/i);
  }
  close() { return this.context.close(); }
}
