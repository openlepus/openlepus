import assert from "node:assert/strict";
import { once } from "node:events";
import { readFile } from "node:fs/promises";
import { connect, constants } from "node:http2";
import { connect as tls } from "node:tls";
import { openSession, sessionCookie } from "./management-login.mjs";
import { setupCard } from "./setup-card.mjs";
import { buildPath } from "./artifacts.mjs";

async function read(session, headers, data) {
  const stream = session.request(headers);
  if (data !== undefined) stream.end(data);
  const [head] = await once(stream, "response");
  const chunks = [];
  for await (const chunk of stream) chunks.push(chunk);
  return {head, body: Buffer.concat(chunks)};
}

async function requests(session, cookie, origin) {
  for (const [path, auth, status] of [
    ["/", undefined, 303], ["/", cookie, 200],
    ["/api/v1/system", cookie, 200], ["/api/v1/system", undefined, 401],
    ["/missing", cookie, 404],
  ]) {
    const {head, body} = await read(session, {":path":path, ...auth ? {cookie: auth} : {}});
    assert.equal(head[":status"], status, path);
    assert.equal(head["cache-control"], "no-store");
    assert.equal(head["x-frame-options"], "DENY");
    assert.equal(head["www-authenticate"], undefined);
    if (status === 303) assert.equal(head.location, "/login");
    if (status === 200) assert(body.length > 0);
  }

  await observations(session, cookie, origin);
  await stalledObservers(session, cookie, origin);

  const post = {":method":"POST", ":path":"/api/v1/config", "content-length":"2", "content-type":"application/json", cookie, origin};
  const expect = session.request({...post, expect:"100-continue"}, {endStream:false});
  await once(expect, "continue");
  const response = once(expect, "response");
  expect.end("{}");
  const [invalid] = await response;
  expect.resume();
  assert.equal(invalid[":status"], 400);

  // Both an incomplete body and a complete body with trailers must fail
  // without turning the next request into a new connection.
  for (const body of ["{", "{}"]) {
    const stream = session.request(post, {endStream:false,waitForTrailers:true});
    stream.on("error", () => {});
    stream.on("wantTrailers", () => stream.sendTrailers({"x-test":"end"}));
    const closed = new Promise(resolve => stream.once("close", resolve));
    stream.end(body);
    stream.resume();
    await closed;
    assert.equal(stream.rstCode, constants.NGHTTP2_PROTOCOL_ERROR);
    const result = await read(session, {cookie});
    assert.equal(result.head[":status"], 200);
  }

  for (let i = 0; i < 8; i++) {
    const slow = session.request({":path":"/web.wasm", cookie});
    slow.on("error", () => {});
    const [head] = await once(slow, "response");
    assert.equal(head[":status"], 200);
    const sibling = read(session, {":path":"/api/v1/system", cookie});
    slow.close(constants.NGHTTP2_CANCEL);
    const {body} = await sibling;
    JSON.parse(body);
  }
}

export async function negotiate(port) {
  const origin = "https://127.0.0.1:" + port;
  const ca = await readFile(buildPath("wired", "server.crt"));
  const {username, password} = setupCard("wired");
  const cookie = await openSession(origin, ca, username, password);
  for (const offer of [undefined, ["http/1.1"], ["http/1.1","h2"], ["h2","http/1.1"], ["h2"], ["unknown"]]) {
    const socket = tls({host:"127.0.0.1",port,ca,ALPNProtocols:offer});
    socket.setTimeout(12000, () => socket.destroy(new Error("ALPN timeout")));
    try {
      if (offer?.[0] === "unknown") {
        await assert.rejects(once(socket, "secureConnect"), {code:/^(ECONNRESET|ERR_SSL_.*)$/});
        continue;
      }
      await once(socket, "secureConnect");
      const expected = !offer ? false : offer.includes("h2") ? "h2" : "http/1.1";
      assert.equal(socket.alpnProtocol, expected);
      if (expected === "h2") {
        const session = connect(origin, {createConnection:() => socket});
        try {
          if (offer.length === 1) {
            const [settings] = await once(session, "remoteSettings");
            assert.equal(settings.maxConcurrentStreams, 16);
            assert.equal(settings.maxHeaderListSize, 16384);
            const body = new URLSearchParams({username, password}).toString();
            const {head} = await read(session, {
              ":method":"POST", ":path":"/login", origin,
              "content-type":"application/x-www-form-urlencoded", "content-length":Buffer.byteLength(body),
            }, body);
            assert.equal(head[":status"], 303);
            const current = sessionCookie(head);
            await requests(session, current, origin);
            const logout = await read(session, {":method":"POST", ":path":"/logout", origin, cookie:current}, "");
            assert.equal(logout.head[":status"], 303);
            const denied = await read(session, {":path":"/api/v1/system", cookie:current});
            assert.equal(denied.head[":status"], 401);
          } else assert.equal((await read(session, {cookie})).head[":status"], 200);
        } finally {
          session.destroy();
        }
      } else {
        socket.write("GET / HTTP/1.1\r\nHost: 127.0.0.1:" + port +
          "\r\nCookie: " + cookie + "\r\nConnection: close\r\n\r\n");
        let body = "";
        for await (const chunk of socket) body += chunk;
        assert.match(body.slice(0, 30), /^HTTP\/1.1 200/);
      }
    } finally {
      socket.destroy();
    }
  }
}

