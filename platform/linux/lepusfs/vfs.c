// SPDX-License-Identifier: GPL-2.0-only
// Linux adapter for the built-in MoonBit read-only filesystem experiment.
#include <linux/fs.h>
#include <linux/fs_context.h>
#include <linux/init.h>
#include <linux/kernel.h>

extern s32 lepusfs_probe(s32 a, s32 b);
extern s32 lepusfs_size(u32 encoded);
extern s32 lepusfs_read_byte(u32 encoded, u64 offset);

#define LEPUSFS_MAGIC 0x4c504653
#define FIRST_FILE_INO 2 /* simple_fill_super reserves inode 1 for the root. */

static const struct {
	const char *name;
	u32 encoded;
} records[] = {
	{ "hello",     0x42054103 }, /* 3 A, 5 B */
	{ "alternate", 0x59035802 }, /* 2 X, 3 Y */
	{ "invalid",   0x51015a00 }, /* 0 Z, 1 Q */
};

static ssize_t lepusfs_read(struct file *file, char __user *buf, size_t count,
			    loff_t *pos)
{
	u32 encoded = records[file_inode(file)->i_ino - FIRST_FILE_INO].encoded;
	u8 bytes[32];
	size_t n = 0;
	loff_t copied = 0;
	ssize_t ret;

	if (*pos < 0)
		return -EINVAL;
	while (n < count && n < sizeof(bytes)) {
		s32 byte = lepusfs_read_byte(encoded, (u64)*pos + n);

		if (byte == -1)
			break;
		if (byte < 0 || byte > 255)
			return -EIO;
		bytes[n++] = byte;
	}

	/* MoonBit already applied the file offset to this slice. */
	ret = simple_read_from_buffer(buf, count, &copied, bytes, n);
	*pos += copied;
	return ret;
}

static const struct file_operations lepusfs_file_ops = {
	.read = lepusfs_read,
	.llseek = generic_file_llseek,
};

static int lepusfs_fill_super(struct super_block *sb, struct fs_context *fc)
{
	static const struct tree_descr empty = { "" };
	int err;

	sb->s_flags |= SB_RDONLY;
	sb->s_maxbytes = MAX_LFS_FILESIZE;
	err = simple_fill_super(sb, LEPUSFS_MAGIC, &empty);
	if (err)
		return err;

	for (size_t i = 0; i < ARRAY_SIZE(records); i++) {
		struct dentry *entry = d_alloc_name(sb->s_root, records[i].name);
		struct inode *inode;
		s32 size;

		if (!entry)
			return -ENOMEM;
		inode = new_inode(sb);
		if (!inode) {
			dput(entry);
			return -ENOMEM;
		}
		inode->i_ino = FIRST_FILE_INO + i;
		inode->i_mode = S_IFREG | 0444;
		inode->i_fop = &lepusfs_file_ops;
		simple_inode_init_ts(inode);
		/* The malformed record stays visible so read can report EIO. */
		size = lepusfs_size(records[i].encoded);
		i_size_write(inode, size < 0 ? 0 : size);
		d_add(entry, inode);
	}
	return 0;
}

static int lepusfs_get_tree(struct fs_context *fc)
{
	return get_tree_nodev(fc, lepusfs_fill_super);
}

static int lepusfs_reconfigure(struct fs_context *fc)
{
	fc->sb_flags |= SB_RDONLY;
	return 0;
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
	.kill_sb = kill_litter_super,
};

static int __init lepusfs_init(void)
{
	if (lepusfs_probe(20, 22) != 42)
		return -EINVAL;
	pr_info("lepusfs: MoonBit probe 20 + 22 = 42\n");
	return register_filesystem(&lepusfs_type);
}
fs_initcall(lepusfs_init);
