// Browser APIs for both Wasm-GC clients. Only the first slot header is previewed.
const el = id => document.getElementById(id);
let header;
export const transfer = {
  english: () => document.documentElement.lang === "en",
  repair: () => !!el("repair"),
  byte: i => header[i],
  text(id, value) { el(id).textContent = value; },
  progress(percent) {
    const bar = el("upload-progress");
    bar.hidden = percent < 0;
    bar.value = percent / 100;
  },
  authorized: () => !el("approval") || (el("approve").checked && /^[a-f0-9]{16}$/.test(el("approval").value)),
  lock(busy) {
    for (const id of ["install", "bundle", "approval", "approve"]) {
      if (el(id)) el(id).disabled = busy;
    }
  },
  init(select, start) {
    const input = el("bundle");
    const prompt = el("filename").textContent;
    input.onchange = async () => {
      const file = input.files[0];
      if (el("approve")) el("approve").checked = false;
      select(file?.name || prompt, 0);
      if (!file) return;
      const bytes = await file.slice(256,768).arrayBuffer().catch(() => null);
      if (!bytes) return;
      if (input.files[0] !== file || input.disabled) return;
      header = new Uint8Array(bytes);
      select(file.name, Math.min(file.size, 2147483647));
    };
    el("install").onclick = () => input.reportValidity() && start();
    if (el("approval")) el("install").disabled = false;
  },
  send(path, sent, received) {
    const xhr = new XMLHttpRequest();
    const recovery = el("approval");
    xhr.open("POST", path);
    xhr.timeout = 150000;
    xhr.setRequestHeader("Content-Type", "application/octet-stream");
    xhr.setRequestHeader("Accept-Language", document.documentElement.lang);
    if (recovery) xhr.setRequestHeader("X-OpenLepus-Confirm", recovery.value);
    xhr.upload.onprogress = e => {
      if (e.lengthComputable) sent(Math.floor(e.loaded * 100 / e.total));
    };
    const lines = () => xhr.responseText.trim().split("\n");
    xhr.onprogress = () => {
      if (recovery && xhr.responseText.endsWith("\n")) received(lines().at(-1), "", false);
    };
    xhr.onloadend = () => {
      if (recovery) {
        const code = xhr.status ? lines().at(-1) : "";
        received(code, "", true);
      } else {
        const code = xhr.getResponseHeader("X-OpenLepus-Code");
        received(code || "", code ? xhr.responseText : "", true);
      }
    };
    xhr.send(el("bundle").files[0]);
  }
};

if (el("approval")) {
  const { instance } = await WebAssembly.instantiateStreaming(fetch("/recovery.wasm"),
    { transfer }, { builtins: ["js-string"], importedStringConstants: "_" });
  instance.exports._start();
}
