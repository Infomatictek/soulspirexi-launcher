// Run after npm run build. Exercise the compiled Settings handlers without WebView2.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { runInNewContext } from "node:vm";
import { setImmediate as tick } from "node:timers/promises";

const controls = new Map();
function element() {
  return {
    value: "", dataset: {}, children: [], classList: { remove() {}, toggle() {} },
    append(...items) { this.children.push(...items); },
    add(item) { this.children.push(item); },
    replaceChildren(...items) { this.children = items; },
    get childElementCount() { return this.children.length; },
    showModal() { this.open = true; },
    close(result = "") { this.open = false; this.returnValue = result; this.onclose?.(); },
    focus() {}, setAttribute() {}, removeAttribute() {}, querySelector: node,
    querySelectorAll() { return []; }, elements: { namedItem: node },
  };
}
function node(id) {
  if (!controls.has(id)) controls.set(id, element());
  return controls.get(id);
}
const document = { getElementById: node, createElement: element, querySelector: node, querySelectorAll: () => [] };
const layout = {
  mode: "1,0,0,0,1,1", disableDetection: false, guid: null, extended: null,
  buttons: "8,9,13,12,10,0,1,77,2,15,-1,-1,14,-33,-33,32,32,-36,-36,35,35,6,7,5,4,11,-1,-1,-1,-1,-1,19",
};
let context, saved, delay, fail;
const __TAURI__ = { event: { listen() {} }, core: { async invoke(cmd, request) {
  if (cmd === "profiles") return ["Default"];
  if (request.action === "save") saved = request.options;
  if (request.options.controller) {
    context = request.options;
    if (fail) throw Error("Read failed");
    if (delay) await delay;
    return { layout, source: "Account", detected: null, defaults: layout };
  }
  return { username: "one", language: "US", modernClientPath: "C:\\Client", gameInstalled: true };
}}};
runInNewContext(readFileSync(new URL("../dist/app.js", import.meta.url), "utf8"),
  { document, window: { matchMedia: () => ({}) }, __TAURI__, Option: class {} });
await tick();
const panel = node("controller");
const expand = async () => { panel.open = true; panel.ontoggle(); await tick(); };
const save = async () => { node("config").onsubmit({ preventDefault() {} }); await tick(); };
const flag = i => node("pad-flags").children[i].children[0];
const confirm = () => node("pad-buttons").children[0].children[1];

node("settings").onclick();
await expand();
flag(0).checked = false;
flag(0).onchange();
node("sheet").close();
node("retail-profile").onclick();
await save();
assert.equal(saved.pendingController, undefined);

node("settings").onclick();
let finish;
delay = new Promise(resolve => { finish = resolve; });
await expand();
assert.ok(node("pad-buttons").inert && node("update").disabled);
node("sheet").close();
node("retail-profile").onclick();
finish();
await tick();
assert.equal(node("pad-buttons").inert, false);
assert.equal(node("pad-buttons").childElementCount, 0);
node("username").value = "two";
node("username").oninput();
node("language").value = "JP";
fail = true;
await expand();
fail = false;
await node("pad-import").onclick();
assert.equal(context.username, "two");
assert.equal(context.language, "JP");
assert.equal(confirm().value, "77");
for (const checked of [false, true]) {
  flag(5).checked = checked;
  flag(5).onchange();
  assert.equal(confirm().value, "77");
}
confirm().value = "3";
confirm().onchange();
await save();
assert.equal(saved.pendingController.buttons, layout.buttons.replace(",77,", ",3,"));
console.log("Controller UI checks passed.");
