import assert from "node:assert/strict";
import {createConnection} from "node:net";
import {once} from "node:events";
import {datagram} from "./dhcp-client.mjs";

// An isolated upstream on the emulator socket. No host routing or DNS.
export async function upstreamDhcp(t, path) {
  const socket=createConnection({path});
  t.after(()=>socket.destroy());
  await once(socket,"connect");
  let tail=Buffer.alloc(0);
  const peer={mac:Buffer.from("525400221101","hex")};
  const server=Buffer.from([192,0,2,2]), lease=Buffer.from([192,0,2,40]);
  const status={acks:0};
  socket.on("data",chunk=>{
    tail=Buffer.concat([tail,chunk]);
    while(tail.length>=4) {
      const n=tail.readUInt32BE();
      if(tail.length<4+n)break;
      const f=tail.subarray(4,4+n);tail=tail.subarray(4+n);
      if(f.length<42||f.readUInt16BE(12)!==0x800||f[23]!==17)continue;
      const u=f.subarray(14+(f[14]&15)*4);
      if(u.readUInt16BE(0)!==68||u.readUInt16BE(2)!==67)continue;
      const b=u.subarray(8);assert(b.length>=240);
      const opts=new Map();
      for(let i=240;i<b.length&&b[i]!==255;) {
        const code=b[i++];if(code===0)continue;
        const len=b[i++];opts.set(code,b.subarray(i,i+len));i+=len;
      }
      const type=opts.get(53)?.[0];
      if(type!==1&&type!==3)continue;
      if(type===3)status.acks++;
      const r=Buffer.from(b.subarray(0,236));
      r[0]=2;r.fill(0,12,28);lease.copy(r,16);server.copy(r,20);
      const options=[99,130,83,99,53,1,type===1?2:5,54,4,...server,
        1,4,255,255,255,0,3,4,...server,6,4,192,0,2,3,
        51,4,0,0,0,60,58,4,0,0,0,20,59,4,0,0,0,50];
      const id=opts.get(61);if(id)options.push(61,id.length,...id);
      options.push(255);
      socket.write(datagram(Buffer.concat([r,Buffer.from(options)]),peer,server,
        Buffer.alloc(6,255),Buffer.alloc(4,255),67,68));
    }
  });
  return status;
}
