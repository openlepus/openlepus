const lang = new URLSearchParams(location.search).get("lang") || navigator.language;
const chinese = lang.startsWith("zh");
view.lang(chinese ? "zh-CN" : "en");
let state,
  update,
  timer,
  busy = false,
  online = false;
async function request(body) {
  if (busy) return;
  view.disable("#save,#confirm,#cancel", true);
  busy = true;
  clearTimeout(timer);
  if (body) view.inert("editor", true);
  try {
    const response = await fetch("/switch", {
      method: body ? "POST" : "GET",
      body,
      cache: "no-store",
      headers: { "X-OpenLepus": "switch" },
      signal: AbortSignal.timeout(4000),
    });
    const data = await response.arrayBuffer();
    if (!response.ok || data.byteLength !== 5860) {
      online = false;
      update(response.status === 409 ? 409 : 500);
    } else {
      state = new DataView(data);
      online = true;
      update(body ? 201 : 200);
    }
  } catch (error) {
    online = false;
    update(500);
  } finally {
    busy = false;
    view.toggle("health", "data-live", online);
    const pending = Boolean(state && state.getUint16(24));
    view.toggleClass("trial", "active", pending);
    if (body && online && pending && state.getUint16(152) >= 6) view.center("trial");
    view.disable("#confirm,#cancel", !online || !pending);
    if (pending && state.getUint16(152) === 6 && state.getUint8(964) & 4 && !state.getUint8(983))
      view.disabled("confirm", true);
    view.inert("editor", pending);
    view.inert("netform", !online || pending);
    view.disable("#scope,[data-port],#save,#reset", !online || pending);
    timer = setTimeout(() => request(), 1000);
  }
}
function syncMode() {
  const auto = view.input("autoip") === "1";
  view.hideLabel("autoip", +view.input("scope") !== 0);
  if (auto) view.value("dhcp", "0");
  view.disable("#dhcp,#lanip", auto);
}
const ui = {
  chinese: () => chinese,
  syncMode,
  word: (i) => state.getUint16(i),
  counter: (i) => state.getBigUint64(i).toString(),
  mac: (i) =>
    Array.from({ length: 6 }, (_, j) =>
      state
        .getUint8(i + j)
        .toString(16)
        .padStart(2, "0"),
    ).join(":"),
  input: view.input,
  text: view.text,
  value: view.value,
  socket(id, on, label) {
    view.toggleChild(id, ".jack", "up", on);
    view.childText(id, "small", label);
  },
  table(id, data, empty) {
    // Cells contain only formatted counters, addresses or fixed labels.
    const rows = data ? data.split("\n").map(row => row.split("\t")) : [];
    const template = id === "matrix" ? "matrix-row" : id === "traffic" ? "wide-row" : "short-row";
    view.table(id, rows, template, empty, "empty-row", id === "matrix" ?
      (dataset, j, value) => { if (j) dataset.mode = value; } : null);
  },
  mark(port) { view.press("port", port); },
  send(revision, port, flags, native, tags) {
    const data = new DataView(new ArrayBuffer(port >= 6 ? 28 : 24));
    data.setInt32(0, revision);
    data.setUint8(4, port);
    data.setUint8(5, flags);
    data.setUint16(6, native);
    if (tags) tags.split(",").forEach((tag, i) => data.setUint16(8 + 2 * i, Number(tag)));
    if (!busy) request(data);
  },
  mount(receive, select, submit, finish, network) {
    view.mount("app", chinese ? "zh" : "en");
    update = receive;
    view.on("scope", "change", () => network(2 + Number(view.input("scope"))));
    view.on("netform", "input", () => view.text("netnote", ""));
    view.on("netform", "change", syncMode);
    view.on("netreset", "click", () => { if (online && !busy) network(0); });
    view.on("netform", "submit", () => { if (online && !busy) network(1); });
    view.on("confirm", "click", () => { if (online && !busy) finish(1); });
    view.on("cancel", "click", () => { if (online && !busy) finish(2); });
    view.choices("port", port => { if (!view.isInert("editor")) select(port); });
    view.on("reset", "click", () => select(view.selected("port")));
    view.on("editor", "input", () => view.text("note", ""));
    view.on("editor", "submit", () => { if (online && !busy) submit(); });
    request();
  },
};
try {
  const { instance } = await WebAssembly.instantiateStreaming(
    fetch("/switch.wasm"),
    { ui },
    { builtins: ["js-string"], importedStringConstants: "_" },
  );
  instance.exports._start();
} catch (error) {
  view.text("app", chinese
    ? "无法加载管理界面，请刷新重试。"
    : "Management UI failed to load. Reload to retry.");
  console.error(error);
}
