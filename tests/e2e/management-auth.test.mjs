import assert from "node:assert/strict";
import {mkdtemp, readFile, rm} from "node:fs/promises";
import {connect as http2,constants} from "node:http2";
import {request} from "node:https";
import {once} from "node:events";
import test from "node:test";
import {buildPath} from "./artifacts.mjs";
import {loopbackPort} from "./loopback.mjs";
import {sessionCookie} from "./management-login.mjs";
import {boot} from "./router-lab.mjs";
import {setupCard} from "./setup-card.mjs";

  test("Fresh Linux images use OpenLepus form and API sessions",
    {timeout:90000}, async t => {
    const dir = await mkdtemp("/tmp/openlepus-owner-");
    t.after(() => rm(dir, {recursive:true,force:true}));
    const card = setupCard("device");
    assert.equal(card.username, "openlepus");
    const username = card.username;
    const ca = await readFile(buildPath("device", "server.crt"));
    const port = await loopbackPort();
    const origin = "https://127.0.0.1:" + port;
    let phase = "boot";
    t.after(() => t.diagnostic("management session phase: " + phase));
    const router = boot(t, dir, "router", [["wan","01:01"],["lan","02:01"]], port, {
      wired:{embedded:true,wan:"eth1",lan:"eth0"},
    });
    await router.expect([/^routing ready wan=eth1 lan=eth0$/, /^OpenLepus OS  manager ready$/]);

    async function call(path, {method="GET", headers={}, body=""} = {}) {
      phase = method + " " + path;
      return new Promise((resolve,reject) => {
        const req = request(origin + path, {
          method, ca, agent:false, signal:AbortSignal.timeout(8000),
          headers:{...headers, ...body ? {"content-length":Buffer.byteLength(body)} : {}},
        }, response => {
          const chunks = [];
          let size = 0;
          response.on("data", chunk => {
            size += chunk.length;
            if (size > 32768) return req.destroy(new Error("unexpected management response size"));
            chunks.push(chunk);
          });
          response.on("error",reject);
          response.on("end", () => {
            try {
            assert(response.complete, "incomplete management response");
            assert.equal(response.headers["www-authenticate"], undefined);
            const text = Buffer.concat(chunks).toString();
            assert(!text.includes(card.password), "management reply exposed the private password");
            resolve({status:response.statusCode,headers:response.headers,body:text});
            } catch (error) { reject(error); }
          });
        });
        req.on("error",reject);
        req.end(body);
      });
    }
    const login = (password, cookie="", suppliedOrigin=origin) => call("/login", {
      method:"POST", headers:{origin:suppliedOrigin,"content-type":"application/x-www-form-urlencoded",cookie},
      body:new URLSearchParams({username,password}).toString(),
    });
    const api = headers => call("/api/v1/system", {headers});
    const basic = "Basic " + Buffer.from(username + ":" + card.password).toString("base64");
    assert.equal((await call("/")).status,303);
    assert.equal((await api()).status,401);
    const page = await call("/login");
    assert.equal(page.status,200);
    assert(page.body.includes(`value="${username}"`));
    assert.equal((await login(card.password,"","https://other.test")).status,403);
    assert.equal((await login("invalid-test-password")).status,401);
    assert.equal((await api({authorization:basic})).status,401);
    assert.equal((await call("/", {headers:{authorization:basic}})).status,303);

    const first = await login(card.password);
    assert.equal(first.status,303);
    const old = sessionCookie(first.headers);
    assert.equal((await api({cookie:old})).status,200);
    const rotated = await login(card.password,old);
    assert.equal(rotated.status,303);
    const current = sessionCookie(rotated.headers);
    assert(current !== old, "sign-in did not rotate the session");
    assert.equal((await api({cookie:old})).status,401);
    assert.equal((await api({cookie:current})).status,200);

    const h2 = http2(origin,{ca});
    let transportError;
    h2.on("error", error => { transportError = error; });
    t.after(() => h2.destroy());
    async function h2api(credentials) {
      phase = "HTTP2 /api/v1/system";
      return new Promise((resolve,reject) => {
        const stream = h2.request({":path":"/api/v1/system",...credentials});
        let fields, length = 0;
        const chunks = [];
        stream.on("error",reject);
        stream.on("response", head => { fields = head; });
        stream.on("data", chunk => {
          length += chunk.length;
          if (length > 32768) return stream.destroy(new Error("unexpected HTTP2 response size"));
          chunks.push(chunk);
        });
        stream.on("end", () => {
          try {
            assert.equal(fields?.["www-authenticate"],undefined);
            if (fields[":status"] === 200) JSON.parse(Buffer.concat(chunks).toString());
            else assert.equal(length,0);
            resolve(fields[":status"]);
          } catch (error) { reject(error); }
        });
        stream.end();
      });
    }
    assert.equal(await h2api({cookie:current}),200);
    assert.equal(await h2api({authorization:basic}),401);
    for (let i=0;i<8;i++) {
      phase = "HTTP2 cancelled download with sibling API";
      const slow = h2.request({":path":"/web.wasm",cookie:current});
      slow.on("error", () => {});
      const [head] = await once(slow,"response");
      assert.equal(head[":status"],200);
      const closed = once(slow,"close");
      const sibling = h2api({cookie:current});
      slow.close(constants.NGHTTP2_CANCEL);
      assert.equal(await sibling,200);
      await closed;
    }
    phase = "authenticated observation before logout";
    const choice = JSON.stringify({topics:["system.uptime"]});
    const live = h2.request({":method":"POST",":path":"/api/v1/events",cookie:current,origin,
      "content-type":"application/json","content-length":Buffer.byteLength(choice)});
    live.end(choice);
    const [observation] = await once(live,"response", {signal:AbortSignal.timeout(8000)});
    assert.equal(observation[":status"],200);
    await once(live,"data", {signal:AbortSignal.timeout(8000)});
    live.resume();
    const revoked = once(live,"close", {signal:AbortSignal.timeout(8000)});
    assert.equal((await call("/logout", {method:"POST",headers:{cookie:current,origin:"https://other.test"}})).status,403);
    assert.equal((await api({cookie:current})).status,200);
    const logout = await call("/logout", {method:"POST",headers:{cookie:current,origin}});
    assert.equal(logout.status,303);
    phase = "revoked observation closes";
    await revoked;
    assert.equal(live.rstCode,constants.NGHTTP2_NO_ERROR);
    assert(logout.headers["set-cookie"]?.some(value => value.includes("Max-Age=0")));
    assert.equal((await api({cookie:current,authorization:basic})).status,401);
    assert.equal((await api({authorization:basic})).status,401);
    assert.equal(await h2api({cookie:current,authorization:basic}),401);
    assert.equal(await h2api({authorization:basic}),401);
    assert.equal((await call("/logout")).status,405);
    phase = "HTTP2 close";
    const closed = once(h2,"close");
    h2.close();
    await closed;
    if (transportError) throw transportError;
  });
