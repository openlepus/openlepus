// AArch64 UEFI ABI. The Linux stub fetches its archive via LoadFile2.
#include <efi.h>

#define TEXT_LEN(s) (sizeof(s) / sizeof((s)[0]) - 1)
#define SLOT_MARK L"OpenLepus EFI: selected slot "
#define SLOT_ARGS L"console=ttyAMA0 earlycon=pl011,0x09000000 rdinit=/init panic=3 " \
                  L"OPENLEPUS_ROLE=router OPENLEPUS_SLOT="
#define TRIAL_ARGS SLOT_ARGS L"A OPENLEPUS_TRY="
#define ERROR_MARK L"OpenLepus EFI: failure "

extern int boot(void);
static EFI_BOOT_SERVICES *bs;
static EFI_HANDLE parent;
static EFI_SIMPLE_TEXT_OUT_PROTOCOL *console;
static EFI_BLOCK_IO_PROTOCOL *disk;
static UINTN archive_len, archive_lba;
static UINT32 header[128] __attribute__((aligned(4096)));

static EFI_STATUS read_blocks(UINTN lba, UINTN bytes, void *dst) {
    return disk->ReadBlocks(disk, disk->Media->MediaId, lba, bytes, dst);
}

int disk_word(int sector, int word) {
    if ((unsigned)word >= 128 || read_blocks(sector, 512, header)) return -1;
    return header[word];
}

int consume_trial(void) {
    header[0] = 0;
    return disk->WriteBlocks(disk, disk->Media->MediaId, 9, 512, header) ||
           disk->FlushBlocks(disk);
}

static EFI_STATUS EFIAPI initrd(EFI_LOAD_FILE_PROTOCOL *self, EFI_DEVICE_PATH *path,
                               BOOLEAN policy, UINTN *size, void *dst) {
    if (policy) return EFI_UNSUPPORTED;
    if (!dst || *size < archive_len + 65536) {
        *size = archive_len + 65536;
        return EFI_BUFFER_TOO_SMALL;
    }
    *size = archive_len + 65536;
    EFI_STATUS rc = read_blocks(archive_lba, archive_len, dst);
    if (rc) return rc;
    // A second newc archive holds the board identity and update trust anchor.
    return read_blocks(128, 65536, (UINT8 *)dst + archive_len);
}

static EFI_GUID file_id = {0x4006c0c1,0xfcb3,0x403e,{0x99,0x6d,0x4a,0x6c,0x87,0x24,0xe0,0x6d}};
static EFI_GUID path_id = EFI_DEVICE_PATH_PROTOCOL_GUID;
static EFI_GUID loaded_id = EFI_LOADED_IMAGE_PROTOCOL_GUID;
static EFI_LOAD_FILE_PROTOCOL file = {initrd};
static struct {
    VENDOR_DEVICE_PATH vendor;
    EFI_DEVICE_PATH end;
} path = {
    {{MEDIA_DEVICE_PATH, MEDIA_VENDOR_DP, {20,0}},
     {0x5568e427,0x68fc,0x4f3d,{0xac,0x74,0xca,0x55,0x52,0x31,0xcc,0x68}}},
    {END_DEVICE_PATH_TYPE, END_ENTIRE_DEVICE_PATH_SUBTYPE, {4,0}}
};

int start_linux(int slot, int trial, int sector, int kernel, int archive) {
    static CHAR16 mark[] = SLOT_MARK L"A\r\n";
    CHAR16 selected = slot == 2 ? 'R' : 'A' + slot;
    mark[TEXT_LEN(SLOT_MARK)] = selected;
    console->OutputString(console, mark);
    EFI_PHYSICAL_ADDRESS addr = 0;
    EFI_HANDLE child = NULL;
    EFI_LOADED_IMAGE *image;
    UINTN blocks = (kernel + 511) / 512;
    UINTN pages = (blocks + 7) / 8;
    if (archive % 512 || bs->AllocatePages(AllocateAnyPages, EfiLoaderData, pages, &addr)) return 3;
    EFI_STATUS status = read_blocks(sector, blocks * 512, (void *)addr);
    console->OutputString(console, L"OpenLepus EFI: kernel read\r\n");
    if (!status) status = bs->LoadImage(FALSE, parent, NULL, (void *)addr, kernel, &child);
    bs->FreePages(addr, pages);
    if (status) return 4;
    static CHAR16 options[] = TRIAL_ARGS L"0";
    options[TEXT_LEN(SLOT_ARGS)] = selected;
    options[TEXT_LEN(TRIAL_ARGS)] = '0' + trial;
    archive_lba = sector + blocks;
    archive_len = archive;
    if (!bs->HandleProtocol(child, &loaded_id, (void **)&image)) {
        image->LoadOptions = options;
        image->LoadOptionsSize = sizeof(options);
        console->OutputString(console, L"OpenLepus EFI: Linux EFI stub\r\n");
        bs->StartImage(child, NULL, NULL);
    }
    bs->UnloadImage(child);
    return 5;
}

EFI_STATUS EFIAPI efi_main(EFI_HANDLE handle, EFI_SYSTEM_TABLE *st) {
    EFI_GUID block_id = EFI_BLOCK_IO_PROTOCOL_GUID;
    EFI_HANDLE *handles, provider = NULL;
    UINTN count;
    parent = handle;
    console = st->ConOut;
    bs = st->BootServices;
    if (bs->LocateHandleBuffer(ByProtocol, &block_id, NULL, &count, &handles)) return EFI_NOT_FOUND;
    // This virtual board has exactly one non-removable system disk.
    for (UINTN i = 0; i < count; i++) {
        EFI_BLOCK_IO_PROTOCOL *io;
        if (bs->HandleProtocol(handles[i], &block_id, (void **)&io)) continue;
        if (!io->Media->LogicalPartition && !io->Media->RemovableMedia &&
            io->Media->BlockSize == 512 && io->Media->MediaPresent) {
            if (disk) return EFI_UNSUPPORTED;
            disk = io;
        }
    }
    bs->FreePool(handles);
    if (!disk) return EFI_NOT_FOUND;
    if (bs->InstallMultipleProtocolInterfaces(&provider, &path_id, &path, &file_id, &file, NULL))
        return EFI_DEVICE_ERROR;
    st->ConOut->OutputString(st->ConOut, L"OpenLepus EFI: selecting boot slot\r\n");
    int code = boot();
    CHAR16 msg[] = ERROR_MARK L"0\r\n";
    msg[TEXT_LEN(ERROR_MARK)] += code;
    st->ConOut->OutputString(st->ConOut, msg);
    bs->UninstallMultipleProtocolInterfaces(provider, &path_id, &path, &file_id, &file, NULL);
    return EFI_LOAD_ERROR;
}
