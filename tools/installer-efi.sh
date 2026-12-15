# Sourced from rescue.sh for personalized EFI builds.
fetch_source proton_rsa.zip https://download.mooncakes.io/user/moonbit-community/proton_rsa/0.11.5.zip a922fd3f32afaee4208f161eb11cd7e0d23138142a3e5c4e1630306985d320e0
fetch_source proton_pki.zip https://download.mooncakes.io/user/moonbit-community/proton_pki/0.11.5.zip 9dd22e0233ca726a7a95ca610dffbcb95426a88fa19416c8e1488454e1896487
for pkg in proton_rsa proton_pki; do
  unzip -q "$cache/$pkg.zip" -d "$out/$pkg"
done
cp -r apps/rescue/installer tests/media-test "$out/"
python3 tools/provision.py "$build_dir/direct/provision" "$out"
echo 'members = ["./installer","./media-test","./shared","./proton_rsa","./proton_pki"]' > "$out/moon.work"
moon -C "$out" fmt --check installer media-test
cc+=(-DOPENLEPUS_INSTALL -I"$out" -Iplatform/efi/port)
if [[ $target == media-test ]]; then
  moon -C "$out" build --target-dir "$out/target" media-test --target native --release --deny-warn
  build=$out/target/native/release/build/openlepus/media_test
  cc+=(-DOPENLEPUS_MEDIA_TEST)
  for src in "$build/media_test.c" platform/efi/rescue/{runtime,bytes,media}.c tests/media-test/fixture.c; do
    "${cc[@]}" -c "$src" -o "$out/obj/$(basename "$src" .c).obj"
  done
else
  cc+=(-DOPENLEPUS_RECOVERY)
  "${cc[@]}" -c platform/efi/rescue/upload.c -o "$out/obj/upload.obj"
fi
mb=$out/u-boot/lib/mbedtls/external/mbedtls
sha_flags=(-U_MSC_VER -U_WIN32 -I"$mb/include" -Iplatform/efi/sha -DMBEDTLS_CONFIG_FILE='"config.h"')
"${cc[@]}" "${sha_flags[@]}" -c platform/efi/rescue/install.c -o "$out/obj/install.obj"
"${cc[@]}" "${sha_flags[@]}" -c "$mb/library/sha256.c" -o "$out/obj/sha256.obj"
