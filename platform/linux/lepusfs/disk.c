// SPDX-License-Identifier: GPL-2.0-only
// Linux VFS and block-device adapter for the freestanding MoonBit reader.
#define pr_fmt(fmt) "lepusfs: " fmt

#include <linux/blkdev.h>
#include <linux/buffer_head.h>
#include <linux/crc32.h>
#include <linux/fs_context.h>
#include <linux/highmem.h>
#include <linux/init.h>
#include <linux/pagemap.h>
#include <linux/sizes.h>
#include <linux/statfs.h>
#include <linux/unaligned.h>
#include <linux/xz.h>

#include "disk.h"

#define LEPUSFS_MAGIC 0x4c504653

u32 lepusfs_load8(const void *base, u32 off)
{
	return ((const u8 *)base)[off];
}

u32 lepusfs_load32(const void *base, u32 off)
{
	return get_unaligned_le32(base + off);
}

void lepusfs_store32(void *scratch, u32 off, u32 value)
{
	put_unaligned_le32(value, scratch + off);
}

/* The adapter consumes only fields from the validated v0 snapshot. */
struct lepusfs_header_v0 {
	u8 prefix[16];
	__le32 bytes, entries, groups, strings, logical_bytes, crc, epoch;
	u8 reserved[20];
};

struct lepusfs_entry {
	__le32 parent, name;
	__le16 len, mode;
	__le32 uid, gid, size, start, reserved;
};

struct lepusfs_group {
	__le32 start, offset, decoded, stored, codec, crc;
};

static_assert(sizeof(struct lepusfs_header_v0) == 64);
static_assert(sizeof(struct lepusfs_entry) == 32);
static_assert(sizeof(struct lepusfs_group) == 24);

struct lepusfs_sb {
	const struct lepusfs_header_v0 *meta;
	const struct lepusfs_entry *entries;
	const struct lepusfs_group *groups;
	const char *strings;
	u32 bytes, count, ngroups;
	atomic64_t lookups;

	/* A single writer during mount, then protected by the decode lock. */
	struct mutex lock;
	struct xz_dec *xz;
	u8 *input, *output;
	int cached;
	u64 reads, decodes, ranges;
};

static int lepusfs_read(struct super_block *sb, u32 pos, void *dst, u32 len)
{
	struct lepusfs_sb *s = sb->s_fs_info;

	/* After the header, the limit is the padded image, not the device. */
	if ((u64)pos + len > s->bytes)
		return -EIO;
	while (len) {
		u32 off = pos % SZ_4K;
		u32 n = min_t(u32, len, SZ_4K - off);
		struct buffer_head *bh = sb_bread(sb, pos / SZ_4K);

		if (!bh)
			return -EIO;
		s->reads++;
		memcpy(dst, bh->b_data + off, n);
		brelse(bh);
		dst += n;
		pos += n;
		len -= n;
	}
	return 0;
}

/*
 * Linux validates the XZ structure and checksums but also accepts streams
 * without checks, other BCJ filters and multiple blocks. Match the host's
 * v0 profile. The first window holds the stream and block headers.
 */
static bool lepusfs_xz_header(const u8 *p, size_t len)
{
	size_t off = 14;
	unsigned int sizes;

	if (len < off || p[7] != 1)	/* CRC32 */
		return false;
	if (!(p[13] & 1))		/* Only LZMA2 */
		return true;

	/* Skip the optional compressed and uncompressed size fields. */
	sizes = hweight8(p[13] & 0xc0);
	while (sizes--) {
		do {
			if (off == len)
				return false;
		} while (p[off++] & 0x80);
	}
	return off < len && p[off] == 10; /* ARM64 BCJ before LZMA2 */
}

