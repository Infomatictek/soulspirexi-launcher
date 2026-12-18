type ProgressInfo = {
  stage?: string;
  progress: string;
  completed: number;
  total: number;
  received: number;
  speed: number;
};
type Announcement = { date: string; title: string; body: string };
type Data = {
  manifestVersion: string;
  tag: string;
  notes: string;
  news: Announcement[];
  isOnline: boolean;
  summaryText: string;
};
type Settings = {
  xinputReady: boolean;
  username: string;
  saved: boolean;
  rollback: boolean;
  installed: boolean;
  gameInstalled: boolean;
  retailManaged: boolean;
  updateChannel: number;
  serverTarget: number;
};
declare const __TAURI__: {
  core: { invoke<T>(cmd: string, args?: object): Promise<T> };
  event: {
    listen(
      name: string,
      callback: (event: { payload: ProgressInfo }) => void,
    ): Promise<unknown>;
  };
};
const $ = <T extends HTMLElement = HTMLElement>(id: string) =>
  document.getElementById(id) as T;
const text = (id: string, value: string) => ($(id).textContent = value);
const dialog = (id: string) => $<HTMLDialogElement>(id);
const profile = $<HTMLSelectElement>("profile");
const config = $<HTMLFormElement>("config");
const secret = $<HTMLInputElement>("secret");
const progressBar = $<HTMLProgressElement>("progress");
function setupCinematic() {
  const video = $<HTMLVideoElement>("cinematic");
  const button = $<HTMLButtonElement>("cinematic-toggle");
  const reducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)");
  const media = video.dataset.src;
  if (!media) return;

  const choice = $<HTMLSelectElement>("background-mode");
  const key = "soulspire.background";
  let mode = "system";
  try {
    const saved = localStorage.getItem(key);
    if (saved === "video" || saved === "still") mode = saved;
  } catch { /* Storage may be disabled in WebView2. */ }
  let attempt = 0;
  const label = () => text("cinematic-toggle",
    video.paused || video.hidden ? "Play cinematic" : "Pause cinematic");
  const fallback = () => {
    video.hidden = true;
    video.pause();
    label();
  };
  video.muted = true;
  video.loop = true;
  button.hidden = false;
  video.addEventListener("play", label);
  video.addEventListener("pause", label);
  video.addEventListener("error", fallback);
  const apply = () => {
    const token = ++attempt;
    choice.value = mode;
    if (mode === "still" || (mode === "system" && reducedMotion.matches)) return fallback();
    video.hidden = false;
    if (!video.hasAttribute("src") || video.error) video.src = media;
    void video.play().catch(() => { if (token === attempt) fallback(); });
    label();
  };
  const select = (value: string) => {
    mode = value;
    try { localStorage.setItem(key, mode); } catch { /* Session only. */ }
    apply();
  };
  button.onclick = () => select(video.paused || video.hidden ? "video" : "still");
  config.addEventListener("submit", () => select(choice.value));
  dialog("sheet").addEventListener("close", () => { choice.value = mode; });
  reducedMotion.addEventListener("change", () => { if (mode === "system") apply(); });
  apply();
}
setupCinematic();

const call = __TAURI__.core.invoke;
let active = "Default",
  paused = false,
  busy = false,
  restarting = false,
  news = false,
  retry: () => void;
let stories: Announcement[] = [],
  patch: Announcement[] = [];
