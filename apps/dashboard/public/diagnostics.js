import {host, closureImports} from "./transfer.js";
const el = id => document.getElementById(id);
const diagnostics = {
  english: () => document.documentElement.lang === "en",
  media(code, title, note, check, install) {
    const heading = document.querySelector("h1");
    heading.dataset.state = code;
    heading.textContent = title;
    el("media-note").textContent = note;
    if (!check) el("check")?.form.remove();
    const template = el("install-template");
    if (template && install) template.replaceWith(template.content);
  },
  stage(code, text, percent) {
    const activity = el("activity");
    activity.dataset.state = code;
    activity.textContent = text;
    const progress = el("write-progress");
    progress.hidden = percent < 0;
    if (percent >= 0) progress.value = percent / 100;
  },
};

const {instance} = await WebAssembly.instantiateStreaming(fetch("/diagnostics.wasm"),
  {diagnostics, host, "moonbit:ffi": closureImports},
  {builtins: ["js-string"], importedStringConstants: "_"});
instance.exports._start();