static bool lepusfs_xz_one_block(const u8 *p, size_t len)
{
	u64 index_size;

	if (len < 12)
		return false;
	/* Footer backward size is in words minus one. Check the record count
	 * immediately after the index indicator in the validated stream.
	 */
	index_size = ((u64)get_unaligned_le32(p + len - 8) + 1) * 4;
	return index_size <= len - 12 && p[len - 12 - index_size + 1] == 1;
}

static int lepusfs_decompress(struct super_block *sb, u32 pos, u32 len, u32 size)
{
	struct lepusfs_sb *s = sb->s_fs_info;
	struct xz_buf buf = { .in = s->input, .out = s->output, .out_size = size };
	enum xz_ret ret;
	bool first = true;

	xz_dec_reset(s->xz);
	while (len) {
		buf.in_pos = 0;
		/* Keep the single-record index and footer together at the end.
		 * Each size fits in four VLI bytes given the 4 MiB group cap.
		 */
		buf.in_size = len > SZ_4K ? min_t(u32, len - 32, SZ_4K) : len;
		if (lepusfs_read(sb, pos, s->input, buf.in_size))
			return -EIO;
		if (first && !lepusfs_xz_header(buf.in, buf.in_size))
			return -EIO;
		first = false;
		len -= buf.in_size;
		pos += buf.in_size;
		do {
			size_t in = buf.in_pos, out = buf.out_pos;

			ret = xz_dec_run(s->xz, &buf);
			if (ret == XZ_STREAM_END) {
				if (len || buf.in_pos != buf.in_size || buf.out_pos != size)
					return -EIO;
				return lepusfs_xz_one_block(buf.in, buf.in_size) ? 0 : -EIO;
			}
			if (ret != XZ_OK || (in == buf.in_pos && out == buf.out_pos))
				return -EIO;
		} while (buf.in_pos < buf.in_size);
	}
	return -EIO;
}

static int lepusfs_decode(struct super_block *sb, u32 index)
{
	struct lepusfs_sb *s = sb->s_fs_info;
	const struct lepusfs_group *g = s->groups + index;
	u32 pos = le32_to_cpu(g->offset);
	u32 len = le32_to_cpu(g->stored);

	if (index == s->cached)
		return 0;
	s->cached = -1;
	if (g->codec) {
		if (lepusfs_decompress(sb, pos, len, le32_to_cpu(g->decoded)))
			return -EIO;
	} else {
		if (lepusfs_read(sb, pos, s->output, len))
			return -EIO;
		if (~crc32_le(~0U, s->output, len) != le32_to_cpu(g->crc))
			return -EIO;
	}
	s->cached = index;
	s->decodes++;
	return 0;
}

static int lepusfs_copy(struct inode *inode, struct folio *folio, size_t len)
{
	struct super_block *sb = inode->i_sb;
	struct lepusfs_sb *s = sb->s_fs_info;
	size_t copied = 0;

	guard(mutex)(&s->lock);
	while (copied < len) {
		/* MoonBit maps this file offset to (group, decoded offset). */
		s64 range = lepusfs_range(s->meta, inode->i_ino - 1,
					  folio_pos(folio) + copied);
		u32 group = upper_32_bits(range);
		u32 off = lower_32_bits(range);
		u32 size;
		size_t n;

		s->ranges++;
		if (range < 0 || group >= s->ngroups)
			return -EIO;
		size = le32_to_cpu(s->groups[group].decoded);
		if (off >= size || lepusfs_decode(sb, group))
			return -EIO;
		n = min_t(size_t, len - copied, size - off);
		memcpy_to_folio(folio, copied, s->output + off, n);
		copied += n;
	}
	return 0;
}