let password = "";
function request<T>(action: string, options = {}, password = "") {
  return call<T>("run", { action, name: active, options, password });
}
function render() {
  for (const id of ["patch", "news"])
    $(id).setAttribute("aria-pressed", String((id === "news") === news));
  const items = news ? stories : patch;
  const first = items[0];
  text("date", first?.date || "SOULSPIREXI");
  text("headline", first?.title || "No updates available");
  text(
    "excerpt",
    first?.body.split("\n\n")[0] || "Refresh server status to check for announcements.",
  );
  $<HTMLButtonElement>("read").disabled = !first;
  const article = document.querySelector("article")!;
  article.replaceChildren();
  for (const item of items) {
    for (const [tag, content] of [
      ["small", item.date],
      ["h2", item.title],
      ["p", item.body],
    ]) {
      const node = document.createElement(tag);
      node.textContent = content;
      article.append(node);
    }
  }
}
async function task(
  label: string,
  work: () => Promise<void>,
  transfer = false,
) {
  if (busy) return;
  busy = true;
  $("message").title = "";
  text("message", label);
  $("retry").hidden = true;
  paused = false;
  text("pause", "Pause");
  progressBar.hidden = $("pause").hidden = !transfer;
  progressBar.value = 0;
  $("sync").hidden = $("verify").hidden = transfer;
  const controls = [
    profile,
    ...["settings", "retail-open", "play", "refresh", "add", "verify", "sync"].map((id) =>
      $<HTMLButtonElement>(id),
    ),
  ];
  controls.forEach((n) => (n.disabled = true));
  try {
    await work();
  } catch (e) {
    text("message", String(e));
    retry = () => task(label, work, transfer);
    $("retry").hidden = false;
  } finally {
    if (!restarting) {
      busy = false;
      controls.forEach((n) => (n.disabled = false));
    }
    $("sync").hidden = $("verify").hidden = false;
    progressBar.hidden = $("pause").hidden = true;
  }
}
async function refresh() {
  stories = [];
  patch = [];
  render();
  $("refresh").classList.remove("online");
  text("status", "Checking server…");
  try {
    const data = await request<Data>("refresh");
    text("status", data.summaryText);
    $("refresh").classList.toggle("online", data.isOnline);
    text("version", "Preview 9 · " + data.manifestVersion);
    patch = [
      {
        date: "VANACORE  /  " + data.tag,
        title: "VanaCore update",
        body: data.notes,
      },
    ];
    stories = data.news;
    render();
  } catch (e) {
    text("status", "Status unavailable");
    throw e;
  }
}
let account = "", remembered = false;
async function load(save?: Record<string, unknown>, initial = false) {
  const model = save
    ? await request<Settings>("save", save, secret.value)
    : await request<Settings>("load");
  showRuntimeStatus(model.xinputReady);
  account = model.username;
  remembered = model.saved;
  if (save) password = model.saved ? "" : secret.value;
  secret.value = "";
  secret.placeholder = model.saved ? "Saved · leave blank to keep" : "Optional";
  for (const [key, value] of Object.entries(model)) {
    const el = config.elements.namedItem(key) as HTMLInputElement | null;
    if (!el) continue;
    if (el.type === "checkbox") el.checked = Boolean(value);
    else el.value = String(value);
  }
  $("prod").hidden = !model.serverTarget;
  $<HTMLInputElement>("prod").querySelector("input")!.checked = false;
  $("rollback").hidden = !model.rollback;
  text("version", model.updateChannel ? "Testing · Preview 9" : "Stable · Preview 9");
  needsGame = !model.gameInstalled;
  retailManaged = !!model.retailManaged;
  text("play", needsGame ? "SET UP" : "PLAY");
  text("message", needsGame ? "Set up FINAL FANTASY XI to join" :
    model.installed ? "VanaCore installed" : "Play will install SoulspireXI files");
  text("sync", model.installed ? "Sync / Repair" : "Install VanaCore");
  profile.replaceChildren(
    ...(await call<string[]>("profiles")).map((n) => new Option(n, n)),
  );
  profile.value = active;
  if (!initial) await refresh();
}
const once = $<HTMLInputElement>("once");
const loginName = $<HTMLInputElement>("login-name");
dialog("login").onclose = () => { once.value = ""; };
$("signup").onclick = async () => {
  try { await request("retail", {operation:"signup",region:field("language")}); }
  catch (e) { text("login-status", String(e)); }
};
type RuntimeStatus = { ready: boolean; warn: boolean };
const dx = dialog("directx");
function showRuntimeStatus(ready: boolean) {
  $("retail-dx").hidden = $("pad-dx").hidden = ready !== false;
}
function checkRuntime() {
  return request<RuntimeStatus>("load", { checkXInput: true });
}
function openRuntimeHelp(play: boolean) {
  dx.returnValue = "";
  $("dx-cancel").hidden = !play;
  text("dx-status", "");
  text("dx-later", play ? "Continue without fixing" : "Back");
  dx.onclose = () => {
    if (play && dx.returnValue === "continue") signInOrPlay();
  };
  dx.showModal();
}
$("retail-dx").onclick = $("pad-dx").onclick = () => openRuntimeHelp(false);
$("dx-later").onclick = () => dx.close("continue");
let dxBusy = false;
dx.oncancel = e => { if (dxBusy) e.preventDefault(); };
async function runtimeAction(work: () => Promise<void>) {
  if (dxBusy) return;
  const buttons = dx.querySelectorAll("button");
  dxBusy = true;
  buttons.forEach(button => button.disabled = true);
  try {
    await work();
  } catch (e) {
    text("dx-status", String(e));
  } finally {
    dxBusy = false;
    buttons.forEach(button => button.disabled = false);
  }
}
$("dx-open").onclick = () => runtimeAction(async () => {
  await request("retail", { operation: "directx" });
  text("dx-status", "After installation, choose Check again.");
});
$("dx-check").onclick = () => runtimeAction(async () => {
  const { ready } = await request<{ ready: boolean }>("retail", { operation: "directx-status" });
  showRuntimeStatus(ready);
  text("dx-status", ready ? "XInput 1.3 found. Restart FFXI if it is already running." :
    "Still missing. Finish Microsoft’s setup and check again.");
  if (!$("dx-cancel").hidden) text("dx-later", ready ? "Continue" : "Continue without fixing");
});
async function launchGame() {
  if (needsGame) { clientButton("open").click(); return; }
  if (busy) return;
  let warn = false;
  await task("Checking for launcher updates…", async () => {
    progressBar.hidden = false;
    progressBar.removeAttribute("value");
    try {
      const result = await request<{ exit?: boolean; message: string }>("play-update");
      restarting = !!result.exit;
      text("message", result.message || "Launcher is up to date.");
    } catch (e) {
      // A failed discovery must not block the existing signed game checks.
      text("message", "Launcher update skipped. Retry in Settings.");
      $("message").title = String(e);
    }
    if (!restarting) {
      try {
        const status = await checkRuntime();
        showRuntimeStatus(status.ready);
        warn = status.warn;
      } catch { /* Optional controller checks must not block sign-in. */ }
    }
  });
  if (restarting) return;
  if (warn) openRuntimeHelp(true);
  else signInOrPlay();
}
function signInOrPlay() {
  if (!account || (!remembered && !password)) {
    loginName.value = account;
    loginName.readOnly = !!account;
    text("login-status", "");
    dialog("login").showModal();
    (account ? once : loginName).focus();
    return;
  }
  operation("play");
}
$<HTMLFormElement>("signIn").onsubmit = (event) => {
  event.preventDefault();
  const name = loginName.value.trim();
  if (!name) { text("login-status","Enter your account name."); return; }
  password = once.value;
  dialog("login").close();
  operation("play", name);
};
function operation(action: string, login?: string) {
  const transfer = ["play", "verify", "sync"].includes(action);
  task(
    "Checking signed release…",
    async () => {
      if (action === "play") {
        if (!account && login) {
          await request("retail", {operation:"account", username:login});
          account = login;
          (config.elements.namedItem("username") as HTMLInputElement).value = login;
        }
        text("message", "Checking game and viewer versions…");
        let versions = await checkVersions(field("language"), field("ffxiPath"), "");
        if (retailManaged && needsPatch(versions)) {
          text("message", "Updating FFXI and PlayOnline…");
          versions = await updateRetail(field("language"), field("ffxiPath"), "", versions);
        }
        const warning = needsPatch(versions) ? "Retail versions differ. See FFXI setup." :
          versions?.game.status === "current" && versions.viewer.status === "current" ? "Retail versions current" : "Retail version check unavailable";
        text("message", warning);
        $("version").title = versionText(versions);
      }
      const r = await request<{ message: string; exit?: boolean }>(
        action,
        {},
        action === "play" ? password : "",
      );
      restarting = !!r.exit;
      if (action === "play") password = "";
      text("message", r.message);
      if (action === "sync") text("sync", "Sync / Repair");
    },
    transfer,
  );
}
type RetailState = {
  gamePath: string; polPath: string; build: string; polVersion: string;
  gameFound: boolean; viewerFound: boolean; registered: boolean;
  previousGame: string; previousPol: string; cache: string; downloaded: boolean; extracted: boolean;
};
let retailManaged = false;
const autoPatch = $<HTMLInputElement>("retail-auto");
const retail = dialog("retail");
const region = $<HTMLSelectElement>("retail-region");
const gamePath = $<HTMLInputElement>("retail-game");
const polPath = $<HTMLInputElement>("retail-pol");
const retailProgress = $<HTMLProgressElement>("retail-progress");
const retailPause = $<HTMLButtonElement>("retail-pause");
const clientButton = (id: string) => $<HTMLButtonElement>("retail-" + id);
const start = clientButton("start");
let scanned: RetailState | undefined;
let retailBusy = false, retailPaused = false, needsGame = false;
let next: "install" | "use" | "play" | "setup" | "scan" = "scan";
type RecordVersion = { local?: string; remote?: string; status: string };
type Versions = {game: RecordVersion; viewer: RecordVersion};
const field = (key: string) => (config.elements.namedItem(key) as HTMLInputElement).value;
let lastCheck: {key: string; game: string; lang: string; time: number; result: Versions} | undefined;

