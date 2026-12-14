// SPDX-License-Identifier: GPL-2.0+
#include <blk.h>
#include <command.h>
#include <asm/unaligned.h>
#include <memalign.h>

// Mirror libs/model/rescue.supported before allowing even a one-shot record write.
// Inspect the raw MBR so partition discovery cannot hide a fourth entry.
static int do_olmedia(struct cmd_tbl *cmdtp, int flag, int argc, char *const argv[])
{
	struct blk_desc *desc = blk_get_devnum_by_uclass_id(UCLASS_VIRTIO, 0);
	static const unsigned starts[] = {2048, 34816, 100352};
	static const unsigned sizes[] = {32768, 65536, 196608};
	ALLOC_CACHE_ALIGN_BUFFER(u8, sector, 512);
	int i;

	if (!desc || desc->blksz != 512 || desc->lba != 296960 ||
	    blk_get_devnum_by_uclass_id(UCLASS_VIRTIO, 1) ||
	    blk_dread(desc, 0, 1, sector) != 1 ||
	    get_unaligned_le16(sector + 510) != 0xaa55 ||
	    memcmp(sector + 494, (u8[16]){0}, 16))
		return CMD_RET_FAILURE;
	for (i = 0; i < 3; i++) {
		const u8 *entry = sector + 446 + i * 16;

		if (entry[4] != 0x83 || get_unaligned_le32(entry + 8) != starts[i] ||
		    get_unaligned_le32(entry + 12) != sizes[i])
			return CMD_RET_FAILURE;
	}
	return blk_dread(desc, 10, 1, sector) == 1 &&
	       !memcmp(sector, "OLRCvirt-a64", 12) ? CMD_RET_SUCCESS : CMD_RET_FAILURE;
}

U_BOOT_CMD(olmedia, 1, 0, do_olmedia, "check OpenLepus virt media", "");
