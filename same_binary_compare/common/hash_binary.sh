#!/usr/bin/env bash
# ======================================================================================================================
# hash_binary.sh - fingerprint of the program: sha256 of the ELF file and of its loadable image
# ======================================================================================================================
# PURPOSE  Every way writes the same elf_sha256.txt, so the collector (and the CI jobs) can prove that all four ways ran
#          the SAME binary. Two hashes:
#            elf    sha256 of the ELF file as given (changes with build paths / debug info)
#            image  sha256 of the flat loadable image made by common/elf_tool.pl (PT_LOAD bytes from 0x8000_0000);
#                   this is what the cores really execute. Same method as `objcopy -O binary` for normal links.
#          If a RISC-V objcopy is on the PATH (riscv-none-elf-, riscv64-unknown-elf-, riscv64-linux-gnu-), the objcopy
#          image is hashed too and "image_methods_equal=yes|no" is written (the earlier runs used objcopy).
# INPUTS   $1 = ELF file, $2 = output file (default: elf_sha256.txt in the current folder); env RAM_BASE_HEX (80000000)
# OUTPUTS  key=value lines: elf_sha256=..., image_sha256=..., image_bytes=..., [objcopy_image_sha256=..., image_methods_equal=...]
# EXAMPLE  bash common/hash_binary.sh coremark.elf results/x/elf_sha256.txt
# ======================================================================================================================
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ELF="${1:?usage: hash_binary.sh <elf> [out.txt]}"
OUT="${2:-elf_sha256.txt}"
[ -f "$ELF" ] || { echo "ERROR: ELF not found: $ELF" >&2; exit 1; }
command -v sha256sum >/dev/null || { echo "ERROR: sha256sum not found (coreutils)" >&2; exit 1; }
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
RAM_BASE_HEX="${RAM_BASE_HEX:-80000000}"              # base of the image (env; 10000 for a ROM build)
perl "$HERE/elf_tool.pl" image "$ELF" "$TMP/image.bin" --ram-base "$RAM_BASE_HEX" > /dev/null
{
  echo "elf_file=$(basename "$ELF")"
  echo "elf_sha256=$(sha256sum < "$ELF" | cut -c1-64)"
  echo "image_sha256=$(sha256sum < "$TMP/image.bin" | cut -c1-64)"
  echo "image_bytes=$(wc -c < "$TMP/image.bin" | tr -d ' ')"
  echo "image_method=elf_tool.pl (PT_LOAD file bytes from 0x$RAM_BASE_HEX)"
  for P in riscv-none-elf- riscv64-unknown-elf- riscv64-linux-gnu-; do
    if command -v "${P}objcopy" >/dev/null 2>&1; then
      "${P}objcopy" -O binary "$ELF" "$TMP/objcopy.bin"
      echo "objcopy_image_sha256=$(sha256sum < "$TMP/objcopy.bin" | cut -c1-64)"
      if cmp -s "$TMP/image.bin" "$TMP/objcopy.bin"; then echo "image_methods_equal=yes"; else echo "image_methods_equal=no"; fi
      break
    fi
  done
} > "$OUT"
cat "$OUT"
