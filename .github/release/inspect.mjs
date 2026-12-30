// Independently check the disposable board build before it can enter a draft.
import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { readFileSync } from 'node:fs'
import { gunzipSync } from 'node:zlib'

const hash = bytes => createHash('sha256').update(bytes).digest('hex')
const [image, upload, efi] = process.argv.slice(2).map(path => readFileSync(path))
const size = 491520 * 512
const disk = gunzipSync(image, { maxOutputLength: size })
assert.equal(disk.length, size)
const sectors = (start, end) => disk.subarray(start * 512, end * 512)
assert.equal(hash(sectors(0, 34)), '3938cbc79f0bc43afa0f6074e61b7b959a1c7fea97e0bfb45501ff2c62523d21')
assert.equal(hash(sectors(491487, 491520)), '36e77672079f028cb0506f54374ddc37bcc129ae6883086e8070578ea031e40a')
const records = Buffer.alloc((131072 - 90112) * 512)
records.write('OLR3INIT', 4 * 512)
assert(sectors(90112, 131072).equals(records), 'expected unenrolled Rescue and empty receipts')
assert(!disk.includes('OL-TFID1') && !disk.includes('PRIVATE KEY-----'))
assert(sectors(163840, 229376).includes('OpenLepus TF fresh v1\n'))
assert(sectors(131072, 163840).every(x => !x) && sectors(229376, 327680).every(x => !x))
if (efi) {
  assert(efi.length > 0 && disk.subarray(12 << 20, (12 << 20) + efi.length).equals(efi))
}

// Compact OLUP has a blank signature field, a manifest and a block-indexed OLST.
assert(upload.subarray(0, 256).equals(Buffer.alloc(256)))
const manifest = upload.subarray(256)
assert.equal(manifest.toString('latin1', 0, 4), 'OLUP')
assert.equal(manifest.toString('latin1', 12, 24), 'bpi-r3sdOLIM')
const fit = manifest.readUInt32LE(4)
const root = manifest.readUInt32LE(8)
assert(fit > 0 && root > 0 && Math.max(fit, root) <= 16 << 20)
const offset = 512 + Math.ceil(fit / 512) * 512
const block = 128 << 10
const payload = manifest.subarray(512 + 32 * Math.ceil((offset + root) / block))
assert.equal(payload.length, offset + root)
assert.equal(payload.toString('latin1', 0, 4), 'OLST')
assert(payload.subarray(4, 512).equals(manifest.subarray(4, 512)))
assert.equal(payload.readUInt32BE(512), 0xd00dfeed)
assert.equal(payload.toString('latin1', offset, offset + 4), 'hsqs')
const check = (index, data) => assert.equal(hash(data), manifest.toString('hex', index, index + 32))
check(32, payload.subarray(512, 512 + fit))
check(64, payload.subarray(offset))
for (let pos = 0; pos < payload.length; pos += block) {
  check(512 + 32 * (pos / block), payload.subarray(pos, pos + block))
}
const label = manifest.toString('latin1', 96, 136).replace(/\0+$/, '')
assert.match(label, /^[A-Za-z0-9._-]+$/)
console.log(JSON.stringify({ image_sha256: hash(disk), image_bytes: size, package_version: label }))
