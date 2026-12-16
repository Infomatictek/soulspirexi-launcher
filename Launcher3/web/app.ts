type ProgressInfo = {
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
  username: string;
  saved: boolean;
  rollback: boolean;
  installed: boolean;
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

  const label = () =>
    text("cinematic-toggle", video.ended ? "Replay cinematic" :
      video.paused ? "Play cinematic" : "Pause cinematic");
  const play = () => { void video.play().catch(label); };

  video.muted = true;
  video.addEventListener("play", label);
  video.addEventListener("pause", label);
  video.addEventListener("ended", label);
  video.addEventListener("error", () => {
    button.hidden = true;
    video.hidden = true;
  });
  button.onclick = () => {
    if (video.ended) video.currentTime = 0;
    if (video.paused) play();
    else video.pause();
  };
  const applyMotionPreference = () => {
    if (reducedMotion.matches) {
      button.hidden = true;
      video.hidden = true;
      video.pause();
      if (video.hasAttribute("src")) {
        video.removeAttribute("src");
        video.load();
      }
      return;
    }
    video.hidden = false;
    button.hidden = false;
    if (!video.hasAttribute("src")) {
      video.src = media;
      play();
    }
    label();
  };
  reducedMotion.addEventListener("change", applyMotionPreference);
  applyMotionPreference();
}
setupCinematic();

