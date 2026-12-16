# Sign a staged kernel and padded gzip root. The caller owns the staging
# directory, version and output key. Keep test roots out of release paths.
sign_update() {
  local kernel=$1 archive=$2 version=$3 out=$4 work=$5 format=$6 k a
  k=$(stat -c %s "$kernel")
  a=$(stat -c %s "$archive")
  (( k > 0 && k <= 16777216 && a > 0 && a <= 32505856 && a % 512 == 0 ))
  le32() {
    local i
    for i in 0 8 16 24; do printf '%b' "$(printf '\\%03o' "$(( ($1 >> i) & 255 ))")"; done
  }
  {
    printf OLST
    le32 "$k"
    le32 "$a"
    printf virt-a64
  } > "$work/header"
  if [[ $format == --direct ]]; then
    printf OLIM >> "$work/header"
    truncate -s 32 "$work/header"
    openssl dgst -sha256 -binary "$kernel" >> "$work/header"
    openssl dgst -sha256 -binary "$archive" >> "$work/header"
    printf %s "$version" >> "$work/header"
  fi
  truncate -s 512 "$work/header"
  cat "$work/header" "$kernel" > "$work/system"
  truncate -s %512 "$work/system"
  cat "$archive" >> "$work/system"
  openssl dgst -sha256 -sign "$out/signing.pem" -out "$work/sig" "$work/system"
  [[ $(stat -c %s "$work/sig") == 256 ]]
  cat "$work/sig" "$work/system" > "$work/package"
  mv "$work/package" "$out/$version.olst"
  if [[ $format == --direct ]]; then
    # Sign only the bounded manifest. The existing bootable slot is unchanged.
    python3 - "$work/system" "$work/manifest" <<'PY'
import hashlib
from pathlib import Path
import sys

slot, manifest = map(Path, sys.argv[1:])
with slot.open("rb") as src, manifest.open("wb") as dst:
    header = src.read(512)
    if len(header) != 512 or header[:4] != b"OLST" or header[20:24] != b"OLIM":
        raise ValueError("invalid direct slot")
    dst.write(b"OLUP" + header[4:])
    src.seek(0)
    while block := src.read(128 * 1024):
        dst.write(hashlib.sha256(block).digest())
PY
    openssl dgst -sha256 -sign "$out/signing.pem" -out "$work/sig" "$work/manifest"
    [[ $(stat -c %s "$work/sig") == 256 ]]
    cat "$work/sig" "$work/manifest" "$work/system" > "$work/stream"
    (( $(stat -c %s "$work/stream") <= 48 * 1024 * 1024 ))
    mv "$work/stream" "$out/$version.olup"
  fi
}
