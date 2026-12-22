// Browser APIs for both Wasm-GC clients. Only the first slot header is previewed.
const el = id => document.getElementById(id);
let header;
let input, install, bar;
let approval, approve;
let transferring = false;
let allowed = false;
export function allowTransfer(enabled) {
  allowed = enabled;
  for (const control of [install, input, approval, approve]) {
    if (control) control.disabled = transferring || !allowed;
  }
}
export const transfer = {
  english: () => document.documentElement.lang === "en",
  bindRecovery(repair, code, confirmation) {
    approval = el(code);
    approve = el(confirmation);
    if (!approval || !approve) throw new Error("Missing recovery controls");
    return !!el(repair);
  },
  byte: i => header[i],
  text(id, value) { el(id).textContent = value; },
  progress(percent) {
    bar.hidden = percent < 0;
    bar.value = percent / 100;
  },
  authorized: () => !approval || (approve.checked && /^[a-f0-9]{16}$/.test(approval.value)),
  lock(busy) {
    transferring = busy;
    allowTransfer(allowed);
  },
  init(select, start, headerStart, headerEnd, bundle, button, progress) {
    input = el(bundle);
    install = el(button);
    bar = el(progress);
    // An unrelated operation may temporarily disable this input while a
    // local read is pending. Only a new selection or submit supersedes it.
    let preview;
    input.onchange = async () => {
      const file = input.files[0];
      preview = file;
      if (approve) approve.checked = false;
      select(file?.name || "", 0);
      if (!file) return;
      const bytes = await file.slice(headerStart, headerEnd).arrayBuffer().catch(() => null);
      if (!bytes || preview !== file || input.files[0] !== file) return;
      preview = undefined;
      header = new Uint8Array(bytes);
      select(file.name, Math.min(file.size, 2147483647));
    };
    install.onclick = () => {
      if (!input.reportValidity()) return;
      preview = undefined;
      start();
    };
  },
  send(path, sent, received, receipt) {
    const xhr = new XMLHttpRequest();
    xhr.open("POST", path);
    xhr.timeout = 150000;
    xhr.setRequestHeader("Content-Type", "application/octet-stream");
    xhr.setRequestHeader("Accept-Language", document.documentElement.lang);
    if (approval) xhr.setRequestHeader("X-OpenLepus-Confirm", approval.value);
    xhr.upload.onprogress = e => {
      if (e.lengthComputable) sent(Math.floor(e.loaded * 100 / e.total));
    };
    const lines = () => xhr.responseText.trim().split("\n");
    xhr.onprogress = () => {
      if (approval && xhr.responseText.endsWith("\n")) received(lines().at(-1), "", false);
    };
    xhr.onloadend = () => {
      if (approval) {
        const code = xhr.status ? lines().at(-1) : "";
        received(code, "", true);
      } else {
        const code = xhr.getResponseHeader("X-OpenLepus-Code");
        receipt(xhr.getResponseHeader("X-OpenLepus-Operation") ?? "");
        received(code || "", code ? xhr.responseText : "", true);
      }
    };
    xhr.send(input.files[0]);
  }
};

export async function startRecovery() {
  // Bound the body as well as the headers. A stalled stream must release
  // the pending load so a later firmware observation can retry it.
  const request = new AbortController();
  const timer = setTimeout(() => request.abort(), 10000);
  try {
    const response = fetch("/recovery.wasm", {signal:request.signal});
    const { instance } = await WebAssembly.instantiateStreaming(response,
      { transfer }, { builtins: ["js-string"], importedStringConstants: "_" });
    instance.exports._start();
  } finally {
    clearTimeout(timer);
  }
}