static int lepusfs_read_folio(struct file *file, struct folio *folio)
{
	struct inode *inode = folio->mapping->host;
	struct lepusfs_sb *s = inode->i_sb->s_fs_info;
	loff_t offset = folio_pos(folio), size = i_size_read(inode);
	size_t len = 0;
	int err = 0;

	if (offset < size) {
		len = min_t(size_t, size - offset, folio_size(folio));
		if (S_ISLNK(inode->i_mode)) {
			u32 start = le32_to_cpu(s->entries[inode->i_ino - 1].start);

			memcpy_to_folio(folio, 0, s->strings + start + offset, len);
		} else {
			err = lepusfs_copy(inode, folio, len);
		}
	}
	/* Never expose another file sharing the final group, even on error. */
	folio_zero_segment(folio, err ? 0 : len, folio_size(folio));
	flush_dcache_folio(folio);
	folio_end_read(folio, !err);
	return err;
}

static const struct address_space_operations lepusfs_aops = {
	.read_folio = lepusfs_read_folio,
};

static const struct file_operations lepusfs_file_ops = {
	.llseek = generic_file_llseek,
	.read_iter = generic_file_read_iter,
	.mmap_prepare = generic_file_readonly_mmap_prepare,
	.splice_read = filemap_splice_read,
};

static struct inode *lepusfs_iget(struct super_block *sb, u32 index);

static struct dentry *lepusfs_lookup_inode(struct inode *dir, struct dentry *dentry,
					  unsigned int flags)
{
	struct lepusfs_sb *s = dir->i_sb->s_fs_info;
	const struct qstr *name = &dentry->d_name;
	int index;

	atomic64_inc(&s->lookups);
	index = lepusfs_lookup(s->meta, dir->i_ino - 1, name->name, name->len);
	if (index == -ENOENT)
		return d_splice_alias(NULL, dentry);
	if (index < 0 || index >= s->count)
		return ERR_PTR(-EIO);
	return d_splice_alias(lepusfs_iget(dir->i_sb, index), dentry);
}

static int lepusfs_iterate(struct file *file, struct dir_context *ctx)
{
	struct inode *dir = file_inode(file);
	struct lepusfs_sb *s = dir->i_sb->s_fs_info;
	u32 parent = dir->i_ino - 1;

	if (!dir_emit_dots(file, ctx))
		return 0;
	/* Cookie 2 is the first entry after the root. Resume at the first
	 * entry not consumed by the caller, even with a tiny getdents buffer.
	 */
	for (; ctx->pos <= s->count; ctx->pos++) {
		const struct lepusfs_entry *e = s->entries + (ctx->pos - 1);

		if (le32_to_cpu(e->parent) < parent)
			continue;
		if (le32_to_cpu(e->parent) > parent)
			break;
		if (!dir_emit(ctx, s->strings + le32_to_cpu(e->name),
			      le16_to_cpu(e->len), ctx->pos, S_DT(le16_to_cpu(e->mode))))
			break;
	}
	return 0;
}

static const struct inode_operations lepusfs_dir_iops = {
	.lookup = lepusfs_lookup_inode,
};

static const struct file_operations lepusfs_dir_ops = {
	.read = generic_read_dir,
	.llseek = generic_file_llseek,
	.iterate_shared = lepusfs_iterate,
};

static struct inode *lepusfs_iget(struct super_block *sb, u32 index)
{
	struct lepusfs_sb *s = sb->s_fs_info;
	const struct lepusfs_entry *e = s->entries + index;
	struct inode *inode = iget_locked(sb, index + 1);
	time64_t epoch = le32_to_cpu(s->meta->epoch);

	if (!inode)
		return ERR_PTR(-ENOMEM);
	if (!(inode->i_state & I_NEW))
		return inode;

