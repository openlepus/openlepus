"""Pack one disposable virt board's private seed into a local EFI build."""
import json
from pathlib import Path
import sys

source, output = map(Path, sys.argv[1:])
key = (source / "update.pub").read_text()
if not key.startswith("-----BEGIN PUBLIC KEY-----"):
    raise ValueError("expected an RSA public key")
(output / "installer/anchor.mbt").write_text("///|\nlet trust_anchor : String = " + json.dumps(key) + "\n")


def read_exact(name, size):
    data = (source / name).read_bytes()
    if len(data) != size:
        raise ValueError(name)
    return data


def octets(data):
    return ",".join(map(str, data))


with (output / "seed.h").open("w") as out:
    for name, size in [("device", 65536), ("mbr", 512)]:
        data = read_exact(name, size)
        print(f"static const unsigned char {name}[{size}] = {{", file=out)
        for i in range(0, size, 512):
            print(octets(data[i:i+512]) + ",", file=out)
        print("};", file=out)
    # Sorted sparse seed for initial provisioning only. Neither filesystem
    # is a repair target or part of a portable update.
    print("static const struct { unsigned lba; unsigned char data[512]; } filesystems[] = {", file=out)
    for name, start, mib in [("data", 2048, 16), ("settings", 34816, 32)]:
        image = read_exact(name, mib * 1024 * 1024)
        for i in range(0, len(image), 512):
            sector = image[i:i+512]
            if any(sector):
                print("{%d,{%s}}," % (start + i // 512, octets(sector)), file=out)
    print("};", file=out)

approval = (source / "approval").read_text().strip()
if len(approval) != 16 or any(c not in "0123456789abcdef" for c in approval):
    raise ValueError("expected per-device approval code")
(output / "approval.h").write_text("static const unsigned char approval[16] = {" +
                                   octets(approval.encode("ascii")) + "};\n")
