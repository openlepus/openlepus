// Pre-boot browser adapter. The Wasm client interprets the public snapshot.
const el = id => document.getElementById(id);
let source, retry, watchdog;
let view;
let locked = true;
let allowTransfer;
let loading;
const retryMs = 1000;
// A new connection must deliver its first event within the page-load budget.
const firstEventMs = 3000;
// Firmware repeats its current observation every five seconds.
const watchdogMs = 3 * 5000;

function controls() {
  if (view.check) view.check.disabled = locked;
  allowTransfer?.(!locked);
}

async function loadTransfer() {
  const module = await import("./transfer.js");
  await module.startRecovery();
  allowTransfer = module.allowTransfer;
  controls();
}

function stop() {
  clearTimeout(retry);
  clearTimeout(watchdog);
  if (source) {
    source.onmessage = source.onerror = null;
    source.close();
  }
  source = undefined;
}

const diagnostics = {
  bind(check, template, install, activity, note, progress) {
    view = {check: el(check), template: el(template), install,
      activity: el(activity), note: el(note), progress: el(progress)};
  },
  english: () => document.documentElement.lang === "en",
  writable: () => !!(view.template || el(view.install)),
  media(code, title, note, check, install) {
    const heading = document.querySelector("h1");
    heading.dataset.state = code;
    heading.textContent = title;
    view.note.textContent = note;
    if (!check && view.check) {
      view.check.form.remove();
      view.check = null;
    }
    if (view.template && install) {
      view.template.replaceWith(view.template.content);
      view.template = null;
    }
  },
  stage(code, text, busy, terminal, percent) {
    view.activity.dataset.state = code;
    view.activity.textContent = text;
    view.progress.hidden = percent < 0;
    if (percent >= 0) view.progress.value = percent / 100;
    locked = busy;
    controls();
    if (terminal) stop();
  },
  subscribe(path, receive) {
    function reconnect() {
      stop();
      receive("");
      retry = setTimeout(connect, retryMs);
    }
    function connect() {
      stop();
      try {
        source = new EventSource(path);
      } catch {
        reconnect();
        return;
      }
      source.onerror = reconnect;
      const arm = milliseconds => {
        clearTimeout(watchdog);
        watchdog = setTimeout(reconnect, milliseconds);
      };
      arm(firstEventMs);
      source.onmessage = event => {
        arm(watchdogMs);
        receive(event.data);
        // A dropped module fetch leaves the static controls disabled. Let
        // the next observation retry the load, without repeating an action.
        if (el(view.install)) {
          loading ??= loadTransfer().catch(() => { loading = undefined; });
        }
      };
    }
    window.addEventListener("pagehide", stop);
    window.addEventListener("pageshow", event => {
      if (event.persisted) {
        receive("");
        connect();
      }
    });
    const form = view.check?.form;
    if (form) {
      controls();
      form.onsubmit = async event => {
        event.preventDefault();
        view.check.disabled = true;
        try {
          const result = await fetch(form.action, {
            method: "POST", headers: {Accept: "application/json"},
          });
          if (!result.ok) reconnect();
        } catch {
          // Recover the observation, never replay a disk inspection.
          reconnect();
        } finally {
          controls();
        }
      };
    }
    connect();
  },
};

const { instance } = await WebAssembly.instantiateStreaming(fetch("/diagnostics.wasm"),
  { diagnostics }, { builtins: ["js-string"], importedStringConstants: "_" });
instance.exports._start();