	inode->i_mode = le16_to_cpu(e->mode);
	i_uid_write(inode, le32_to_cpu(e->uid));
	i_gid_write(inode, le32_to_cpu(e->gid));
	inode_set_mtime_to_ts(inode, inode_set_atime_to_ts(inode,
			      inode_set_ctime(inode, epoch, 0)));
	inode->i_size = le32_to_cpu(e->size);
	inode->i_blocks = DIV_ROUND_UP(inode->i_size, 512);
	if (S_ISDIR(inode->i_mode)) {
		set_nlink(inode, 2);
		for (u32 i = index + 1; i < s->count; i++) {
			u32 parent = le32_to_cpu(s->entries[i].parent);

			if (parent > index)
				break;
			if (parent == index && S_ISDIR(le16_to_cpu(s->entries[i].mode)))
				inc_nlink(inode);
		}
		inode->i_op = &lepusfs_dir_iops;
		inode->i_fop = &lepusfs_dir_ops;
	} else {
		inode->i_mapping->a_ops = &lepusfs_aops;
		if (S_ISLNK(inode->i_mode)) {
			inode_nohighmem(inode);
			inode->i_op = &page_symlink_inode_operations;
		} else {
			inode->i_fop = &lepusfs_file_ops;
		}
	}
	unlock_new_inode(inode);
	return inode;
}

static int lepusfs_statfs(struct dentry *dentry, struct kstatfs *buf)
{
	struct super_block *sb = dentry->d_sb;
	struct lepusfs_sb *s = sb->s_fs_info;

	buf->f_type = sb->s_magic;
	buf->f_bsize = sb->s_blocksize;
	buf->f_blocks = s->bytes / sb->s_blocksize;
	buf->f_files = s->count;
	buf->f_namelen = NAME_MAX;
	buf->f_fsid = u64_to_fsid(huge_encode_dev(sb->s_bdev->bd_dev));
	return 0;
}

static const struct super_operations lepusfs_super_ops = {
	.statfs = lepusfs_statfs,
};

static int lepusfs_read_index(struct super_block *sb)
{
	struct lepusfs_sb *s = sb->s_fs_info;
	u64 device_bytes = bdev_nr_bytes(sb->s_bdev);
	struct lepusfs_header_v0 *meta;
	u32 *scratch, crc;
	int bytes, size;
	bool compressed = false;

	if (device_bytes < SZ_4K)
		return -EINVAL;
	s->input = kmalloc(SZ_4K, GFP_KERNEL);
	if (!s->input)
		return -ENOMEM;
	s->bytes = SZ_4K;
	if (lepusfs_read(sb, 0, s->input, SZ_4K))
		return -EIO;
	bytes = lepusfs_header(s->input, device_bytes);
	if (bytes < 0)
		return bytes;

	/* Keep the exact header that determined the allocation limits. */
	meta = kvmalloc(bytes, GFP_KERNEL);
	if (!meta)
		return -ENOMEM;
	s->meta = meta;
	memcpy(meta, s->input, SZ_4K);
	s->bytes = le32_to_cpu(meta->bytes);
	if (lepusfs_read(sb, SZ_4K, (u8 *)meta + SZ_4K, bytes - SZ_4K))
		return -EIO;
	crc = le32_to_cpu(meta->crc);
	meta->crc = 0;
	if (~crc32_le(~0U, meta, bytes) != crc)
		return -EINVAL;
	meta->crc = cpu_to_le32(crc);

	s->count = le32_to_cpu(meta->entries);
	scratch = kvmalloc_array(s->count, sizeof(*scratch), GFP_KERNEL);
	if (!scratch)
		return -ENOMEM;
	size = lepusfs_validate(meta, bytes, scratch);
	kvfree(scratch);
	if (size < 0)
		return size;

	s->ngroups = le32_to_cpu(meta->groups);
	s->entries = (const void *)(meta + 1);
	s->groups = (const void *)(s->entries + s->count);
	s->strings = (const char *)(s->groups + s->ngroups);
	for (u32 i = 0; i < s->count; i++) {
		const struct lepusfs_entry *e = s->entries + i;

		if (!uid_valid(make_kuid(sb->s_user_ns, le32_to_cpu(e->uid))) ||
		    !gid_valid(make_kgid(sb->s_user_ns, le32_to_cpu(e->gid))))
			return -EINVAL;
	}
	if (s->ngroups) {
		const struct lepusfs_group *last = s->groups + s->ngroups - 1;
		u32 end = le32_to_cpu(last->offset) + le32_to_cpu(last->stored);
		u32 tail = s->bytes - end;

		if (lepusfs_read(sb, end, s->input, tail))
			return -EIO;
		if (memchr_inv(s->input, 0, tail))
			return -EINVAL;
		s->output = kvmalloc(size, GFP_KERNEL);
		if (!s->output)
			return -ENOMEM;
	}
	for (u32 i = 0; i < s->ngroups; i++)
		compressed |= s->groups[i].codec != 0;
	if (compressed) {
		s->xz = xz_dec_init(XZ_PREALLOC, SZ_4M);
		if (!s->xz)
			return -ENOMEM;
	}
	pr_info("MoonBit validated entries=%u groups=%u metadata=%d image=%u\n",
		s->count, s->ngroups, bytes, s->bytes);
	return 0;
}