async function observations(session, cookie, origin) {
  const start = (input, site = origin) => {
    const body = JSON.stringify(input);
    const stream = session.request({
      ":method":"POST", ":path":"/api/v1/events", cookie, origin:site,
      "content-type":"application/json", "content-length":Buffer.byteLength(body),
    });
    stream.end(body);
    return stream;
  };
  const choice = {topics:["network.status", "system.uptime"], watch:"9"};
  const wrong = start(choice, "https://other.invalid");
  assert.equal((await once(wrong, "response"))[0][":status"], 403);
  wrong.resume();
  const unknown = start({...choice, topics:["unknown"]});
  const [error] = await once(unknown, "response");
  assert.equal(error[":status"], 400);
  assert.equal(error["x-openlepus-code"], "invalid_selection");
  unknown.resume();

  const live = start(choice);
  const [head] = await once(live, "response");
  assert.equal(head[":status"], 200);
  assert.equal(head["content-type"], "text/event-stream");
  assert.equal(head["cache-control"], "no-store");
  live.setEncoding("utf8");
  let messages = "";
  for await (const chunk of live) {
    messages += chunk;
    const records = messages.split("\n\n").slice(0,-1);
    const frames = records.map(record => JSON.parse(record.replace(/^data: */, "")));
    if (frames.some(f => f.type === "history" && f.watch === "9") &&
        frames.some(f => f.type === "snapshot" && f.revision === "1" && f.data["network.status"])) {
      const result = await read(session, {":path":"/api/v1/system", cookie});
      assert.equal(result.head[":status"], 200);
      live.close(constants.NGHTTP2_CANCEL);
      return;
    }
    assert(messages.length < 512 * 1024, "missing history or initial snapshot");
  }
  assert.fail("observation ended before a snapshot and history");
}

// Prevent the first network snapshot from fitting in the receive window.
// The browser can still read state and closed observations release slots.
async function stalledObservers(session, cookie, origin) {
  const body = JSON.stringify({topics:["network.status"]});
  const fields = {
    ":method":"POST", ":path":"/api/v1/events", cookie, origin,
    "content-type":"application/json", "content-length":body.length,
  };
  async function open(expected) {
    const stream = session.request(fields);
    stream.end(body);
    const [head] = await once(stream, "response");
    assert.equal(head[":status"], expected);
    return stream;
  }
  const settings = initialWindowSize => new Promise((resolve, reject) =>
    session.settings({initialWindowSize}, error => error ? reject(error) : resolve()));
  await settings(512);
  const pending = await Promise.all(Array.from({length:10}, () => open(200)));
  await Promise.all(pending.map(async stream => {
    if (!stream.readableLength) await once(stream, "readable");
    assert.equal(stream.state.localWindowSize, 0);
  }));
  (await open(503)).resume();
  const sibling = await read(session, {":path":"/api/v1/system", cookie});
  assert.equal(sibling.head[":status"], 200);
  JSON.parse(sibling.body);
  for (const stream of pending) stream.close(constants.NGHTTP2_CANCEL);
  await settings(65535);
  (await open(200)).close(constants.NGHTTP2_CANCEL);
}
