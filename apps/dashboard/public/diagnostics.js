import {host, transfer, closureImports} from "./transfer.js";
const diagnostics = {
  english: () => transfer.language() === "en",
  media(code, title, note, check, install) {
    transfer.status("h1", code, title);
    transfer.text("media-note", note);
    if (!check) transfer.removeForm("check");
    if (install) transfer.activate("install-template");
  },
  stage(code, text, percent) {
    transfer.status("#activity", code, text);
    transfer.progress("write-progress", percent);
    if (code === "restarting" && location.origin === "https://rescue.local") openRouter();
  },
};

// Follow a device-reported restart with read-only requests. The new origin
// must pass normal browser certificate checks. Never replay the upload.
function openRouter() {
  const target = transfer.revealLink("#activity + a");
  const english = diagnostics.english();
  transfer.text("activity", english
    ? "Restarting. Stay connected by cable. The dashboard will open when the router is ready."
    : "正在重启，请保持网线连接。路由器就绪后将自动打开管理页面。");
  const deadline = performance.now() + 120000;
  function check() {
    if (performance.now() >= deadline) {
      transfer.text("activity", english
        ? "Router not reached. Reconnect the cable to renew your lease, then open the dashboard below. If Rescue returns, check the installation status. Check certificate warnings against the kit."
        : "暂时无法连接路由器。请重新插拔网线以更新租约，再打开下方管理页面。若回到救援模式，请查看安装状态。若出现证书警告，请核对验收包中的证书。");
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
      location.replace(target);
    };
    probe.src = new URL("/mark.webp", target).href;
  }
  setTimeout(check, 5000);
}

const {instance} = await WebAssembly.instantiateStreaming(fetch("/diagnostics.wasm"),
  {diagnostics, host, "moonbit:ffi": closureImports},
  {builtins: ["js-string"], importedStringConstants: "_"});
instance.exports._start();
