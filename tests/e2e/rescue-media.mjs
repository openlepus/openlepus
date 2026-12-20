import assert from "node:assert/strict";
import { open } from "node:fs/promises";
import { connect } from "node:net";
import { createInterface } from "node:readline";

export async function disk(path, kind) {
  const image = await open(path, "wx");
  try {
    const bytes = 145 * 1024 * 1024;
    await image.truncate(kind === "large" ? 2**40 : kind === "small" ? 1048576 : bytes);
    if (kind === "middle") await image.write(Buffer.of(1), 0, 1, bytes / 2);
    if (kind === "tail") await image.write(Buffer.of(1), 0, 1, bytes - 1);
    if (kind === "incomplete") await image.write("OLRC-install", 512 * 11);
    if (!["old", "damaged", "recognized"].includes(kind)) return;
    const mbr = Buffer.alloc(512);
    for (const [index, [start, count]] of [[2048,32768],[34816,65536],[100352,196608]].entries()) {
      const offset = 446 + index * 16;
      mbr[offset + 4] = 0x83;
      mbr.writeUInt32LE(start, offset + 8);
      mbr.writeUInt32LE(count, offset + 12);
    }
    mbr.writeUInt16LE(0xaa55,510);
    await image.write(mbr, 0, 512, 0);
    await image.write(kind === "old" ? "MNR2virt-a64" : "OLRCvirt-a64", 512 * 10);
    if (kind === "recognized") {
      const header = Buffer.alloc(512);
      header.write("OLST");
      header.writeUInt32LE(512,4);
      header.writeUInt32LE(512,8);
      header.write("virt-a64",12);
      await image.write(header,0,512,97 * 1048576);
    }
  } finally { await image.close(); }
}

export async function verifyMedia(path, count) {
  const socket = connect(path);
  socket.setTimeout(5000, () => socket.destroy(new Error("QMP timeout")));
  try {
    const lines = createInterface({input:socket})[Symbol.asyncIterator]();
    assert(JSON.parse((await lines.next()).value).QMP);
    async function query(execute) {
      socket.write(JSON.stringify({execute})+"\n");
      for (;;) {
        const response = JSON.parse((await lines.next()).value);
        if (!response.event) return response.return;
      }
    }
    await query("qmp_capabilities");
    const devices = await query("query-block");
    assert.equal(devices.length,count);
    for (const device of devices) assert.equal(device.inserted.ro,true);
    if (!count) assert.deepEqual(await query("query-named-block-nodes"),[]);
    const stats = await query("query-blockstats");
    return stats.reduce((sum, device) => sum + device.stats.rd_bytes, 0);
  } finally { socket.destroy(); }
}
