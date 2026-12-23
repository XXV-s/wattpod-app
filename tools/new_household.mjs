// Makes a local test login with a paired pod and saves both to .device.json (git-ignored).
import { newHousehold, saveDevice } from "./local.mjs";
const h = await newHousehold("demo");
saveDevice(h);
console.log(`Created ${h.email} with pod ${h.code}. Login and pod key are in .device.json`);
