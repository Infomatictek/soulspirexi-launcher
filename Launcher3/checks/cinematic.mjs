import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { runInNewContext } from "node:vm";
const source = readFileSync(new URL("../dist/app.js", import.meta.url), "utf8");
const startup = source.slice(0, source.indexOf("const call ="));
const saved = new Map();
function boot(reduce, storage = {getItem:k=>saved.get(k), setItem:(k,v)=>saved.set(k,v)}) {
  const controls = {};
  const element = id => controls[id] ??= {addEventListener(name, fn){ this[name+"Event"]=fn; }};
  const motion = element("motion");
  motion.matches = reduce;
  const video = Object.assign(element("cinematic"), {
    paused:true, dataset:{src:"sundering.webm"}, hasAttribute(name){return !!this[name]},
    pause(){this.paused=true;this.pauseEvent()},
    async play(){if(this.blocked) throw Error("blocked");this.paused=false;this.playEvent()}
  });
  runInNewContext(startup, {document:{getElementById:element}, window:{matchMedia:()=>motion},localStorage:storage});
  return {video, button:element("cinematic-toggle"), motion, choice:element("background-mode"), config:element("config")};
}
let ui=boot(true);
assert.equal(ui.video.src,undefined);
assert.equal(ui.button.textContent,"Play cinematic");
ui.button.onclick();
assert.equal(ui.video.src,"sundering.webm");
assert.ok(ui.video.loop && ui.video.muted && !ui.video.paused);
ui=boot(true);
assert.equal(ui.button.textContent,"Pause cinematic");
ui.button.onclick();
ui=boot(false);
assert.ok(ui.video.hidden && ui.video.paused);
ui.choice.value="system";
ui.config.submitEvent();
assert.ok(!ui.video.hidden);
ui.motion.matches=true;
ui.motion.changeEvent();
assert.ok(ui.video.hidden);
ui.video.blocked=true;
ui.button.onclick();
await new Promise(resolve=>setImmediate(resolve));
assert.ok(ui.video.hidden && !ui.button.hidden);
ui.video.blocked=false;
ui.button.onclick();
assert.ok(!ui.video.paused);
ui.video.errorEvent();
assert.ok(ui.video.hidden && !ui.button.hidden);
ui=boot(true,{getItem(){throw Error()},setItem(){throw Error()}});
ui.button.onclick();
assert.ok(!ui.video.paused);
console.log("Cinematic preferences, looping, reduced motion, retry and fallback passed.");
