/* SPDX-License-Identifier: GPL-2.0-only */
#ifndef _LEPUSFS_DISK_H
#define _LEPUSFS_DISK_H

#include <linux/types.h>

/* MoonBit borrows each pointer for one call. A negative result indicates
 * an error. Validate the header first, before allocating any variable data.
 */
int lepusfs_header(const void *meta, u64 device_bytes);
int lepusfs_validate(const void *meta, u32 bytes, u32 *scratch);
int lepusfs_lookup(const void *meta, u32 parent, const void *name, u32 len);
int lepusfs_xz_header(const void *data, u32 len);
int lepusfs_xz_one_block(const void *data, u32 len);
s64 lepusfs_range(const void *meta, u32 entry, u64 offset);

/* Byte offsets in validated spans. Only the sorting scratch is writable. */
u32 lepusfs_load8(const void *base, u32 off);
u32 lepusfs_load32(const void *base, u32 off);
void lepusfs_store32(void *scratch, u32 off, u32 value);

#endif
