// The combined system partition (vda3) begins at 49 MiB. Address only
// the selected slot's SquashFS bytes, leaving state and identity separate.
#define SLOT_ROOT L" root=/dev/dm-0 rootfstype=squashfs ro init=/init" \
    L" dm-mod.waitfor=/dev/vda3 dm-mod.create=\"system,,0,ro,0 "
#define SLOT_SOURCE L" linear /dev/vda3 "
#define SLOT_TABLE SLOT_ROOT L"000000" SLOT_SOURCE L"000000\""

static CHAR16 *slot_number(CHAR16 *dst, UINTN value) {
    if (value >= 10) dst = slot_number(dst, value / 10);
    *dst++ = '0' + value % 10;
    return dst;
}

static int slot_table(CHAR16 *dst, UINTN lba, UINTN bytes) {
    if (lba < 100352 || lba >= 395264 || !bytes || bytes % 512 ||
        bytes / 512 > 98304 - (lba - 100352) % 98304)
        return 0;
    dst = slot_number(dst, bytes / 512);
    for (const CHAR16 *s = SLOT_SOURCE; *s; ++s) *dst++ = *s;
    dst = slot_number(dst, lba - 100352);
    *dst++ = '"';
    *dst = 0;
    return 1;
}
