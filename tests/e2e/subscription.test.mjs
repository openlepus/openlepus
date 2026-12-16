import assert from "node:assert/strict";
import { EventEmitter } from "node:events";
import test from "node:test";
import { subscriptionOnReload } from "./router-lab.mjs";

test("a reconnect during reload cannot supply the next document's snapshot", {timeout:2000}, async () => {
  const page = new EventEmitter();
  const main = {};
  page.mainFrame = () => main;
  page.waitForEvent = (name, {predicate}) => new Promise(resolve => {
    function observe(value) {
      if (predicate(value)) {
        page.off(name, observe);
        resolve(value);
      }
    }
    page.on(name, observe);
  });
  function socket(id) {
    return {
      async waitForEvent(name, {predicate}) {
        assert.equal(name, "framereceived");
        const frame = {payload:JSON.stringify({type:"snapshot", data:{id}})};
        assert(predicate(frame));
        return frame;
      },
    };
  }
  const current = socket(3);
  page.reload = async () => {
    page.emit("websocket", socket(1));
    page.emit("framenavigated", {});
    page.emit("websocket", socket(2));
    page.emit("framenavigated", main);
    page.emit("websocket", current);
  };
  let fresh = false;
  page.locator = selector => {
    assert.equal(selector, "#status[data-state=fresh]");
    return {async waitFor() { fresh = true; }};
  };
  const result = await subscriptionOnReload(page);
  assert(fresh);
  assert.equal(result.socket, current);
  assert.deepEqual(result.data, {id:3});
  assert.equal(page.listenerCount("framenavigated"), 0);
});
