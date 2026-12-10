#!/bin/sh
set -e

if [ $# -lt 2 ]; then echo "usage: ./build.sh <cmd> <guest>"; exit 1; fi

GUEST=$2
OUT="build/$GUEST"
ELF="$OUT/glassheap.elf"

case "$1" in
  build) 
    mkdir -p "build/$GUEST"
    llvm-mc -triple=riscv64 -mattr=+m,+f,+d -filetype=obj boot.s -o build/boot.o

    odin build guest/$GUEST/$GUEST.odin -file -target:freestanding_riscv64 -build-mode:obj -no-crt -no-entry-point -default-to-nil-allocator -out:build/$GUEST/main

    ld.lld -T link.ld build/$GUEST/main-*.o build/boot.o -o build/$GUEST/glassheap.elf --defsym __tls_get_addr=0x80000000 
    rm -f "$OUT"/main-*.o ;;

  run) odin run . -- cpu "$ELF" 2>&1 >/dev/null  ;;

  trace) odin run . -- cpu "$ELF" 2>/dev/null | tee "$OUT/glassheap.txt" ;;

  qemu) qemu-system-riscv64 -machine virt -nographic -bios none -kernel "$ELF" -d in_asm,cpu -accel tcg,one-insn-per-tb=on 2> "$OUT/qemu.txt";;

  qemu-fast) qemu-system-riscv64 -machine virt -nographic -bios none -kernel "$ELF" ;;

  hunt) odin run tool/hunt -- "$OUT/qemu.txt" "$OUT/glassheap.txt" ;;

  *) echo "usage: ./build.sh <build|run|trace|qemu|hunt> <guest>" ;;
esac
