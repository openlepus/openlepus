// tcpdump -tt -nn -K on the isolated IPv4 link. Do not forward tcpdump text,
// addresses, port numbers, sequence numbers or options into test output.
const packet = /^(\d{1,10}\.\d{1,9}) IP ([\d.]{7,15})\.(\d{1,5}) > ([\d.]{7,15})\.(\d{1,5}): Flags \[([FSRP.UWEe]{1,9})\], .*, length (\d{1,5})$/;
const loopback = "127.0.0.1";
const server = "10.42.0.1";

function allowed(client, host, port) {
  if (host === loopback) return client === loopback;
  const peer = /^10\.42\.0\.(\d{1,3})$/.exec(client);
  return host === server && port === 443 && peer && +peer[1] > 1 && +peer[1] < 255;
}

// A new SYN after connection setup can be a browser retry on a reused tuple.
// Keep the first close visible even when data segments fill the timeline.
export function tcpSummary(text, serverPort) {
  if (!Number.isInteger(serverPort) || serverPort < 1 || serverPort > 65535) return "no-syn";
  const events = [];
  let toServer = 0, toClient = 0;
  let peer, start, established = false, more = false, close;
  for (const line of text.split("\n")) {
    if (line.length > 512) continue;
    const match = packet.exec(line);
    if (!match) continue;
    const [, stamp, src, sport, dst, dport, flags, length] = match;
    const outbound = +dport === serverPort;
    const port = outbound ? +sport : +dport;
    if (port < 1 || port > 65535 || port === serverPort || +length > 65535) continue;
    if (!outbound && +sport !== serverPort) continue;
    const client = outbound ? src : dst, host = outbound ? dst : src;
    const syn = outbound && flags.includes("S") && !/[.FR]/.test(flags);
    if (!peer) {
      if (!syn || !allowed(client, host, serverPort)) continue;
      peer = {client, host, port};
      start = +stamp;
    }
    if (client !== peer.client || host !== peer.host || port !== peer.port) continue;
    if (syn && (established || close)) break;
    if (!syn) established = true;
    const ms = Math.round((+stamp - start) * 1000);
    if (ms < 0 || ms > 120000) continue;
    const direction = outbound ? "c>s" : "s>c";
    if (outbound) toServer += +length;
    else toClient += +length;
    if (!close && /[FR]/.test(flags)) {
      close = direction + ":" + (flags.includes("R") ? "R" : "F") + "@" + ms + "ms";
    }
    if (events.length < 24) events.push(ms + ":" + direction + ":" + flags + "/" + +length);
    else more = true;
  }
  if (!peer) return "no-syn";
  return "first-close=" + (close ?? "none") + " observed-bytes(c>s/s>c)=" +
    toServer + "/" + toClient + " " + events.join(" ") + (more ? " ..." : "");
}
