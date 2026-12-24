#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
GRUB_BUILD_DIR=${GRUB_BUILD_DIR:-"$ROOT/.build/grub-2.12/build"}
TOOL=$GRUB_BUILD_DIR/grub-mkstandalone
EFI_OUTPUT_DIR=$ROOT/EFI/BOOT

if [ ! -x "$TOOL" ]; then
  printf 'GRUB 2.12 build tool not found: %s\n' "$TOOL" >&2
  exit 1
fi

case "$("$TOOL" --version)" in
  *"(GRUB) 2.12"*) ;;
  *)
    printf 'Expected GRUB 2.12: %s\n' "$("$TOOL" --version)" >&2
    exit 1
    ;;
esac

mkdir -p "$EFI_OUTPUT_DIR"

"$TOOL" -d "$GRUB_BUILD_DIR/grub-core" \
  -O x86_64-efi \
  --modules="part_msdos fat ext2 linux search search_fs_file search_fs_uuid configfile serial efi_gop efi_uga video video_fb all_video videoinfo" \
  --locales='' --fonts='' --themes='' \
  -o "$EFI_OUTPUT_DIR/BOOTX64.EFI" \
  "/boot/grub/grub.cfg=$ROOT/embedded-grub.cfg"