async function checkVersions(lang: string, game: string, pol: string, force = false) {
  const key = JSON.stringify([lang, game, pol]);
  if (!force && lastCheck && Date.now() - lastCheck.time < 60000 &&
    (lastCheck.key === key || (!pol && lastCheck.game === game && lastCheck.lang === lang)))
    return lastCheck.result;
  try {
    const result = await request<Versions>("retail", {operation:"versions", region:lang, gamePath:game, polPath:pol});
    if (result.game.remote && result.viewer.remote) lastCheck = {key, game, lang, result, time: Date.now()};
    return result;
  } catch { return undefined; }
}
async function updateRetail(lang: string, game: string, pol: string, previous?: Versions, enable?: boolean) {
  lastCheck = undefined;
  const result = await request<Versions | {skipped: true}>("retail", {
    operation: "autopatch", region:lang, gamePath:game, enable
  });
  if ("skipped" in result) return previous || await checkVersions(lang,game,pol,true);
  if (result.game.remote && result.viewer.remote)
    lastCheck = {key:JSON.stringify([lang,game,pol]), game,lang,time:Date.now(),result};
  return result;
}
function versionText(pair?: Versions) {
  const label = (r: RecordVersion) => {
    if (r.status === "current") return r.local + " · Current";
    if (r.status === "fresh") return "Initial update needed · " + r.remote;
    if (r.status === "different") return r.local + " · Available " + r.remote;
    return (r.local ? r.local + " · " : "") + "Check unavailable";
  };
  return pair ? "FFXI  " + label(pair.game) + "\nPlayOnline  " + label(pair.viewer) : "Version check unavailable.";
}
function needsPatch(v?: Versions) {
  return v && [v.game,v.viewer].some(r => r.status === "fresh" || r.status === "different");
}
function phase(stage: string) {
  const step = ["download", "extract", "setup", "sync", "ready"].indexOf(stage);
  $("journey").querySelectorAll("li").forEach((el,i) => {
    el.classList.toggle("done", i < step);
    el.classList.toggle("active", i === step);
  });
  retailPause.hidden = !retailBusy || stage !== "download";
}
function retailControls() {
  const valid = scanned && gamePath.value === scanned.gamePath && polPath.value === scanned.polPath;
  clientButton("register").disabled = !valid || !scanned?.gameFound || !scanned.viewerFound || scanned.registered;
  clientButton("patch").disabled = !valid || !scanned?.registered;
  clientButton("profile").disabled = !valid || !scanned?.gameFound;
  clientButton("extract").disabled = !scanned?.downloaded;
  clientButton("setup").disabled = !scanned?.extracted;
  start.disabled = retailBusy || !valid;
  start.textContent = retailBusy ? "Working…" : ({
    install:"Agree & install", use:"Set up SoulspireXI", play:account ? "Play" : "Sign in & play",
    setup:"Continue setup", scan:"Check installation"
  })[next];
}
function showInstall(s: RetailState) {
  scanned = s;
  gamePath.value = s.gamePath;
  polPath.value = s.polPath;
  text("retail-build", s.registered ? "Game and viewer detected" : s.gameFound ? "Game found" : "New installation");
  text("retail-registered", "Game · " + (s.previousGame || "Missing") +
    "\nViewer · " + (s.previousPol || "Missing"));
  text("retail-location", "Uses about 7.8 GB before extraction. By choosing Agree & download, you accept the regional Square Enix agreement. The older extractor may need Windows approval.\n" + s.cache);
  next = s.registered ? "use" : s.extracted ? "setup" : "install";
  $("retail-get").hidden = next !== "install";
  $("retail-choice").hidden = false;
  phase(s.registered ? "sync" : s.extracted ? "setup" : "download");
}
async function retailAction(operation: string, detect = false) {
  if (busy || retailBusy) return;
  if (operation === "play") { retail.close(); launchGame(); return; }
  if (operation === "patch" || operation === "register") lastCheck = undefined;
  retailBusy = true;
  const controls = retail.querySelectorAll<HTMLInputElement | HTMLButtonElement | HTMLSelectElement>("input,select,button");
  for (const el of controls) el.disabled = el !== retailPause;
  const installing = operation === "install";
  const lang = region.value;
  retailPaused = false;
  retailPause.textContent = "Pause";
  retailProgress.hidden = !["install","download","setup","use","extract"].includes(operation);
  retailProgress.removeAttribute("value");
  const message = (s: string) => text("retail-message", s);
  if (installing || operation === "download") phase("download");
  if (installing || operation === "setup" || operation === "use") {
    $<HTMLDetailsElement>("retail-tools").open = false;
    $("retail-get").hidden = true;
  }
  start.textContent = "Working…";
  text("retail-versions", "");
  message(operation === "setup" ? "Finish Square Enix setup. Select the viewer and the game." :
    operation === "extract" ? "Verifying archives. Keep the default extraction folder." : "Checking installation…");
  try {
    if (operation !== "use") {
      const result = await request<RetailState>("retail", {
        operation, region: lang, agreed: installing || operation === "download",
        quiet: installing && !$<HTMLInputElement>("retail-wizard").checked,
        gamePath: detect ? "" : gamePath.value, polPath: detect ? "" : polPath.value,
      });
      showInstall(result);
    }
    const s = scanned!;
    if (s.registered && ["install","setup","use"].includes(operation)) {
      phase("sync");
      message("Saving the detected game and checking both versions…");
      await request("retail", {operation:"use", region:lang, gamePath:s.gamePath});
      await load(undefined, true);
      message(autoPatch.checked ? "Checking for FFXI and PlayOnline updates…" : "Checking versions…");
      const v = await updateRetail(lang, s.gamePath, s.polPath, undefined, autoPatch.checked);
      text("retail-versions", versionText(v));
      message("Installing VanaCore and SoulspireXI files…");
      await request("sync");
      await load(undefined, true);
      next = "play";
      $("retail-choice").hidden = true;
      phase("ready");
      message(needsPatch(v) ? "SoulspireXI installed. Retail versions differ. Use PlayOnline for retail patches." :
        "SoulspireXI installed. Sign in with your server account.");
    } else if (operation === "patch") message("Finish any updates in PlayOnline, then choose Check again.");
    else if (operation === "download") message("Archives verified. Open the earlier extractor under troubleshooting.");
    else if (operation === "extract") message(s.extracted ? "Ready to continue setup." : "Open FFXISetup.exe in the folder you selected.");
    else if (s.registered) {
      message("Checking retail versions…");
      const v = await checkVersions(lang, s.gamePath, s.polPath, true);
      text("retail-versions", versionText(v));
      message(needsPatch(v) ? "An update is available. Keep automatic updates selected and choose Set up SoulspireXI." :
        "We’ll use this installation and sync the server files.");
    } else if (installing || operation === "setup") message("Setup closed before we found both components. Finish both installations, then check again.");
    else message(s.extracted ? "Setup files found. No download needed." :
      s.gameFound ? "Check the viewer and game folders under troubleshooting." : "Your download will resume if interrupted.");
  } catch (e) {
    if (scanned) showInstall(scanned);
    message(String(e) + (installing ? " Retry to reuse saved files. The earlier installer is under troubleshooting." : ""));
  } finally {
    retailBusy = false;
    for (const el of controls) el.disabled = false;
    retailProgress.hidden = retailPause.hidden = true;
    retailControls();
  }
}
retail.oncancel = (e) => { if (retailBusy) e.preventDefault(); };
retailPause.onclick = async () => {
  try {
    await call("pause", { paused: !retailPaused });
    retailPaused = !retailPaused;
    retailPause.textContent = retailPaused ? "Resume" : "Pause";
  } catch (e) { text("retail-message", String(e)); }
};
function resetRetail(detect: boolean) {
  scanned = undefined;
  gamePath.value = detect ? "" : field("ffxiPath");
  polPath.value = "";
  text("retail-build", "");
  text("retail-registered", "");
  text("retail-location", "");
  $("retail-get").hidden = true;
  $<HTMLDetailsElement>("retail-tools").open = false;
  void retailAction("scan", detect);
}
clientButton("open").onclick = () => {
  region.value = field("language") || "US";
  retail.showModal();
  autoPatch.checked = true;
  resetRetail(false);
};
region.onchange = () => resetRetail(true);
start.onclick = () => void retailAction(next);
gamePath.oninput = polPath.oninput = retailControls;
clientButton("detect").onclick = () => void retailAction("scan", true);
for (const op of ["scan", "license", "download", "extract", "setup", "patch", "register"])
  clientButton(op).onclick = () => void retailAction(op);
