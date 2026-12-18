// Exercise compiled setup + Play orchestration without running Windows Installer.
import { readFileSync } from "node:fs";
import { runInNewContext } from "node:vm";
import assert from "node:assert/strict";
import { setImmediate as tick } from "node:timers/promises";
const app=readFileSync(new URL("../dist/app.js",import.meta.url),"utf8");
const html=readFileSync(new URL("../web/index.html",import.meta.url),"utf8");
for(const mode of ["new","wizard","blocked","optout","outdated","failed","current","offline","unmanaged","restarting","unavailable","login","missing","bypass","keyboard","cancel","checkError","firstLogin"]){
  const controls=new Map(), calls=[];
  const node=id=>{
    if(!controls.has(id)) controls.set(id,{
      value:"",dataset:{},classList:{remove(){},add(){},toggle(){}},
      click(){if(!this.disabled)this.onclick()},showModal(){this.open=true},close(result=""){this.open=false;this.returnValue=result;this.onclose?.()},
      focus(){},setAttribute(){},replaceChildren(){},removeAttribute(){},
      querySelector:node,querySelectorAll(){return id==="directx"?["dx-open","dx-check","dx-later","dx-cancel"].map(node):[]},elements:{namedItem:node}
    });
    return controls.get(id);
  };
  const document={getElementById(id){assert.ok(html.includes('id="'+id+'"'),id);return node(id)},
    querySelector:node,querySelectorAll(){return []},createElement:node};
  const fresh=["new","wizard","blocked","optout"].includes(mode);
  let installed=!fresh, managed=!fresh&&mode!=="unmanaged",tried=false;
  let ready = !["missing","bypass","keyboard","cancel","firstLogin"].includes(mode);
  const current={local:"30261204_0",remote:"30261204_0",status:"current"};
  const __TAURI__={event:{listen(){}},core:{async invoke(cmd,p){
    if(cmd==="profiles") return ["Default"];
    const op=p.action==="retail"?p.options.operation:p.action;
    calls.push(op);
    switch(op){
      case "directx-status": return {ready};
      case "directx": assert.equal(p.options.region,undefined); ready = true; return {opened:true};
      case "load":
        if(p.options.checkXInput) {
          assert.equal(p.password, "");
          if(mode==="checkError") throw Error("Unavailable");
          return {ready, warn:!ready && mode!=="keyboard"};
        }
        return {xinputReady:ready,saved:mode!=="firstLogin" && mode!=="login" && mode!=="restarting",username:"test",language:"US",ffxiPath:installed?"C:\\Game":"",
        installed,gameInstalled:installed,retailManaged:managed,updateChannel:1};
      case "play-update":
        assert.equal(p.password,"");
        if(mode==="unavailable") throw Error("Feed unavailable");
        return {exit:mode==="restarting"};
      case "startup":case "refresh":case "use":case "sync":case "play": return {};
      case "versions":
        if(mode==="offline") throw Error("offline");
        return {game:["current","unavailable","missing","bypass","keyboard","checkError"].includes(mode)?current:{status:"different",local:"30261102_0",remote:current.remote},viewer:current};
      case "autopatch":
        assert.equal(p.password,"");
        if(mode==="failed")throw Error("Checksum failed");
        if(fresh) managed=p.options.enable;
        return managed?{game:current,viewer:current}:{skipped:true};
      case "install":
        assert.equal(p.options.agreed,true);
        assert.equal(p.options.quiet,mode!=="wizard");
        if(mode==="blocked"&&!tried){tried=true;throw Error("Approval declined")}
        installed=true;
        break;
      case "scan":break;
      default:throw Error("Unexpected action "+op);
    }
    return {gamePath:installed?"C:\\Game":"",polPath:installed?"C:\\Viewer":"",registered:installed,viewerFound:installed,gameFound:installed};
  }}};
  runInNewContext(app,{document,window:{matchMedia:()=>({})},__TAURI__,Option:class{}});
  await tick();
  node("play").click();await tick();
  if(ready || mode==="keyboard"){
    assert(!node("directx").open);
    assert.equal(node("pad-dx").hidden,ready);
    assert.equal(node("retail-dx").hidden,ready);
  } else {
    assert(node("directx").open && !calls.includes("play"));
    assert.equal(node("pad-dx").hidden,false);
    if(mode==="missing"){
      const pending=node("dx-check").onclick();
      assert(node("dx-later").disabled && node("dx-cancel").disabled);
      node("dx-later").click(); node("dx-open").click();
      let prevented=false;
      node("directx").oncancel({preventDefault(){prevented=true}});
      assert(prevented);
      await pending;
      assert(!calls.includes("directx") && !calls.includes("play"));
      assert.match(node("dx-status").textContent,/Still missing/);
      await node("dx-open").onclick();
      await node("dx-check").onclick();
      assert(node("pad-dx").hidden && node("retail-dx").hidden);
    }
    if(mode==="cancel"){
      node("directx").close(); await tick();
      assert(!calls.includes("play") && !node("login").open);
      node("pad-dx").click();
      assert(node("dx-cancel").hidden);
      await node("dx-open").onclick(); await node("dx-check").onclick();
      assert.equal(node("dx-later").textContent,"Back");
      node("dx-later").click(); await tick();
      assert(!calls.includes("play"));
      continue;
    }
    node("dx-later").click(); await tick();
    if(mode==="firstLogin"){assert(node("login").open && !calls.includes("play"));continue;}
    assert.equal(calls.includes("directx"),mode==="missing");
  }
  if(fresh){
    assert.equal(node("retail-start").textContent,"Agree & install");
    assert(!calls.includes("install"));
    node("retail-wizard").checked=mode==="wizard";
    node("retail-auto").checked=mode!=="optout";
    node("retail-start").click();await tick();
    if(mode==="blocked"){
      assert(!calls.includes("autopatch"));
      node("retail-start").click();await tick();
    }
    assert.equal(node("retail-start").textContent,"Play",node("retail-message").textContent);
    assert.equal(managed,mode!=="optout");
    assert(calls.indexOf("autopatch")<calls.indexOf("sync"));
    node("retail-start").click();await tick();
  }
  assert.equal(calls.filter(x=>x==="play-update").length,1);
  if(mode==="restarting" || mode==="login"){
    assert.equal(node("login").open===true,mode==="login");
    assert(!calls.includes("play") && !calls.includes("versions"));
    if(mode==="restarting"){
      const before = calls.length;
      for (const id of ["play","sync","verify","settings"]) {
        assert.equal(node(id).disabled,true);
        node(id).click();
      }
      await tick();
      assert.equal(calls.length,before);
    }
    continue;
  }
  if(!fresh) assert(calls.indexOf("play-update")<calls.lastIndexOf("versions"));
  assert.equal(calls.includes("play"),mode!=="failed",mode+" "+calls);
  assert.equal(calls.filter(x=>x==="autopatch").length,fresh||mode==="outdated"||mode==="failed"?1:0);
  assert(!calls.includes("patch"));
  console.log("Retail UI passed",mode);
}
