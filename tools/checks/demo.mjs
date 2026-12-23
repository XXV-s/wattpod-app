// Demo Mode with every request outside the page blocked, so it cannot be leaning on a backend.
import { App, PHONE, launch, sleep } from "./browser.mjs";

const env = await launch();
const ok = (m) => console.log("ok  ", m);
const open = async () => { const a = await App.open(env, { ...PHONE, deviceScaleFactor: 1 }, { offline: true }); await a.enterDemo(); return a; };
const clean = (a) => {
  if (a.errors.length) throw new Error("the app threw errors: " + a.errors.join("\n"));
  if (a.outside.length) throw new Error("the app called out to " + a.outside);
};

/** Left alone, the full 60 seconds end with the air-conditioner off. */
async function ignored() {
  const a = await open();
  await a.tab("Settings"); await a.tap("Trigger 60 s Warning");
  const start = Date.now();
  await a.see(/^(60|59|58) s$/, 2500);
  await sleep(45000);
  if (!(await a.has("Keep On (Cancel)"))) throw new Error("the warning ended early");
  await a.gone("Keep On (Cancel)", 20000);
  const took = (Date.now() - start) / 1000;
  if (took < 57 || took > 64) throw new Error(`the warning lasted ${took} s`);
  await a.tab("Control"); await a.see("Verified OFF < 20 W"); await a.see("Air-Conditioner switched off");
  clean(a); ok(`an ignored warning ends switched off after ${took.toFixed(0)} s`);
}

async function banners() {
  const a = await open();
  for (const [tab, text] of [["Today", /This billing month/i], ["Breakdown", /By appliance/i], ["Control", "Vacancy Auto-Off"], ["Settings", "Mock Telemetry Mode"]]) {
    await a.tab(tab); await a.see(text);
  }
  ok("all four tabs work with no backend");

  await a.tap("Trigger 60 s Warning"); await a.see("Keep On (Cancel)"); await sleep(500);
  await a.tap("Keep On (Cancel)", { role: "button" }); await a.gone("Keep On (Cancel)");
  await a.tab("Control"); await a.see("Kept on — you tapped Keep On");
  if (await a.has("Verified OFF < 20 W")) throw new Error("Keep On still switched something off");
  ok("Keep On cancels the warning");

  await a.tab("Breakdown"); await a.see("Disaggregated from the mains sensor alone");
  const bars = (await a.nodes()).map((n) => n.text).join("\n").split(/Model confidence/i)[0];
  if (/Lighting/.test(bars)) throw new Error("Lighting (F1 0.81) is shown under its own name");
  if (!/residual/i.test(bars)) throw new Error("the residual is not shown");
  ok("steady state: a class below 0.85 is folded into the residual, which is shown");

  for (const [choice, text] of [["Learning", "Self-labelling commissioning active"], ["Fallback", "Per-circuit metering mode active (Gate 2 fallback)"]]) {
    await a.tab("Settings"); await a.tap(choice, { role: "button" });
    await a.tab("Breakdown"); await a.see(text); await a.see(/By circuit/i); await a.see(/residual/i);
  }
  ok("commissioning and per-circuit fallback show their banners");
  await a.tab("Settings"); await a.tap(/^New appliance \(drift\)/, { role: "switch", dx: 0.93 });
  await a.tab("Breakdown"); await a.see("new appliance detected");
  ok("drift shows its banner");
  clean(a);
}

const done = await Promise.allSettled([ignored(), banners()]);
await env.close();
const bad = done.filter((d) => d.status === "rejected");
for (const b of bad) console.log("FAILED:", b.reason.message.slice(0, 1500));
console.log(bad.length ? "DEMO CHECKS FAILED" : "ALL DEMO CHECKS PASSED");
process.exit(bad.length ? 1 : 0);