clientButton("recover").onclick = async () => {
  if (retailBusy || busy || !window.confirm("Restore the last verified game backup and pause automatic patching?")) return;
  retailBusy = true;
  try {
    text("retail-message", "Repairing installation");
    const restored = await request<{message: string}>("retail", {
      operation: "restore", region: region.value, gamePath: gamePath.value
    });
    autoPatch.checked = retailManaged = false;
    lastCheck = undefined;
    text("retail-message", restored.message);
  } catch (e) { text("retail-message", String(e)); }
  finally { retailBusy = false; }
};
clientButton("profile").onclick = () => {
  (config.elements.namedItem("ffxiPath") as HTMLInputElement).value = gamePath.value;
  retail.close();
  openSettings();
  (config.elements.namedItem("ffxiPath") as HTMLInputElement).focus();
};
$("news").onclick = () => {
  news = true;
  render();
};
$("patch").onclick = () => {
  news = false;
  render();
};
$("read").onclick = () => dialog("details").showModal();
type Layout = {
  mode: string;
  buttons: string;
  extended: string | null;
  guid: string | null;
  disableDetection: boolean;
};
type ControllerPreview = {
  layout: Layout;
  defaults: Layout;
  source: string;
  detected: Layout | null;
  importSource: string;
};
let controller: ControllerPreview | undefined;
let draft: Layout | undefined;
let padSession = 0;
const padImport = $<HTMLButtonElement>("pad-import");
const flags = ["Enable controller", "Vibration", "Sliders", "Hat switches",
  "Allow background input", "XInput", "Disable controller detection"];
