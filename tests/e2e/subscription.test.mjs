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
  function feed(id) {
    return {
      async waitForFrame({predicate}) {
        const frame = {payload:JSON.stringify({type:"snapshot", data:{id}})};
        assert(predicate(frame));
        return frame;
      },
    };
  }
  const current = feed(3);
  page.reload = async () => {
    page.emit("observation", feed(1));
    page.emit("framenavigated", {});
    page.emit("observation", feed(2));
    page.emit("framenavigated", main);
    page.emit("observation", current);
  };
  let fresh = false;
  page.locator = selector => {
    assert.equal(selector, "#status[data-state=fresh]");
    return {async waitFor() { fresh = true; }};
  };
  const result = await subscriptionOnReload(page);
  assert(fresh);
  assert.equal(result.feed, current);
  assert.deepEqual(result.data, {id:3});
  assert.equal(page.listenerCount("framenavigated"), 0);

  const editor = {...feed(4), history:true};
  const watching = await subscriptionOnReload(page, {history:true, navigate:async () => {
    page.emit("observation", {...feed(2), history:true});
    page.emit("framenavigated", main);
    page.emit("observation", current);
    page.emit("observation", editor);
  }});
  assert.equal(watching.feed, editor);
  assert.deepEqual(watching.data, {id:4});
  assert.equal(page.listenerCount("framenavigated"), 0);
});
