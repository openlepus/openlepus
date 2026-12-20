import assert from "node:assert/strict";
import {readFile} from "node:fs/promises";
import {get} from "node:https";
import {setTimeout as delay} from "node:timers/promises";
import {buildPath} from "./artifacts.mjs";
import {setupCard} from "./setup-card.mjs";

export async function expectWeb(port, identity) {
  const card = setupCard(identity);
  const ca = await readFile(buildPath(identity, "server.crt"));
  for (let attempt = 0; attempt < 8; attempt++) {
    const status = await new Promise(resolve => {
      const request = get({hostname:"127.0.0.1", port, ca, path:"/api/v1/system",
        auth:card.username + ":" + card.password, agent:false, signal:AbortSignal.timeout(2000)}, response => {
        response.resume();
        resolve(response.statusCode);
      });
      request.once("error", () => resolve(0));
    });
    if (status === 200) return;
    await delay(250);
  }
  assert.fail("authenticated Web API did not recover");
}