static int lepusfs_fill_super(struct super_block *sb, struct fs_context *fc)
{
	struct lepusfs_sb *s;
	struct inode *root;
	int err;

	if (!sb_set_blocksize(sb, SZ_4K))
		return -EINVAL;
	s = kzalloc(sizeof(*s), GFP_KERNEL);
	if (!s)
		return -ENOMEM;
	s->cached = -1;
	mutex_init(&s->lock);
	sb->s_fs_info = s;
	sb->s_op = &lepusfs_super_ops;
	sb->s_magic = LEPUSFS_MAGIC;
	sb->s_maxbytes = SZ_256M;
	sb->s_flags |= SB_RDONLY | SB_NOATIME;
	sb->s_time_min = 0;
	sb->s_time_max = U32_MAX;
	sb->s_time_gran = NSEC_PER_SEC;
	err = lepusfs_read_index(sb);
	if (err)
		return err;

	root = lepusfs_iget(sb, 0);
	if (IS_ERR(root))
		return PTR_ERR(root);
	sb->s_root = d_make_root(root);
	return sb->s_root ? 0 : -ENOMEM;
}

static void lepusfs_release(struct super_block *sb)
{
	struct lepusfs_sb *s = sb->s_fs_info;

	if (!s)
		return;
	sb->s_fs_info = NULL;
	xz_dec_end(s->xz);
	kvfree(s->output);
	kfree(s->input);
	kvfree(s->meta);
	kfree(s);
}

/* Also called when fill_super failed before publishing a root. */
static void lepusfs_kill_sb(struct super_block *sb)
{
	struct lepusfs_sb *s = sb->s_fs_info;
	bool mounted = sb->s_root != NULL;

	kill_block_super(sb);
	if (mounted)
		pr_info("MoonBit lookups=%lld ranges=%llu decodes=%llu reads=%llu\n",
			atomic64_read(&s->lookups), s->ranges, s->decodes, s->reads);
	lepusfs_release(sb);
}

static int lepusfs_get_tree(struct fs_context *fc)
{
	fc->sb_flags |= SB_RDONLY;
	return get_tree_bdev(fc, lepusfs_fill_super);
}

static int lepusfs_reconfigure(struct fs_context *fc)
{
	return fc->sb_flags & SB_RDONLY ? 0 : -EROFS;
}

static const struct fs_context_operations lepusfs_context_ops = {
	.get_tree = lepusfs_get_tree,
	.reconfigure = lepusfs_reconfigure,
};

static int lepusfs_init_context(struct fs_context *fc)
{
	fc->ops = &lepusfs_context_ops;
	return 0;
}

static struct file_system_type lepusfs_type = {
	.name = "lepusfs",
	.init_fs_context = lepusfs_init_context,
	.kill_sb = lepusfs_kill_sb,
	.fs_flags = FS_REQUIRES_DEV,
};

static int __init lepusfs_init(void)
{
	return register_filesystem(&lepusfs_type);
}
fs_initcall(lepusfs_init);

#if IS_ENABLED(CONFIG_KUNIT)
#include <kunit/test.h>