// FFXI padsin000 indices. Preserve stick axes, directional pairs and reserved slots.
const assignments: [number, string][] = [
  [7, "Confirm"], [5, "Cancel"], [6, "Main menu"], [8, "Active window"],
  [0, "Auto-run"], [4, "Heal / lock target"], [1, "Ctrl macros"], [3, "Alt macros"],
  [2, "Change view"], [9, "Show / hide interface"], [10, "Stick controls menu"],
  [11, "Stick controls camera"], [12, "Logout window"], [25, "Screenshot"],
];
const xButtons = ["B", "X", "Y", "A", "D-pad right", "D-pad left", "D-pad up", "D-pad down",
  "LB", "LT", "Left stick click", "RB", "RT", "Right stick click", "Start", "Back"];

function renderPad(layout: Layout, source: string) {
  text("pad-source", source);
  const mode = layout.mode.split(",").map(Number);
  const buttons = layout.buttons.split(",").map(Number);
  function warn() {
    text("pad-warning", layout.disableDetection ? "Detection is off. No controller will work." :
      !mode[0] ? "Controller input is off." : "");
  }
  warn();
  $("pad-flags").replaceChildren(...flags.map((name, i) => {
    const label = document.createElement("label");
    const box = document.createElement("input");
    box.type = "checkbox";
    box.checked = i === 6 ? layout.disableDetection : !!mode[i];
    box.onchange = () => {
      if (i === 6) layout.disableDetection = box.checked;
      else mode[i] = Number(box.checked);
      layout.mode = mode.join(",");
      draft = layout;
      if (i === 5) renderButtons();
      warn();
    };
    label.append(box, " " + name);
    return label;
  }));
  function renderButtons() {
    $("pad-buttons").replaceChildren(...assignments.map(([index, name]) => {
      const label = document.createElement("label");
      const select = document.createElement("select");
      select.add(new Option("Unassigned", "-1"));
      const choices = mode[5] ? xButtons : Array.from({length: 128}, (_, n) => "Button " + (n + 1));
      choices.forEach((button, n) => select.add(new Option(button, String(n))));
      const value = buttons[index];
      if (value < -1 || value >= choices.length) select.add(new Option("Custom " + value, String(value)));
      select.value = String(value);
      select.onchange = () => {
        buttons[index] = Number(select.value);
        layout.buttons = buttons.join(",");
        draft = layout;
      };
      label.append(name, select);
      return label;
    }));
  }
  renderButtons();
}

