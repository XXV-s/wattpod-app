// Pictures of every screen at both required sizes, for a person to look at.
import { App, DESKTOP, PHONE, launch } from "./browser.mjs";

const env = await launch();
async function run(name, view) {
  const a = await App.open(env, view, { offline: true });
  await a.see("Open the demo");
  await a.shot(`${name}-0-auth`);
  await a.tap("Open the demo", { role: "button" });
  await a.see("I understand and consent");
  await a.shotAll(`${name}-0-consent`);
  await a.tap("I understand and consent");
  await a.tap("Accept & Continue", { role: "button" });
  await a.see(/This billing month/i);
  await a.page.mouse.move(5, 5);
  await a.shotAll(`${name}-1-today`);
  for (const [i, tab] of ["Breakdown", "Control", "Settings"].entries()) {
    await a.tab(tab);
    await a.shotAll(`${name}-${i + 2}-${tab.toLowerCase()}`);
  }
  await a.tap("Trigger 60 s Warning");
  await a.see("Keep On (Cancel)");
  await new Promise((r) => setTimeout(r, 1500));
  await a.shot(`${name}-5-warning`);
  console.log(name, "errors:", a.errors.length ? a.errors : "none", "| outside requests:", a.outside.length ? a.outside : "none");
  await a.close();
}
await Promise.all([run("phone", PHONE), run("desktop", DESKTOP)]).finally(env.close);
