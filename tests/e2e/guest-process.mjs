import {spawn} from "node:child_process";
import {mkdtemp, rm} from "node:fs/promises";

// The test can stop a machine early, abort during startup or reach normal
// teardown. Only the first stop signals the child. Always await stdio close.
export function ownGuest(t, args, {
  program = "qemu-system-aarch64", stdin = "ignore", stderr = "inherit",
  beforeStop, timeout, signal = t.signal,
} = {}) {
  signal.throwIfAborted();
  const vm = spawn(program, args, {stdio:[stdin, "pipe", stderr]});
  let error, timer, stopping = false;
  const closed = new Promise(resolve => {
    vm.once("error", cause => { error = cause; });
    vm.once("close", () => {
      clearTimeout(timer);
      signal.removeEventListener("abort", abort);
      resolve();
    });
  });
  function stop() {
    if (!stopping) {
      stopping = true;
      beforeStop?.();
      vm.kill("SIGKILL");
    }
    return closed;
  }
  function abort() { error ??= signal.reason; stop(); }
  signal.addEventListener("abort", abort, {once:true});
  if (timeout) timer = setTimeout(() => {
    error = new Error("guest deadline exceeded");
    stop();
  }, timeout);
  async function finish() {
    await closed;
    if (error) throw error;
  }
  t.after(async () => {
    await stop();
    if (error) t.diagnostic(error.message);
  });
  return {vm, stop, finish};
}

// Close sockets and the VM before discarding their backing files, including
// when preparing the disk or starting the independent peer fails.
export async function withGuestDirectory(prefix, run) {
  const dir = await mkdtemp("/tmp/openlepus-" + prefix + "-");
  try { return await run(dir); }
  finally { await rm(dir, {recursive:true, force:true}); }
}