const padPanel = $<HTMLDetailsElement>("controller");
const padReset = $<HTMLButtonElement>("pad-reset");
const padFields = ["username", "modernClientPath", "language", "ffxiPath"];
function scanning(active: boolean) {
  $<HTMLButtonElement>("pad-dx").disabled = active;
  padImport.disabled = active;
  padReset.disabled = active || !controller;
  $("pad-flags").inert = $("pad-buttons").inert = active;
  for (const id of ["update", "rollback"]) $<HTMLButtonElement>(id).disabled = active;
}
async function scanController(importing: boolean) {
  const session = padSession;
  scanning(true);
  text("pad-source", "Checking controller settings…");
  try {
    const context = Object.fromEntries(padFields.map(key => [key, field(key).trim()]));
    const preview = await request<ControllerPreview>("load", { controller: true, ...context });
    if (session !== padSession) return;
    controller = preview;
    if (!importing) renderPad({ ...preview.layout }, preview.source);
    else if (preview.detected) renderPad(draft = preview.detected, "Imported from " + preview.importSource);
    else {
      if (!$("pad-flags").childElementCount) renderPad({ ...preview.layout }, preview.source);
      text("pad-source", "No usable FFXI or Ashita controller settings found. Your layout is unchanged.");
    }
  } catch (e) {
    if (session === padSession) text("pad-source", String(e));
  } finally {
    if (session === padSession) scanning(false);
  }
}
padPanel.ontoggle = () => {
  if (padPanel.open && !controller && !padImport.disabled) scanController(false);
};
padImport.onclick = () => scanController(true);
padReset.onclick = () => {
  if (controller) renderPad(draft = { ...controller.defaults }, "VanaCore defaults");
};
function resetControllerPanel() {
  padSession++;
  controller = draft = undefined;
  padPanel.open = false;
  scanning(false);
  for (const id of ["pad-source", "pad-warning", "pad-buttons", "pad-flags"]) $(id).replaceChildren();
}
for (const key of padFields) {
  (config.elements.namedItem(key) as HTMLInputElement).oninput = resetControllerPanel;
}
function openSettings() {
  resetControllerPanel();
  dialog("sheet").showModal();
}
$("settings").onclick = openSettings;
$("add").onclick = () => dialog("prompt").showModal();
$("refresh").onclick = () =>
  task("Refreshing…", async () => {
    await refresh();
    text("message", "Signed channel verified");
  });