const call = __TAURI__.core.invoke;
let active = "Default",
  paused = false,
  busy = false,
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
    busy = false;
    controls.forEach((n) => (n.disabled = false));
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
    text("version", "Preview 5 · " + data.manifestVersion);
    const current = data.tag === "v0.9.57-soulspire-native.36";
    const summary =
      "Warriors get new equipment and status icons. Flintlock now displays each hand independently, and Berserker axes move with your character.";
    patch = [
      {
        date: "VANACORE  /  " + data.tag,
        title: current ? "Warrior & Flintlock" : "VanaCore update",
        body: current ? summary + "\n\n" + data.notes : data.notes,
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
  text("version", model.updateChannel ? "Testing · Preview 5" : "Stable · Preview 5");
  text(
    "message",
    model.installed ? "VanaCore installed" : "Install VanaCore to get started",
  );
  text("sync", model.installed ? "Sync / Repair" : "Install");
  profile.replaceChildren(
    ...(await call<string[]>("profiles")).map((n) => new Option(n, n)),
  );
  profile.value = active;
  if (!initial) await refresh();
}
const once = $<HTMLInputElement>("once");
dialog("login").onclose = () => { once.value = ""; };
$<HTMLFormElement>("signIn").onsubmit = (event) => {
  event.preventDefault();
  password = once.value;
  dialog("login").close();
  operation("play");
};
function operation(action: string) {
  if (action === "play" && !account) {
    text("message", "Save your account name in Settings before playing.");
    dialog("sheet").showModal();
    (config.elements.namedItem("username") as HTMLInputElement).focus();
    return;
  }
  if (action === "play" && !remembered && !password) {
    text("account", account);
    dialog("login").showModal();
    return;
  }
  const transfer = ["play", "verify", "sync"].includes(action);
  task(
    "Checking signed release…",
    async () => {
      const r = await request<{ message: string }>(
        action,
        {},
        action === "play" ? password : "",
      );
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
const retail = dialog("retail");
const region = $<HTMLSelectElement>("retail-region");
const gamePath = $<HTMLInputElement>("retail-game");
const polPath = $<HTMLInputElement>("retail-pol");
const agreed = $<HTMLInputElement>("retail-agreed");
const retailProgress = $<HTMLProgressElement>("retail-progress");
const retailPause = $<HTMLButtonElement>("retail-pause");
let scanned: RetailState | undefined;
let retailBusy = false;
let retailPaused = false;
const clientButton = (id: string) => $<HTMLButtonElement>("retail-" + id);
function retailControls() {
  const valid = scanned && gamePath.value === scanned.gamePath && polPath.value === scanned.polPath;
  clientButton("register").disabled = !valid || !scanned?.gameFound || !scanned.viewerFound || scanned.registered;
  clientButton("patch").disabled = !valid || !scanned?.registered;
  clientButton("profile").disabled = !valid || !scanned?.gameFound;
  clientButton("download").disabled = !agreed.checked;
  clientButton("extract").disabled = !scanned?.downloaded;
  clientButton("setup").disabled = !scanned?.extracted;
}
async function retailAction(operation: string, detect = false) {
  if (busy || retailBusy) return;
  retailBusy = true;
  const running = operation === "download";
  const controls = retail.querySelectorAll<HTMLInputElement | HTMLButtonElement | HTMLSelectElement>("input,select,button");
  for (const el of controls) el.disabled = el !== retailPause;
  retailPaused = false;
  retailProgress.hidden = retailPause.hidden = !running;
  retailProgress.value = 0;
  retailPause.textContent = "Pause";
  const message = (s: string) => text("retail-message", s);
  message(running ? "Checking saved downloads…" : operation === "extract" ?
    "Verifying archives. Keep the default extraction folder." : "Checking installation…");
  try {
    scanned = await request<RetailState>("retail", {
      operation, region: region.value, agreed: agreed.checked,
      gamePath: detect ? "" : gamePath.value, polPath: detect ? "" : polPath.value,
    });
    gamePath.value = scanned.gamePath;
    polPath.value = scanned.polPath;
    text("retail-build", "FFXI manifest · " + (scanned.gameFound ? scanned.build : "Not found") +
      "\nPlayOnline · " + (scanned.viewerFound ? scanned.polVersion : "Not found"));
    text("retail-registered", "Game (0001) · " + (scanned.previousGame || "Missing") +
      "\nViewer (1000) · " + (scanned.previousPol || "Missing"));
    text("retail-location", "About 7.8 GB plus space for extraction and installation.\n" + scanned.cache);
    if (!scanned.gameFound) $<HTMLDetailsElement>("retail-get").open = true;
    if (running) message("All five archives verified. Choose Extract and keep the default folder.");
    else if (operation === "extract") message(scanned.extracted ? "Choose Run setup to install the game and viewer." : "Open FFXISetup.exe in the folder you selected.");
    else if (operation === "setup") message("Finish both installers, then choose Detect folders.");
    else if (operation === "patch") message("In PlayOnline, use Check Files for FINAL FANTASY XI. When finished, check folders again.");
    else if (operation === "license") message("Complete the agreement in your browser. After installation, choose Detect folders.");
    else message(scanned.registered ? "Both folders match Windows registration." :
      scanned.gameFound ? "Check the viewer folder and Windows registration." : "Choose a game folder or download the client.");
  } catch (e) {
    message(String(e));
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
  agreed.checked = false;
  scanned = undefined;
  gamePath.value = detect ? "" : (config.elements.namedItem("ffxiPath") as HTMLInputElement).value;
  polPath.value = "";
  text("retail-build", "");
  text("retail-registered", "");
  text("retail-location", "");
  void retailAction("scan", detect);
}
clientButton("open").onclick = () => {
  region.value = (config.elements.namedItem("language") as HTMLSelectElement).value || "US";
  retail.showModal();
  resetRetail(false);
};
region.onchange = () => resetRetail(true);
agreed.onchange = retailControls;
gamePath.oninput = polPath.oninput = retailControls;
clientButton("detect").onclick = () => void retailAction("scan", true);
for (const op of ["scan", "license", "download", "extract", "setup", "patch", "register"])
  clientButton(op).onclick = () => void retailAction(op);
clientButton("profile").onclick = () => {
  (config.elements.namedItem("ffxiPath") as HTMLInputElement).value = gamePath.value;
  retail.close();
  dialog("sheet").showModal();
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
$("settings").onclick = () => dialog("sheet").showModal();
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
    operation(action);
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
  dialog("sheet").close("save");
  task("Saving settings…", () => load(data));
};
dialog("sheet").onclose = () => {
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
        retailProgress.value = 100 * p.completed / Math.max(1, p.total);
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
      if (result.exit) return;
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
