// Browser primitives shared by the Dashboard and pre-boot Wasm clients.
const el = id => document.getElementById(id);
export const closureImports = { make_closure: (fn, environment) => fn.bind(null, environment) };

// Release drops callbacks before cancelling host work. Queued events and
// late promises use the same empty cell, so they cannot retain or call Wasm.
export function resource(callbacks, cancel = () => {}) {
  return {
    callbacks, active: true,
    release() {
      if (!this.active) return;
      this.active = false;
      this.callbacks = [];
      cancel();
    },
  };
}

export function listen(target, type, callback, prevent = false) {
  const r = resource([callback], () => target.removeEventListener(type, listener));
  const listener = event => {
    if (!r.active) return;
    if (prevent) event.preventDefault();
    r.callbacks[0](event);
  };
  target.addEventListener(type, listener);
  return r;
}

export const host = {
  release: r => r.release(),
  scope: () => new Set(),
  keep(scope, r) {
    for (const entry of scope) if (!entry.active) scope.delete(entry);
    scope.add(r);
  },
  clear(scope) {
    for (const entry of scope) entry.release();
    scope.clear();
  },
  on(id, type, prevent, callback) {
    return listen(el(id), type, () => callback(), prevent);
  },
  onForm(id, callback) { return listen(el(id).form, "submit", () => callback(), true); },
  page(hide, restore) {
    const r = resource([hide, restore], () => {
      window.removeEventListener("pagehide", hidden);
      window.removeEventListener("pageshow", shown);
    });
    const hidden = event => {
      r.callbacks[0]?.(event.persisted);
      if (!event.persisted) r.release();
    };
    const shown = event => { if (event.persisted) r.callbacks[1]?.(); };
    window.addEventListener("pagehide", hidden);
    window.addEventListener("pageshow", shown);
    return r;
  },
  timer(ms, callback) {
    const r = resource([callback], () => clearTimeout(timer));
    const timer = setTimeout(() => {
      const done = r.callbacks[0];
      r.release();
      done?.();
    }, ms);
    return r;
  },
  monotonic: () => performance.now(),
  copy(id, done) {
    const r = resource([done]);
    Promise.resolve().then(() => navigator.clipboard.writeText(el(id).textContent)).then(() => true, () => false).then(ok => {
      const callback = r.callbacks[0];
      r.release();
      callback?.(ok);
    });
    return r;
  },
  has: id => !!el(id),
  value: id => el(id).value,
  checked: id => el(id).checked,
  setChecked: (id, value) => { el(id).checked = value; },
  isDisabled: id => el(id).disabled,
  disabled: (id, value) => { if (el(id)) el(id).disabled = value; },
  valid: id => el(id).reportValidity(),
  action: id => el(id).form.action,
  file: id => el(id).files[0] ?? null,
  fileName: file => file?.name ?? "",
  fileSize: file => Math.min(file?.size ?? 0, 2147483647),
  byte: (buffer, i) => buffer[i],
  read(file, start, end, done) {
    const r = resource([done]);
    file.slice(start, end).arrayBuffer().then(bytes => {
      const callback = r.callbacks[0];
      r.release();
      callback?.(new Uint8Array(bytes));
    }, () => {
      const callback = r.callbacks[0];
      r.release();
      callback?.(new Uint8Array());
    });
    return r;
  },
  bufferSize: buffer => buffer.length,
  request(method, path, body, timeout, limit, done) {
    const controller = new AbortController();
    let completed = false;
    const r = resource([done], () => { clearTimeout(timer); if (!completed) controller.abort(); });
    const timer = timeout > 0 ? setTimeout(() => controller.abort(), timeout) : undefined;
    (async () => {
      try {
        const response = await fetch(path, {
          method, ...(method === "POST" ? {body} : {}), signal: controller.signal,
          cache: "no-store", redirect: "error",
          headers: {"Accept": "application/json", "Accept-Language": document.documentElement.lang, "Content-Type": "application/json"},
        });
        const reader = response.body?.getReader();
        const decoder = new TextDecoder("utf-8", {fatal: true});
        let text = "", size = 0;
        if (reader) {
          try {
            for (;;) {
              const {done, value} = await reader.read();
              if (done) { text += decoder.decode(); break; }
              size += value.byteLength;
              if (size > limit) { await reader.cancel(); throw new Error("Response limit"); }
              text += decoder.decode(value, {stream: true});
            }
          } finally { reader.releaseLock(); }
        }
        return [response.status, text, response.headers.get("X-OpenLepus-Code") ?? "",
          response.headers.get("X-OpenLepus-Operation") ?? ""];
      } catch { return [0, "", "", ""]; }
    })().then(result => {
      completed = true;
      const callback = r.callbacks[0];
      r.release();
      callback?.(...result);
    });
    return r;
  },
  upload(file, path, confirmation, timeout, sent, received) {
    const xhr = new XMLHttpRequest();
    const r = resource([sent, received], () => {
      xhr.upload.onprogress = xhr.onprogress = xhr.onloadend = null;
      if (xhr.readyState !== XMLHttpRequest.DONE) xhr.abort();
    });
    xhr.upload.onprogress = event => r.callbacks[0]?.(event.loaded, event.total, event.lengthComputable);
    const result = complete => {
      const callback = r.callbacks[1];
      const values = [xhr.status, xhr.responseText, xhr.getResponseHeader("X-OpenLepus-Code") ?? "",
        xhr.getResponseHeader("X-OpenLepus-Operation") ?? "", complete];
      if (complete) r.release();
      callback?.(...values);
    };
    xhr.onprogress = () => result(false);
    xhr.onloadend = () => result(true);
    xhr.open("POST", path);
    xhr.timeout = timeout;
    xhr.setRequestHeader("Content-Type", "application/octet-stream");
    xhr.setRequestHeader("Accept-Language", document.documentElement.lang);
    if (confirmation) xhr.setRequestHeader("X-OpenLepus-Confirm", confirmation);
    xhr.send(file);
    return r;
  },
  events(path, receive, failed) {
    let source;
    const r = resource([receive, failed], () => {
      if (source) { source.onmessage = source.onerror = null; source.close(); }
    });
    try {
      source = new EventSource(path);
      source.onmessage = event => r.callbacks[0]?.(event.data);
      source.onerror = () => r.callbacks[1]?.();
    } catch { queueMicrotask(() => r.callbacks[1]?.()); }
    return r;
  },
  availability(callback) {
    return listen(document, "openlepus-transfer", event => callback(event.detail));
  },
  setAvailability(enabled) {
    document.dispatchEvent(new CustomEvent("openlepus-transfer", {detail: enabled}));
  },
  loadRecovery(timeout, done) {
    const controller = new AbortController();
    const r = resource([done], () => { clearTimeout(timer); controller.abort(); });
    const timer = setTimeout(() => controller.abort(), timeout);
    (async () => {
      try {
        const {instance} = await WebAssembly.instantiateStreaming(
          fetch("/recovery.wasm", {signal: controller.signal}),
          {host, transfer, "moonbit:ffi": closureImports},
          {builtins: ["js-string"], importedStringConstants: "_"});
        if (!r.active) return false;
        instance.exports._start();
        return true;
      } catch { return false; }
    })().then(ok => {
      const callback = r.callbacks[0];
      r.release();
      callback?.(ok);
    });
    return r;
  },
};

export const transfer = {
  english: () => document.documentElement.lang === "en",
  text: (id, value) => { el(id).textContent = value; },
  progress(id, percent) {
    const bar = el(id);
    bar.hidden = percent < 0;
    if (percent >= 0) bar.value = percent / 100;
  },
};