$("retry").onclick = () => retry();
$("pause").onclick = async () => {
  try {
    await call("pause", { paused: !paused });
    paused = !paused;
    text("pause", paused ? "Resume" : "Pause");
    if (paused) text("message", "Paused");
  } catch (e) {
    text("message", String(e));
  }
};
for (const action of ["verify", "sync", "play", "update"])
  $(action).onclick = () => {
    dialog("sheet").close();
    if (action === "play") launchGame(); else operation(action);
  };
$("rollback").onclick = () => {
  dialog("sheet").close();
  dialog("confirm").showModal();
};
$("restore").onclick = () => {
  dialog("confirm").close();
  operation("rollback");
};
document
  .querySelectorAll<HTMLElement>("[data-close]")
  .forEach((btn) => (btn.onclick = () => btn.closest("dialog")!.close()));
config.onsubmit = (e) => {
  e.preventDefault();
  if (padImport.disabled) return;
  const data: Record<string, unknown> = {};
  for (const el of config.querySelectorAll<HTMLInputElement>(
    "input[name],select[name]",
  )) {
    data[el.name] =
      el.type === "checkbox"
        ? el.checked
        : el.type === "number" || el.hasAttribute("data-num")
          ? Number(el.value)
          : el.value.trim();
  }
  if (draft) data.pendingController = draft;
  dialog("sheet").close("save");
  task("Saving settings…", () => load(data));
};
dialog("sheet").onclose = () => {
  resetControllerPanel();
  if (dialog("sheet").returnValue !== "save") secret.value = "";
  dialog("sheet").returnValue = "";
};
function switchTo(name: string) {
  name =
    Array.from(profile.options).find(
      (o) => o.value.toLowerCase() === name.toLowerCase(),
    )?.value ?? name;
  password = "";
  account = "";
  remembered = false;
  active = name;
  task("Opening profile…", () => load());
}
profile.onchange = () => switchTo(profile.value);
$<HTMLFormElement>("newProfile").onsubmit = (e) => {
  e.preventDefault();
  const name = $<HTMLInputElement>("name");
  dialog("prompt").close();
  switchTo(name.value);
  name.value = "";
};
async function initialize() {
  await __TAURI__.event.listen("transfer", ({ payload: p }) => {
    if (retailBusy) {
      if (!retailPaused) {
        text("retail-message", p.progress);
        if (p.stage) phase(p.stage);
        if (p.total > 0) retailProgress.value = 100 * p.completed / p.total;
        else retailProgress.removeAttribute("value");
      }
      return;
    }
    if (paused) return;
    text(
      "message",
      p.progress +
        (p.received ? " · " + (p.speed / 1e6).toFixed(2) + " MB/s" : ""),
    );
    progressBar.value = (100 * p.completed) / Math.max(1, p.total);
  });
  await call("profiles");
  await load(undefined, true);
}
let startupChecked = false;
task("Opening profile…", async () => {
  try {
    await initialize();
  } catch (e) {
    // The staged runner can restore the old pair on a local startup failure.
    // A network failure below must never cause rollback.
    await call("startup_failed").catch(() => {});
    throw e;
  }
  const ready = $("message").textContent || "";
  if (!startupChecked) {
    startupChecked = true;
    text("message", "Checking for launcher updates…");
    progressBar.hidden = false;
    progressBar.removeAttribute("value");
    try {
      const result = await request<{ exit?: boolean; message: string }>("startup");
      text("message", result.message || ready);
      if (result.exit) { restarting = true; return; }
    } catch (e) {
      text("message", "Launcher update skipped. Retry in Settings.");
      $("message").title = String(e);
    } finally {
      progressBar.hidden = true;
    }
  }
  try {
    await refresh();
  } catch {
    text("status", "Status unavailable");
  }
});
