import assert from "node:assert/strict";
import { once } from "node:events";
import { readFile } from "node:fs/promises";
import { connect, constants } from "node:http2";
import { connect as tls } from "node:tls";
import { buildPath } from "./artifacts.mjs";

async function read(session, headers) {
  const stream = session.request(headers);
  const [head] = await once(stream, "response");
  const chunks = [];
  for await (const chunk of stream) chunks.push(chunk);
  return {head, body: Buffer.concat(chunks)};
}

async function requests(session, authorization, origin) {
  const [settings] = await once(session, "remoteSettings");
  assert.equal(settings.maxConcurrentStreams, 16);
  assert.equal(settings.maxHeaderListSize, 16384);
  for (const [path, auth, status] of [
    ["/", undefined, 401], ["/", authorization, 200],
    ["/api/v1/system", authorization, 200], ["/", "Basic YmFk", 401],
    ["/missing", authorization, 404],
  ]) {
    const {head, body} = await read(session, {":path":path, ...auth ? {authorization: auth} : {}});
    assert.equal(head[":status"], status, path);
    assert.equal(head["cache-control"], "no-store");
    assert.equal(head["x-frame-options"], "DENY");
    if (status === 401) assert.match(head["www-authenticate"], /^Basic /);
    if (status === 200) assert(body.length > 0);
  }

  const post = {":method":"POST", ":path":"/api/v1/config", "content-length":"2", "content-type":"application/json", authorization, origin};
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
    const result = await read(session, {authorization});
    assert.equal(result.head[":status"], 200);
  }

  for (let i = 0; i < 8; i++) {
    const slow = session.request({":path":"/web.wasm", authorization});
    slow.on("error", () => {});
    const [head] = await once(slow, "response");
    assert.equal(head[":status"], 200);
    const sibling = read(session, {":path":"/api/v1/system", authorization});
    slow.close(constants.NGHTTP2_CANCEL);
    const {body} = await sibling;
    JSON.parse(body);
  }
}

export async function negotiate(port) {
  const origin = "https://127.0.0.1:" + port;
  const ca = await readFile(buildPath("wired", "server.crt"));
  const password = (await readFile(buildPath("wired", "password"), "utf8")).trim();
  const authorization = "Basic " + Buffer.from("admin:" + password).toString("base64");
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
          if (offer.length === 1) await requests(session, authorization, origin);
          else assert.equal((await read(session, {authorization})).head[":status"], 200);
        } finally {
          session.destroy();
        }
      } else {
        socket.write("GET / HTTP/1.1\r\nHost: 127.0.0.1:" + port +
          "\r\nAuthorization: " + authorization + "\r\nConnection: close\r\n\r\n");
        let body = "";
        for await (const chunk of socket) body += chunk;
        assert.match(body.slice(0, 30), /^HTTP\/1.1 200/);
      }
    } finally {
      socket.destroy();
    }
  }
}
