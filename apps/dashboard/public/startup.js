import { transfer, host, closureImports, listen, resource } from "./transfer.js";
let observation;
const dom = createBindings(createDOM({listen}), {
  host, languageButton: "language",
  onLanguage(next) {
    document.cookie = "openlepus_lang=" + next + "; Path=/; Max-Age=31536000; SameSite=Strict";
  },
});
const browser = {
  ...dom,
  appendReservation(list, template, mac, ip, remove, onRemove) {
    dom.appendTemplate(list, template, [
      {selector:"input", id:mac},
      {selector:"input", position:1, id:ip},
      {selector:"button", id:remove, event:"click", action:onRemove},
    ]);
  },
  historyScrolled: dom.scrolled,
  revealEditor: dom.revealControlled,
  rowState(id, index, state) { dom.rowData(id, index, "state", state); },
  bindInspector: dom.bindTap,
  bindPlot(id, select, inspect, key) {
    dom.onData("range", value => select(Number(value)));
    dom.bindPointer(id, inspect, () => inspect(-1), key);
  },
  writeTable(id, rows) { dom.writeTable(id, JSON.parse(rows)); },
  labelTable(id, label, columns) { dom.labelTable(id, label, columns.split("\t")); },
  serviceOperation() { return crypto.randomUUID(); },
  loopback() { return ["127.0.0.1", "localhost", "[::1]"].includes(location.hostname); },
  async observe(path, id, body, chunk, ended) {
    observation?.release();
    const controller = new AbortController();
    const r = resource([chunk, ended], () => controller.abort());
    chunk = ended = null;
    observation = r;
    let status = 0, code = "";
    try {
      const response = await fetch(path, {
        method: "POST", body, signal: controller.signal, redirect: "error", cache: "no-store",
        headers: { "Content-Type": "application/json", Accept: "text/event-stream" },
      });
      status = response.status;
      code = response.headers.get("X-OpenLepus-Code") ?? "";
      if (response.status !== 200 || response.headers.get("Content-Type") !== "text/event-stream") return;
      const reader = response.body.pipeThrough(new TextDecoderStream("utf-8", {fatal:true})).getReader();
      while (r.active) {
        const {value, done} = await reader.read();
        if (done) break;
        for (let i = 0; i < value.length && r.active;) {
          let end = Math.min(i + 65536, value.length);
          const last = value.charCodeAt(end - 1);
          if (end < value.length && last >= 0xd800 && last <= 0xdbff) end--;
          r.callbacks[0](id, value.slice(i, end));
          i = end;
        }
      }
    } catch {
      // The subscription owns retry timing and rejects old generations.
    } finally {
      const done = r.callbacks[1];
      r.release();
      if (observation === r) {
        observation = undefined;
        done?.(id, status, code);
      }
    }
  },
  close() {
    dom.cancelTimer("batch");
    observation?.release();
    observation = undefined;
  }
};

try {
  const { instance } = await WebAssembly.instantiateStreaming(
    fetch("/web.wasm"), { browser, transfer, host, "moonbit:ffi": closureImports },
    { builtins: ["js-string"], importedStringConstants: "_" }
  );
  instance.exports._start();
} catch (error) {
  browser.attr("status", "data-state", "unavailable");
  browser.text("feedback", browser.meta("load-error"));
  console.error(error);
}
