import assert from "node:assert/strict";
import {readFile} from "node:fs/promises";
import {get} from "node:https";
import {setTimeout as delay} from "node:timers/promises";
import {buildPath} from "./artifacts.mjs";
import {openSession} from "./management-login.mjs";
import {setupCard} from "./setup-card.mjs";

export async function systemStatus(origin, ca, cookie) {
  return new Promise(resolve => {
    const request = get(origin + "/api/v1/system", {
      ca, headers:{cookie}, agent:false, signal:AbortSignal.timeout(2000),
    }, response => {
      response.resume();
      resolve(response.statusCode);
    });
    request.once("error", () => resolve(0));
  });
}

export async function waitWeb(origin, ca, card, previous) {
  let cookie = previous;
  for (let attempt = 0; attempt < 8; attempt++) {
    if (!cookie) {
      // A cold listener may still be coming up. Retry using only test credentials.
      cookie = await openSession(origin, ca, card.username, card.password, {timeout:2000}).catch(() => undefined);
    }
    if (cookie) {
      const status = await systemStatus(origin, ca, cookie);
      if (status === 200) return cookie;
      if (status === 401 && !previous) cookie = undefined;
    }
    await delay(250);
  }
  assert.fail("authenticated Web API did not recover");
}

export async function expectWeb(port, identity) {
  const card = setupCard(identity);
  const ca = await readFile(buildPath(identity, "server.crt"));
  await waitWeb("https://127.0.0.1:" + port, ca, card);
}
