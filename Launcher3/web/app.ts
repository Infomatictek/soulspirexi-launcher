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
    ...["settings", "play", "refresh", "add", "verify", "sync"].map((id) =>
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
    text("version", "Preview 2 · " + data.manifestVersion);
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
async function load(save?: Record<string, unknown>) {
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
  text("version", model.updateChannel ? "Testing · Preview 2" : "Stable · Preview 2");
  text(
    "message",
    model.installed ? "VanaCore installed" : "Install VanaCore to get started",
  );
  text("sync", model.installed ? "Sync / Repair" : "Install");
  profile.replaceChildren(
    ...(await call<string[]>("profiles")).map((n) => new Option(n, n)),
  );
  profile.value = active;
  await refresh();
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
task("Opening profile…", async () => {
  await __TAURI__.event.listen("transfer", ({ payload: p }) => {
    if (paused) return;
    text(
      "message",
      p.progress +
        (p.received ? " · " + (p.speed / 1e6).toFixed(2) + " MB/s" : ""),
    );
    progressBar.value = (100 * p.completed) / Math.max(1, p.total);
  });
  await call("profiles");
  await load();
});
