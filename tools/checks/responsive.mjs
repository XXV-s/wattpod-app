// The other window sizes, keyboard focus and headings. Pictures go to shots/ for a person to look at.
import { App, launch, sleep } from "./browser.mjs";

const env = await launch();
const fail = [];
async function size(width, height) {
  const a = await App.open(env, { width, height, deviceScaleFactor: 1 }, { offline: true });
  await a.enterDemo();
  for (const tab of ["Today", "Breakdown", "Control", "Settings"]) {
    await a.tab(tab); await sleep(900);
    await a.shot(`w${width}-${tab.toLowerCase()}`);
    const title = await a.find(/^(Today|Where It Went|Automation & Control|Privacy & Settings)$/, "h1");
    if (!title || title.y > 40) fail.push(`${width} ${tab}: the title starts at ${title?.y}, not at the top`);
    const off = (await a.nodes()).filter((n) => n.text && n.w < width && (n.x < -1 || n.x + n.w > width + 1));
    if (off.length) fail.push(`${width} ${tab}: runs off the side: ${off.map((n) => n.text.slice(0, 40)).join(" | ")}`);
    const levels = await a.page.evaluate(() => {
      const found = [];
      const walk = (n) => { for (const e of n.querySelectorAll("*")) { if (/^H[1-6]$/.test(e.tagName)) found.push(e.tagName); if (e.shadowRoot) walk(e.shadowRoot); } };
      walk(document); return found;
    });
    if (levels.filter((l) => l === "H1").length !== 1 || !levels.includes("H2")) fail.push(`${width} ${tab}: headings are ${levels.join(",") || "missing"}`);
  }
  if (a.errors.length) fail.push(`${width}: ${a.errors.join("\n")}`);
  await a.close();
}
/** How many pixels in part of the page are the focus ring's colour. */
async function blue(a, clip) {
  const shot = await a.page.screenshot({ clip, encoding: "base64" });
  return a.page.evaluate(async (src) => {
    const img = new Image(); img.src = "data:image/png;base64," + src; await img.decode();
    const c = new OffscreenCanvas(img.width, img.height).getContext("2d"); c.drawImage(img, 0, 0);
    const d = c.getImageData(0, 0, img.width, img.height).data; let n = 0;
    for (let i = 0; i < d.length; i += 4) if (Math.abs(d[i] - 124) < 25 && Math.abs(d[i + 1] - 196) < 25 && Math.abs(d[i + 2] - 250) < 25) n++;
    return n;
  }, shot);
}
/** Every tab can be reached and opened with the keyboard alone. */
async function keyboard() {
  const a = await App.open(env, { width: 1440, height: 900, deviceScaleFactor: 1 }, { offline: true });
  await a.enterDemo();
  let reached = false;
  for (let i = 0; i < 12 && !reached; i++) {
    await a.page.keyboard.press("Tab"); await sleep(150);
    if (i === 2) {
      // The ring is there for the keyboard and gone after a click.
      const n = await a.find(/^Control$/, "button"), clip = { x: n.x, y: n.y, width: n.w, height: n.h };
      const ring = async () => { await sleep(300); return blue(a, clip); };
      await a.shot("focus-ring");
      const keys = await ring();
      await a.page.mouse.click(700, 880);
      const mouse = await ring();
      if (keys < 100 || mouse > keys / 4) fail.push(`focus ring: ${keys} blue pixels with the keyboard, ${mouse} after a click`);
      await a.page.keyboard.press("Tab");
    }
    await a.page.keyboard.press("Enter"); await sleep(500);
    reached = await a.has("Automation & Control");
  }
  if (!reached) fail.push("the keyboard could not open Control");
  await a.close();
}
await Promise.all([size(320, 640), size(768, 1024), size(1024, 768), size(1440, 900), keyboard()]).finally(env.close);
for (const f of fail) console.log("FAIL", f);
console.log(fail.length ? "RESPONSIVE CHECKS FAILED" : "ALL RESPONSIVE CHECKS PASSED");
process.exit(fail.length ? 1 : 0);
