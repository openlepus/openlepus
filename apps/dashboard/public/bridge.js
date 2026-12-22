import { transfer } from "./transfer.js";
const element = id => document.getElementById(id);
const language = () => document.documentElement.lang;
// Alternate text ships with its owning element. Only swap text nodes and
// display attributes, including the templates used for future rows.
function languageBindings(root, bindings) {
  for (const node of root.querySelectorAll("*")) {
    if (node instanceof HTMLTemplateElement && !languageBindings(node.content, bindings)) return null;
    for (const attr of node.attributes) {
      if (!attr.name.startsWith("data-l-")) continue;
      const key = attr.name.slice(7);
      const target = /^\d+$/.test(key) ? node.childNodes[Number(key)] :
        ["aria-label","aria-valuetext","title","content"].includes(key) && node.getAttributeNode(key);
      if (!target || ![Node.TEXT_NODE, Node.ATTRIBUTE_NODE].includes(target.nodeType)) return null;
      bindings.push([target, attr]);
    }
  }
  return bindings;
}

function formats() {
  return {
    time: new Intl.DateTimeFormat(language(), {
      hour: "2-digit", minute: "2-digit", second: "2-digit", hourCycle: "h23",
    }),
    count: new Intl.NumberFormat(language()),
  };
}
let format = formats();

function bindLanguage(changed) {
  const button = element("language");
  button.onmousedown = event => event.preventDefault();
  button.onclick = () => {
    const bindings = languageBindings(document, []);
    if (!bindings?.length) return;
    const next = language() === "en" ? "zh-CN" : "en";
    const active = document.activeElement;
    const top = active.getBoundingClientRect().top;
    for (const [target, alternate] of bindings) {
      const original = target.nodeValue;
      target.nodeValue = alternate.value;
      alternate.value = original;
    }
    document.documentElement.lang = next;
    format = formats();
    changed();
    if (active !== document.body) scrollBy(0, active.getBoundingClientRect().top - top);
    document.cookie = "openlepus_lang=" + next + "; Path=/; Max-Age=31536000; SameSite=Strict";
  };
}

async function post(path, type, body, done, ticket, linked, timeout = 0) {
  let operation = "";
  let message = "";
  let accepted = false;
  let code = "";
  try {
    const response = await fetch(path, {
      method: "POST", headers: { "Accept-Language": language(), "Content-Type": type }, body,
      ...(timeout ? { signal: AbortSignal.timeout(timeout) } : {}),
    });
    // A proxy error page has no localized management message.
    if (response.headers.has("X-OpenLepus-Code")) {
      code = response.headers.get("X-OpenLepus-Code");
      message = await response.text();
      accepted = response.ok;
      operation = response.headers.get("X-OpenLepus-Operation") ?? "";
    }
  } catch { /* The network or the management address may have changed. */ }
  if (linked(ticket, operation)) done(accepted, message, code);
}