static void lepusfs_xz_bounds(struct kunit *test)
{
	/* The two optional sizes occupy three bytes before the BCJ filter. */
	u8 header[] = { [7] = 1, [13] = 0xc1, 0x80, 1, 1, 10 };
	u8 tail[20] = { [1] = 1, [12] = 1 };

	KUNIT_EXPECT_TRUE(test, lepusfs_xz_header(header, sizeof(header)));
	KUNIT_EXPECT_FALSE(test, lepusfs_xz_header(header, 13));
	KUNIT_EXPECT_FALSE(test, lepusfs_xz_header(header, 15));
	KUNIT_EXPECT_FALSE(test, lepusfs_xz_header(header, 17));
	header[17] = 4;
	KUNIT_EXPECT_FALSE(test, lepusfs_xz_header(header, sizeof(header)));
	header[7] = 0;
	header[13] = 0;
	KUNIT_EXPECT_FALSE(test, lepusfs_xz_header(header, sizeof(header)));
	KUNIT_EXPECT_TRUE(test, lepusfs_xz_one_block(tail, sizeof(tail)));
	KUNIT_EXPECT_FALSE(test, lepusfs_xz_one_block(tail, 11));
	KUNIT_EXPECT_FALSE(test, lepusfs_xz_one_block(tail + 1, sizeof(tail) - 1));
	tail[1] = 2;
	KUNIT_EXPECT_FALSE(test, lepusfs_xz_one_block(tail, sizeof(tail)));
	put_unaligned_le32(U32_MAX, tail + 12);
	KUNIT_EXPECT_FALSE(test, lepusfs_xz_one_block(tail, sizeof(tail)));
}

static void lepusfs_device_bounds(struct kunit *test)
{
	struct super_block *sb = kunit_kzalloc(test, sizeof(*sb), GFP_KERNEL);
	struct lepusfs_sb s = { .bytes = SZ_4K };
	u8 dst[2] = { 1, 2 };

	KUNIT_ASSERT_NOT_NULL(test, sb);
	sb->s_fs_info = &s;
	KUNIT_EXPECT_EQ(test, lepusfs_read(sb, SZ_4K, dst, 0), 0);
	KUNIT_EXPECT_EQ(test, lepusfs_read(sb, SZ_4K - 1, dst, 2), -EIO);
	KUNIT_EXPECT_EQ(test, lepusfs_read(sb, U32_MAX, dst, 2), -EIO);
	KUNIT_EXPECT_EQ(test, s.reads, 0);
}

static void lepusfs_partial_mount(struct kunit *test)
{
	struct super_block *sb = kunit_kzalloc(test, sizeof(*sb), GFP_KERNEL);
	struct lepusfs_sb *s;

	KUNIT_ASSERT_NOT_NULL(test, sb);
	s = kzalloc(sizeof(*s), GFP_KERNEL);
	KUNIT_ASSERT_NOT_NULL(test, s);
	sb->s_fs_info = s;
	/* As on an invalid index, no decoder or output has been allocated. */
	s->input = kmalloc(SZ_4K, GFP_KERNEL);
	s->meta = kvmalloc(SZ_4K, GFP_KERNEL);
	KUNIT_EXPECT_NOT_NULL(test, s->input);
	KUNIT_EXPECT_NOT_NULL(test, s->meta);
	lepusfs_release(sb);
	KUNIT_EXPECT_NULL(test, sb->s_fs_info);
	lepusfs_release(sb);
}

static struct kunit_case lepusfs_cases[] = {
	KUNIT_CASE(lepusfs_xz_bounds),
	KUNIT_CASE(lepusfs_device_bounds),
	KUNIT_CASE(lepusfs_partial_mount),
	{}
};

static struct kunit_suite lepusfs_suite = {
	.name = "lepusfs",
	.test_cases = lepusfs_cases,
};
kunit_test_suite(lepusfs_suite);
#endif
