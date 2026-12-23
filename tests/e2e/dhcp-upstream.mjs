import assert from "node:assert/strict";
import {createConnection} from "node:net";
import {once} from "node:events";
import {datagram} from "./dhcp-client.mjs";

// An isolated upstream on the emulator socket. No host routing or DNS.
export async function upstreamDhcp(t, path, {echo = false, unicast = false, rebind = false, silentFirst = false} = {}) {
  const socket=createConnection({path});
  t.after(()=>socket.destroy());
  await once(socket,"connect");
  let tail=Buffer.alloc(0);
  const peer={mac:Buffer.from("525400221101","hex")};
  const server=Buffer.from([192,0,2,2]), lease=Buffer.from([192,0,2,40]);
  const silent = Buffer.from([192,0,2,9]);
  const status={acks:0, renewals:0, rebindings:0, replacementRenewals:0, echoRequests:0, echoes:0, gatewayRequests:0, gatewayEchoes:0, echoEnabled:echo, dnsQueries:0};
  let renewalXid;
  function checksum(data) {
    let sum=0;
    for(let i=0;i<data.length;i+=2) sum+=(data[i]<<8)|(data[i+1]??0);
    while(sum>65535) sum=(sum&65535)+(sum>>>16);
    return 65535-sum;
  }
  socket.on("data",chunk=>{
    tail=Buffer.concat([tail,chunk]);
    while(tail.length>=4) {
      const n=tail.readUInt32BE();
      if(tail.length<4+n)break;
      const f=tail.subarray(4,4+n);tail=tail.subarray(4+n);
      if(f.length<42)continue;
      if(echo && f.readUInt16BE(12)===0x806 && f.readUInt16BE(20)===1) {
        const target = f.subarray(38,42);
        if (!target.equals(server) && !(rebind && target.equals(silent))) continue;
        socket.write(Buffer.from([0,0,0,42,...f.subarray(6,12),...peer.mac,8,6,0,1,8,0,6,4,0,2,
          ...peer.mac,...target,...f.subarray(22,28),...f.subarray(28,32)]));
        continue;
      }
      if(echo && f.readUInt16BE(12)===0x800 && f[23]===1 && f.subarray(30,34).equals(server)) {
        const header=(f[14]&15)*4, size=f.readUInt16BE(16);
        if(header<20 || size<header+8 || 14+size>f.length ||
           (f.readUInt16BE(20)&0x3fff)!==0 || f[14+header]!==8) continue;
        const payload=f.subarray(14+header+8,14+size);
        const gateway=payload.equals(Buffer.from("OpenLepus-Gateway"));
        const interactive=payload.equals(Buffer.from("OpenLepus"));
        const diagnostic=gateway || interactive;
        if(gateway) status.gatewayRequests++;
        if(interactive) status.echoRequests++;
        if(diagnostic && !status.echoEnabled) continue;
        const frame=Buffer.alloc(4+14+size);
        frame.writeUInt32BE(frame.length-4); f.copy(frame,4,0,14+size);
        f.copy(frame,4,6,12); peer.mac.copy(frame,10);
        const ip=frame.subarray(18), body=ip.subarray(header);
        ip.copy(ip,16,12,16); server.copy(ip,12); ip[8]=64;
        ip.writeUInt16BE(0,10); ip.writeUInt16BE(checksum(ip.subarray(0,header)),10);
        body[0]=0; body.writeUInt16BE(0,2); body.writeUInt16BE(checksum(body),2);
        if(gateway) status.gatewayEchoes++;
        if(interactive) status.echoes++;
        socket.write(frame);
        continue;
      }
      if(f.readUInt16BE(12)!==0x800||f[23]!==17)continue;
      const u=f.subarray(14+(f[14]&15)*4);
      if(echo && u.length >= 8 && u.readUInt16BE(2) === 53 && f.subarray(30,34).equals(server)) {
        const length = u.readUInt16BE(4);
        if (length < 8 || length > u.length) continue;
        const query = u.subarray(8, length);
        const question = Buffer.from("036c6162047465737400", "hex"); // lab.test.
        if (query.length !== 12 + question.length + 4 ||
            !query.subarray(12, 12 + question.length).equals(question) ||
            query.readUInt16BE(query.length - 2) !== 1) continue;
        const type = query.readUInt16BE(query.length - 4);
        const address = type === 1 ? Buffer.from([192,0,2,77]) :
          type === 28 ? Buffer.from("20010db8000000000000000000000077", "hex") : null;
        if (!address) continue;
        const reply = Buffer.from(query);
        reply.writeUInt16BE(0x8180, 2);
        reply.writeUInt16BE(1, 6);
        const record = Buffer.alloc(12);
        record.writeUInt16BE(0xc00c, 0);
        record.writeUInt16BE(type, 2);
        record.writeUInt16BE(1, 4);
        record.writeUInt32BE(60, 6);
        record.writeUInt16BE(address.length, 10);
        status.dnsQueries++;
        socket.write(datagram(Buffer.concat([reply, record, address]), peer, server,
          f.subarray(6,12), f.subarray(26,30), 53, u.readUInt16BE(0)));
        continue;
      }
      if(u.readUInt16BE(0)!==68||u.readUInt16BE(2)!==67)continue;
      const b=u.subarray(8);assert(b.length>=240);
      const opts=new Map();
      for(let i=240;i<b.length&&b[i]!==255;) {
        const code=b[i++];if(code===0)continue;
        const len=b[i++];opts.set(code,b.subarray(i,i+len));i+=len;
      }
      const type=opts.get(53)?.[0];
      if(type!==1&&type!==3)continue;
      // An unnumbered WAN must never borrow an address from another port.
      if (type === 1 || opts.has(54)) {
        assert.equal(b.readUInt32BE(12), 0, "initial ciaddr");
        assert.equal(f.readUInt32BE(26), 0, "initial DHCP source must be 0.0.0.0");
        assert.equal(f.readUInt32BE(30), 0xffffffff, "initial DHCP destination");
      }
      let source = server;
      if (silentFirst) {
        const xid = b.readUInt32BE(4);
        if (type === 1) status.firstXid ??= xid;
        if (xid === status.firstXid) {
          if (type === 3) {
            assert.deepEqual(opts.get(54), silent);
            status.unanswered = (status.unanswered ?? 0) + 1;
            continue;
          }
          source = silent;
        } else if (type === 1) {
          status.replacementXid = xid;
        } else if (opts.has(54)) {
          assert.equal(xid, status.replacementXid);
          assert.deepEqual(opts.get(54), server);
        }
      }
      const renewing = type===3 && !b.subarray(12,16).equals(Buffer.alloc(4));
      const broadcast = f.subarray(30,34).equals(Buffer.alloc(4,255));
      if (rebind && renewing) {
        assert.deepEqual(b.subarray(12,16), lease);
        assert.deepEqual(f.subarray(26,30), lease);
        assert.deepEqual(opts.get(61), Buffer.from([1,...f.subarray(6,12)]));
        assert(!opts.has(50) && !opts.has(54), "renewal must use ciaddr");
        if (broadcast) {
          assert(status.renewals > 0 && !status.rebindings, "expected T2 after unanswered T1");
          assert.equal(b.readUInt32BE(4), renewalXid, "T2 continues the renewal transaction");
          status.rebindings++;
        } else if (status.rebindings) {
          // The rebind ACK came from .2 but option 54 selected .9.
          assert.deepEqual(f.subarray(30,34), silent, "renew with the new server identifier");
          assert.notEqual(b.readUInt32BE(4), renewalXid, "new renewal transaction");
          source = silent;
          status.replacementRenewals++;
        } else {
          assert.deepEqual(f.subarray(30,34), server);
          renewalXid ??= b.readUInt32BE(4);
          status.renewals++;
          continue;
        }
      }
      if(type===3)status.acks++;
      const r=Buffer.from(b.subarray(0,236));
      r[0]=2;r.fill(0,12,28);lease.copy(r,16);source.copy(r,20);
      const identifier = rebind && renewing && broadcast ? silent : source;
      const options=[99,130,83,99,53,1,type===1?2:5,54,4,...identifier,
        1,4,255,255,255,0,3,4,...server,6,4,192,0,2,3,
        51,4,0,0,0,rebind?12:60,58,4,0,0,0,rebind?1:20,59,4,0,0,0,rebind?3:50];
      const id=opts.get(61);if(id)options.push(61,id.length,...id);
      options.push(255);
      socket.write(datagram(Buffer.concat([r,Buffer.from(options)]),peer,source,
        unicast ? f.subarray(6,12) : Buffer.alloc(6,255),
        unicast ? lease : Buffer.alloc(4,255),67,68));
    }
  });
  return status;
}
