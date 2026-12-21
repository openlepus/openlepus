import { EventEmitter } from "node:events";

// One browser request, including all its subsequent frames.
// A replacement cannot satisfy a waiter for an uninterrupted observation.
class Observation extends EventEmitter {
  closed = false;

  waitForFrame({predicate, timeout = 30000}) {
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => finish(new Error("missing dashboard event")), timeout);
      const closed = () => finish(new Error("dashboard observation ended"));
      const received = frame => {
        try {
          if (predicate(frame)) finish(null, frame);
        } catch (error) {
          finish(error);
        }
      };
      const finish = (error, frame) => {
        clearTimeout(timer);
        this.off("frame", received);
        this.off("close", closed);
        if (error) reject(error);
        else resolve(frame);
      };
      if (this.closed) return closed();
      this.on("frame", received);
      this.on("close", closed);
    });
  }

  close() {
    if (this.closed) return;
    this.closed = true;
    this.emit("close");
  }
}

// Observe the text decoded for the real Wasm client. Don't open a second
// stream, buffer a clone of a live response, or intercept other requests.
export async function observeDashboard(page) {
  let current;
  const close = () => {
    current?.close();
    current = undefined;
  };
  page.on("close", close);
  await page.exposeBinding("dashboardObservation", ({frame}, id, payload, history) => {
    if (frame !== page.mainFrame()) return;
    if (payload === null) {
      close();
      current = new Observation();
      current.id = id;
      current.history = history;
      page.emit("observation", current);
    } else if (current?.id === id) {
      if (payload === "") close();
      else current.emit("frame", {payload});
    }
  });
  await page.addInitScript(() => {
    const instantiate = WebAssembly.instantiateStreaming.bind(WebAssembly);
    WebAssembly.instantiateStreaming = (source, imports, options) => {
      if (imports?.browser?.observe) {
        const observe = imports.browser.observe;
        imports.browser.observe = (path, id, body, chunk, end) => {
          const key = performance.timeOrigin + "/" + id;
          const publish = payload => window.dashboardObservation(key, payload);
          const leaving = () => publish("");
          window.addEventListener("pagehide", leaving, {once:true});
          window.dashboardObservation(key, null, Object.hasOwn(JSON.parse(body), "watch"));
          let pending = "";
          return observe(path, id, body, (generation, text) => {
            // A snapshot can open the trial editor synchronously. Record the
            // input before that callback starts the replacement selection.
            pending += text;
            const messages = pending.split("\n\n");
            pending = messages.pop();
            for (const message of messages) {
              if (message.startsWith("data:")) publish(message.slice(5).trimStart());
            }
            chunk(generation, text);
          }, end).finally(() => {
            window.removeEventListener("pagehide", leaving);
            publish("");
          });
        };
      }
      return instantiate(source, imports, options);
    };
  });
}
