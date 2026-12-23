// Process boundary for JS APIs still used by guest and image suites.
// Native tests supply the events and check the observations.
import {EventEmitter} from "node:events";
import {readFileSync} from "node:fs";
import {buildPath} from "../artifacts.mjs";
import {checkCommandEntries} from "../command-archive.mjs";
import {checkSystemFiles} from "../system-libraries.mjs";
import {auditBusybox, readNewc} from "../image-busybox-audit.mjs";
import {payloadSizes, tfBuild} from "../device-archive.mjs";
import {ForwardingTrace, stages} from "../forwarding-trace.mjs";
import {forwardingSummary} from "../forwarding-summary.mjs";
import {httpsTrace, httpsRoles} from "../https-trace.mjs";
import {captureHttps} from "../https-packets.mjs";
import {tcpSummary} from "../tcp-summary.mjs";
import {slotTrace, testLogLevel, traceSteps} from "../trace-steps.mjs";

function attempt(fn) {
  try { return fn() ?? null; }
  catch (error) { return {error:error.message}; }
}

function forwarding(events) {
  const trace = new ForwardingTrace(), snapshots = [], boots = [];
  for (const [op, ...args] of events) {
    if (op === "begin") { trace.begin(...args); boots.push(trace.times); }
    else if (op === "snapshot") snapshots.push([trace.connected, ...trace.times]);
    else trace.observe(op, ...args);
  }
  return [snapshots, boots.map(map => [...map])];
}

async function https({proxyExpected, events, socket, response, request}) {
  let now = 100, pending;
  performance.now = () => now++;
  const trace = httpsTrace({proxyExpected}), results = [];
  const req = Object.assign(new EventEmitter(), request);
  const res = Object.assign(new EventEmitter(), response);
  const tcp = Object.assign(new EventEmitter(), socket, {getProtocol:() => socket?.protocol});
  for (const [op, arg, value] of events) {
    switch (op) {
      case "serial": trace.serial(arg); break;
      case "request": trace.request(req); break;
      case "proxy": results.push(trace.proxy); break;
      case "report": results.push(trace.report(arg)); break;
      case "drain": pending = trace.drain(); break;
      case "wait": await pending; break;
      case "later": {
        const later = new EventEmitter();
        trace.request(later);
        results.push(later.eventNames());
        break;
      }
      case "data": results.push(res.listenerCount("data")); break;
      case "error": {
        const error = Object.assign(new Error(value.message), value);
        const emit = () => ({req, res, tcp})[arg].emit("error", error);
        try {
          if (value.onEnd) { tcp.on("end", emit); tcp.emit("end"); }
          else emit();
          results.push(false);
        } catch (caught) { results.push(caught === error); }
        break;
      }
      default: ({req, res, tcp})[op].emit(arg, arg === "socket" ? tcp : arg === "response" ? res : value);
    }
  }
  return results;
}

async function steps([level, area, events, outcome]) {
  process.env.OPENLEPUS_TEST_LOG = level;
  const abort = new AbortController(), logs = [], failure = new Error("private detail");
  const ctx = {signal:abort.signal, diagnostic:s => logs.push(s)};
  try {
    const result = await traceSteps(ctx, area, mark => {
      const slot = slotTrace(mark), page = new EventEmitter(), feed = new EventEmitter();
      slot.observePage(page);
      page.emit("observation", feed);
      for (const [op, ...args] of events) {
        if (op === "mark") mark(...args);
        else if (op === "line") slot.onLine(args[0]);
        else if (op === "frame") feed.emit("frame", {payload:JSON.stringify(args[0])});
        else page.emit(op, {url:() => args[0], status:() => args[1]});
      }
      if (outcome === "cancel") abort.abort();
      if (outcome !== "ok") throw failure;
      return 42;
    });
    return [result, logs];
  } catch (error) { return [error === failure, logs]; }
}

async function invoke(name, input) {
  switch (name) {
    case "path": return buildPath(...input);
    case "forwarding": return forwarding(input);
    case "stages": return stages(input).map(([name]) => name);
    case "summary": return forwardingSummary(input[0], input[1].map(([phase, marks]) =>
      ({phase, times:new Map(Object.entries(marks))})));
    case "tcp": return tcpSummary(...input);
    case "capture": {
      const args = [];
      let finish;
      try { finish = captureHttps(args, ...input); }
      catch (error) { return {error:error.message}; }
      return [args, typeof finish, await finish?.(false), await finish?.(true)];
    }
    case "https": return https(input);
    case "roles": return input.map(([embedded, lines]) => attempt(() => {
      const roles = httpsRoles({embedded});
      lines.forEach(roles.observe);
      roles.verify({diagnostic() {}});
    }));
    case "level": delete process.env.OPENLEPUS_TEST_LOG; return attempt(() => testLogLevel(...input));
    case "steps": return steps(input);
    case "archive": {
      const [op, file, ...args] = input, bytes = readFileSync(file);
      return attempt(() => {
        if (op === "audit") return auditBusybox(bytes);
        const entries = readNewc(bytes);
        switch (op) {
          case "inodes": return args.map(path => entries.get(path).inode);
          case "parse": return entries.size;
          case "sizes": return payloadSizes(entries);
          case "label": return tfBuild(entries);
          case "commands": return checkCommandEntries(entries, args[0], Buffer.from(args[1]), Buffer.from(args[2]), false);
          case "system": return checkSystemFiles(entries, new Map(args.map(([path,mode,data]) =>
            [path,{mode,data:Buffer.from(data)}])), []);
          default: throw Error("unknown archive operation");
        }
      });
    }
    default: throw Error("unknown host subject");
  }
}

console.log(JSON.stringify(await invoke(process.argv[2], JSON.parse(process.argv[3]))));
