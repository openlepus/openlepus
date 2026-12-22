import assert from "node:assert/strict";
import { request } from "node:https";

export function sessionCookie(headers) {
  const cookies = headers["set-cookie"];
  assert(cookies?.length === 1, "expected one session cookie");
  const [cookie, ...flags] = cookies[0].split("; ");
  assert(cookie.startsWith("__Host-openlepus-session="), "expected a host-only cookie");
  for (const flag of ["Path=/", "Secure", "HttpOnly", "SameSite=Strict", "Max-Age=1800"]) {
    assert(flags.includes(flag), "missing cookie attribute " + flag);
  }
  assert(!flags.some(flag => flag.startsWith("Domain=")));
  return cookie;
}

export async function openSession(origin, ca, username, password, {timeout = 8000} = {}) {
  const body = new URLSearchParams({username, password}).toString();
  const {status, headers} = await new Promise((resolve, reject) => {
    const req = request(origin + "/login", {
      method:"POST", ca, agent:false, timeout,
      headers:{origin, "content-type":"application/x-www-form-urlencoded", "content-length":Buffer.byteLength(body)},
    }, response => {
      response.on("error", reject);
      response.on("end", () => {
        if (response.complete) resolve({status:response.statusCode, headers:response.headers});
        else reject(new Error("incomplete sign-in response"));
      });
      response.resume();
    });
    req.on("error", reject);
    req.on("timeout", () => req.destroy(new Error("sign-in timeout")));
    req.end(body);
  });
  assert.equal(status, 303);
  assert.equal(headers.location, "/");
  assert.equal(headers["www-authenticate"], undefined);
  return sessionCookie(headers);
}

export async function submitSignIn(page, username, password, {accepted = true} = {}) {
  // Never capture form field values or render credentials in a trace.
  await page.locator('input[name="username"]').fill(username);
  await page.locator('input[name="password"]').fill(password);
  const response = page.waitForResponse(r =>
    new URL(r.url()).pathname === "/login" && r.request().method() === "POST");
  await page.locator('form[action="/login"] button').click();
  const result = await response;
  assert.equal(result.status(), accepted ? 303 : 401);
  assert.equal(result.headers()["www-authenticate"], undefined);
  if (accepted) {
    await page.waitForURL(url => url.pathname === "/");
  } else {
    await page.getByRole("alert").waitFor();
  }
}
