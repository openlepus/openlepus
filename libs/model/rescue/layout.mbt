///|
/// ARM64 virt uses 512-byte logical sectors. See the board disk layouts in
/// docs/firmware.md and the boot record reader in platform/efi/rescue/boot.mbt.
pub const SECTOR_BYTES : Int32 = 512

///|
pub const CONFIRMED_SECTOR : Int32 = 8

///|
pub const TRIAL_SECTOR : Int32 = 9

///|
pub const LAYOUT_SECTOR : Int32 = 10

///|
pub const RECEIPT_SECTOR : Int32 = 11

///|
/// The direct disk ends immediately after B. EFI has an extra recovery slot.
pub const DIRECT_SECTORS : Int32 = 145 * 1024 * 1024 / SECTOR_BYTES

///|
pub const SLOT_A_SECTOR : Int32 = 49 * 1024 * 1024 / SECTOR_BYTES

///|
pub const SLOT_B_SECTOR : Int32 = 97 * 1024 * 1024 / SECTOR_BYTES

///|
/// The upload cap includes the signature. Never exceed a single slot.
pub const MAX_PACKAGE_BYTES : Int32 = 48 * 1024 * 1024

///|
/// Both OLST and OLUP use RSA-2048 followed by a one-sector header.
pub const SIGNATURE_BYTES : Int32 = 256

///|
pub const SIGNED_HEADER_BYTES : Int32 = SIGNATURE_BYTES + SECTOR_BYTES

///|
/// tools/image.mbtx appends the release label after two SHA-256 digests.
pub const RELEASE_START : Int32 = 96

///|
pub const RELEASE_END : Int32 = RELEASE_START + 40

///|
/// OLUP authenticates each 128 KiB payload block by its SHA-256 digest.
pub const BLOCK_BYTES : Int32 = 128 * 1024

///|
const DIGEST_BYTES : Int32 = 32
