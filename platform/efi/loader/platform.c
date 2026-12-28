// AArch64 UEFI ABI.
#include <efi.h>
#include "../slot-root.h"

#define TEXT_LEN(s) (sizeof(s) / sizeof((s)[0]) - 1)
#define SLOT_MARK L"OpenLepus EFI: selected slot "
#define SLOT_ARGS L"console=ttyAMA0 earlycon=pl011,0x09000000 panic=3 " \
                  L"OPENLEPUS_ROLE=router OPENLEPUS_SLOT="
#define TRIAL_ARGS SLOT_ARGS L"A OPENLEPUS_TRY="
#define ERROR_MARK L"OpenLepus EFI: failure "

extern int boot(void);
static EFI_BOOT_SERVICES *bs;
static EFI_HANDLE parent;
static EFI_SIMPLE_TEXT_OUT_PROTOCOL *console;
static EFI_BLOCK_IO_PROTOCOL *disk;
static UINT32 header[128] __attribute__((aligned(4096)));

static EFI_STATUS read_blocks(UINTN lba, UINTN bytes, void *dst) {
    return disk->ReadBlocks(disk, disk->Media->MediaId, lba, bytes, dst);
}

// The heap-free loader keeps one aligned sector until the next read.
// AArch64 UEFI is little endian. Fetch both lengths without a second I/O.
int read_header(unsigned sector) {
    if (read_blocks(sector, sizeof header, header)) return -1;
    return header[0];
}

UINT64 header_lengths(void) {
    return header[1] | ((UINT64)header[2] << 32);
}

int write_trial(UINT32 word) {
    header[0] = word;
    return disk->WriteBlocks(disk, disk->Media->MediaId, 9, sizeof header, header) ||
           disk->FlushBlocks(disk);
}

static EFI_GUID loaded_id = EFI_LOADED_IMAGE_PROTOCOL_GUID;

int start_linux(int selected, int trial, int sector, int kernel, int archive) {
    static CHAR16 mark[] = SLOT_MARK L"A\r\n";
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
    static CHAR16 options[] = TRIAL_ARGS L"0" SLOT_TABLE;
    options[TEXT_LEN(SLOT_ARGS)] = selected;
    options[TEXT_LEN(TRIAL_ARGS)] = trial;
    if (slot_table(options + TEXT_LEN(TRIAL_ARGS L"0" SLOT_ROOT), sector + blocks, archive) &&
        !bs->HandleProtocol(child, &loaded_id, (void **)&image)) {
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
    EFI_HANDLE *handles;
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
    st->ConOut->OutputString(st->ConOut, L"OpenLepus EFI: selecting boot slot\r\n");
    int code = boot();
    CHAR16 msg[] = ERROR_MARK L"0\r\n";
    msg[TEXT_LEN(ERROR_MARK)] += code;
    st->ConOut->OutputString(st->ConOut, msg);
    return EFI_LOAD_ERROR;
}
