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
    if (code === "restarting" && location.origin === "https://rescue.local") {
      openRouter(activity);
    }
  },
};

// Follow a device-reported restart with read-only requests. The new origin
// must pass normal browser certificate checks. Never replay the upload.
function openRouter(activity) {
  const link = document.createElement("a");
  link.href = "https://router.local/";
  link.referrerPolicy = "no-referrer";
  link.textContent = "https://router.local";
  activity.after(link);
  const english = diagnostics.english();
  activity.textContent = english
    ? "Restarting. Stay connected by cable. The dashboard will open when the router is ready."
    : "正在重启，请保持网线连接。路由器就绪后将自动打开管理页面。";
  const deadline = performance.now() + 120000;
  function check() {
    if (performance.now() >= deadline) {
      activity.textContent = english
        ? "Router not reached. Reconnect the cable to renew your lease, then open the dashboard below. If Rescue returns, check the installation status. Check certificate warnings against the kit."
        : "暂时无法连接路由器。请重新插拔网线以更新租约，再打开下方管理页面。若回到救援模式，请查看安装状态。若出现证书警告，请核对验收包中的证书。";
      return;
    }
    const probe = new Image();
    probe.referrerPolicy = "no-referrer";
    const timer = setTimeout(retry, 5000);
    function retry() {
      clearTimeout(timer);
      probe.onload = probe.onerror = null;
      probe.removeAttribute("src");
      setTimeout(check, 2000);
    }
    probe.onerror = retry;
    probe.onload = () => {
      clearTimeout(timer);
      location.replace(link.href);
    };
    probe.src = new URL("/mark.webp", link.href).href;
  }
  setTimeout(check, 5000);
}

const {instance} = await WebAssembly.instantiateStreaming(fetch("/diagnostics.wasm"),
  {diagnostics, host, "moonbit:ffi": closureImports},
  {builtins: ["js-string"], importedStringConstants: "_"});
instance.exports._start();