let observation;
const timers = new Map();
const browser = {
  language, bindLanguage,
  loopback() { return ["127.0.0.1", "localhost", "[::1]"].includes(location.hostname); },
  value(id) { return element(id).value; },
  setValue(id, value) { element(id).value = value; },
  checked(id) { return element(id).checked; },
  setChecked(id, value) { element(id).checked = value; },
  disabled(id, value) { element(id).disabled = value; },
  readOnly(id, value) { element(id).readOnly = value; },
  focus(id) { element(id).focus(); },
  async readDiskSample(path, done) {
    let status = 0, body = "";
    try {
      const response = await fetch(path, {cache:"no-store", signal:AbortSignal.timeout(4000)});
      status = response.status;
      if (status === 200 && response.body) {
        // The router can stream a short result without Content-Length.
        const reader = response.body.getReader();
        const bytes = new Uint8Array(32);
        let used = 0;
        try {
          for (;;) {
            const {done, value} = await reader.read();
            if (done) {
              body = new TextDecoder("utf-8", {fatal:true}).decode(bytes.subarray(0, used));
              break;
            }
            if (value.byteLength > bytes.length - used) {
              await reader.cancel();
              break;
            }
            bytes.set(value, used);
            used += value.byteLength;
          }
        } finally {
          reader.releaseLock();
        }
      } else {
        await response.body?.cancel();
      }
    } catch { status = 0; }
    done(status, body);
  },
  writeProgress(id, percent) {
    const bar = element(id);
    bar.hidden = percent < 0;
    if (percent >= 0) bar.value = percent / 100;
  },
  writeTable(id, rows) {
    const region = element(id);
    const table = document.createElement("table");
    table.createTHead().insertRow();
    const body = table.createTBody();
    for (const cells of JSON.parse(rows)) {
      const row = body.insertRow();
      for (const value of cells) row.insertCell().textContent = value;
    }
    region.replaceChildren(table);
    region.scrollTop = region.scrollLeft = 0;
  },
  labelTable(id, label, columns) {
    const table = element(id).querySelector("table");
    table.setAttribute("aria-label", label);
    const header = table.tHead.rows[0];
    columns.split("\t").forEach((name, index) => {
      const cell = header.cells[index] ?? document.createElement("th");
      cell.scope = "col";
      cell.textContent = name;
      if (!cell.parentNode) header.append(cell);
    });
  },
  historyScrolled(id, reset) {
    const list = element(id);
    if (reset) list.scrollTop = 0;
    return list.scrollTop > 0;
  },
  networkProbe(body, done) {
    (async () => {
      const response = await fetch("/api/v1/diagnostics/probe", {
        method:"POST", body, cache:"no-store", redirect:"error",
        headers:{"Content-Type":"application/json"}, signal:AbortSignal.timeout(6000),
      });
      if (!response.ok || !response.body) return "";
      const reader = response.body.getReader();
      const decoder = new TextDecoder("utf-8", {fatal:true});
      let size = 0, text = "";
      try {
        for (;;) {
          const {done, value} = await reader.read();
          if (done) return text + decoder.decode();
          size += value.byteLength;
          if (size > 131072) { await reader.cancel(); return ""; }
          text += decoder.decode(value, {stream:true});
        }
      } finally { reader.releaseLock(); }
    })().then(done, () => done(""));
  },
  diagnosticRead(path, done) {
    (async () => {
      const response = await fetch(path, {cache:"no-store", signal:AbortSignal.timeout(5000)});
      if (!response.ok || !response.body) return "";
      const reader = response.body.getReader();
      const decoder = new TextDecoder();
      let size = 0, text = "";
      try {
        while (true) {
          const {done, value} = await reader.read();
          if (done) return text + decoder.decode();
          size += value.byteLength;
          if (size > 1048576) {
            await reader.cancel();
            return "";
          }
          text += decoder.decode(value, {stream:true});
        }
      } finally {
        reader.releaseLock();
      }
    })().then(done, () => done(""));
  },
  submit(path, body, done, ticket, linked) {
    post(path, "application/json", body, done, ticket, linked);
  },
  serviceOperation() { return crypto.randomUUID(); },
  serviceSubmit(path, resultPath, body, done, ticket, linked) {
    if (!resultPath) return post(path, "application/json", body, done, ticket, linked, 15000);
    // The manager or HTTPS listener can disappear before writing its response.
    // Only the read-only endpoint may be contacted again.
    post(path, "application/json", body, async (ok, message, code) => {
      if (ok || (message && code !== "service_restart_unknown")) return done(ok, message);
      const deadline = performance.now() + 13000;
      while (performance.now() < deadline && linked(ticket, "")) {
        await new Promise(resolve => setTimeout(resolve, 400));
        try {
          const response = await fetch(resultPath, {
            method:"POST", headers:{"Accept-Language":language(),"Content-Type":"application/json"},
            body, signal:AbortSignal.timeout(1500), cache:"no-store",
          });
          const code = response.headers.get("X-OpenLepus-Code");
          if (code && code !== "service_restart_unknown") {
            const result = await response.text();
            if (linked(ticket, "")) done(response.ok, result);
            return;
          }
        } catch { /* The management socket can still be reopening. */ }
      }
      if (linked(ticket, "")) done(false, "");
    }, ticket, linked, 3000);
  },
  async serviceSnapshot(ticket, managerPath, networkPath, done) {
    async function read(path) {
      try {
        const response = await fetch(path, {cache:"no-store", signal:AbortSignal.timeout(5000)});
        const text = response.ok ? await response.text() : "";
        return text.length <= 512 ? text : "";
      } catch { return ""; }
    }
    const [lan, manager, network] = await Promise.all([read("/api/v1/service/restart"),read(managerPath),read(networkPath)]);
    done(ticket, lan, manager, network);
  },
  has(id) { return element(id) !== null; },
  text(id, value) {
    const node = element(id);
    // Once Wasm owns this field, static labels must never replace live data.
    node.removeAttribute("data-l-0");
    if (node.textContent !== value) node.textContent = value;
  },
  attr(id, key, value) {
    const node = element(id);
    if (key === "aria-valuetext") node.removeAttribute("data-l-" + key);
    node.setAttribute(key, value);
  },
  percentStyle(id, property, value) { element(id).style.setProperty(property, value + "%"); },
  enable(id) { element(id).disabled = false; },
  onChange(id, action) { element(id).onchange = action; },
  onClick(id, action) { element(id).onclick = action; },
  revealEditor(id) {
    const toggle = element(id);
    const panel = element(toggle.getAttribute("aria-controls"));
    if (panel.getBoundingClientRect().bottom > innerHeight)
      toggle.scrollIntoView({block:"start"});
  },
  onToggle(id, changed) {
    const node = element(id);
    node.ontoggle = () => changed(node.open);
    // Browser history may restore an open disclosure before Wasm starts.
    if (node.open) changed(true);
  },
  trimRows(id, count) {
    const list = element(id);
    while (list.childElementCount > count) list.lastElementChild.remove();
  },
  appendReservation(list, template, mac, ip, remove, onRemove) {
    const rows = element(list);
    const index = rows.childElementCount;
    const row = element(template).content.firstElementChild.cloneNode(true);
    const [device, address] = row.querySelectorAll("input");
    const button = row.querySelector("button");
    device.id = mac;
    address.id = ip;
    button.id = remove;
    button.onclick = () => onRemove(index);
    rows.appendChild(row);
  },
  rowState(id, index, state) {
    const row = element(id).children[index];
    if (row.dataset.state !== state) row.dataset.state = state;
  },
  writeRow(id, template, index, ...values) {
    const list = element(id);
    const row = list.children[index] ??
      list.appendChild(element(template).content.firstElementChild.cloneNode(true));
    values.forEach((value, i) => {
      const cell = row.children[i];
      if (cell.textContent !== value) cell.textContent = value;
    });
  },
  load(key) { try { return localStorage.getItem(key) ?? ""; } catch { return ""; } },
  save(key, value) { try { localStorage.setItem(key, value); } catch {} },
  systemTheme(changed) {
    const scheme = matchMedia("(prefers-color-scheme: dark)");
    changed(scheme.matches);
    scheme.addEventListener("change", event => changed(event.matches));
  },
  async copy(id, result) {
    try { await navigator.clipboard.writeText(element(id).textContent); }
    catch { result(false); return; }
    result(true);
  },
  clockMs: Date.now,
  localTime: ms => format.time.format(ms),
  localCount: n => format.count.format(n),
  bindInspector(id, select, key) {
    const plot = element(id);
    // A tap selects. Starting a vertical scroll must not pause the chart.
    plot.onclick = event => {
      const { left, width } = plot.getBoundingClientRect();
      select(Math.max(0, Math.min(1, (event.clientX - left) / width)));
    };
    plot.onkeydown = event => {
      if (key(event.key)) event.preventDefault();
    };
  },
  bindPlot(id, select, inspect, key) {
    document.querySelectorAll("[data-range]").forEach(button => {
      button.onclick = () => select(Number(button.dataset.range));
    });
    const plot = element(id);
    function at(event) {
      const { left, width } = plot.getBoundingClientRect();
      inspect(Math.max(0, Math.min(1, (event.clientX - left) / width)));
    }
    plot.onpointermove = at;
    plot.onpointerdown = at;
    plot.onpointerleave = event => { if (event.pointerType !== "touch") inspect(-1); };
    plot.onblur = () => inspect(-1);
    plot.onkeydown = event => {
      if (key(event.key)) event.preventDefault();
    };
  },
  bind(hide, restore) {
    window.addEventListener("pagehide", hide);
    window.addEventListener("pageshow", event => { if (event.persisted) restore(); });
  },
  schedule(name, token, ms, callback) {
    clearTimeout(timers.get(name));
    if (ms > 0) timers.set(name, setTimeout(callback, ms, token));
  },
  async observe(path, id, body, chunk, ended) {
    const controller = new AbortController();
    observation = controller;
    let invalid = false;
    try {
      const response = await fetch(path, {
        method: "POST", body, signal: controller.signal, redirect: "error", cache: "no-store",
        headers: { "Content-Type": "application/json", Accept: "text/event-stream" },
      });
      invalid = response.status === 400 && response.headers.get("X-OpenLepus-Code") === "invalid_selection";
      if (response.status !== 200 || response.headers.get("Content-Type") !== "text/event-stream") return;
      const reader = response.body.pipeThrough(new TextDecoderStream("utf-8", {fatal:true})).getReader();
      while (observation === controller) {
        const {value, done} = await reader.read();
        if (done) break;
        for (let i = 0; i < value.length && observation === controller;) {
          let end = Math.min(i + 65536, value.length);
          const last = value.charCodeAt(end - 1);
          if (end < value.length && last >= 0xd800 && last <= 0xdbff) end--;
          chunk(id, value.slice(i, end));
          i = end;
        }
      }
    } catch {
      // The subscription owns retry timing and rejects old generations.
    } finally {
      controller.abort();
      if (observation === controller) {
        observation = undefined;
        ended(id, invalid);
      }
    }
  },
  close() {
    clearTimeout(timers.get("batch"));
    observation?.abort();
    observation = undefined;
  }
};

try {
  const { instance } = await WebAssembly.instantiateStreaming(
    fetch("/web.wasm"), { browser, transfer },
    { builtins: ["js-string"], importedStringConstants: "_" }
  );
  instance.exports._start();
} catch (error) {
  browser.attr("status", "data-state", "unavailable");
  browser.text("feedback", document.querySelector('meta[name="load-error"]').content);
  console.error(error);
}
