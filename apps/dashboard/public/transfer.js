transfer.english = () => transfer.language() === "en";
Object.assign(host, channel("openlepus-transfer"), {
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
          headers: {"Accept": "application/json", "Accept-Language": transfer.language(), "Content-Type": "application/json"},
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
    xhr.setRequestHeader("Accept-Language", transfer.language());
    if (confirmation) xhr.setRequestHeader("X-OpenLepus-Confirm", confirmation);
    xhr.send(file);
    return r;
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
});
