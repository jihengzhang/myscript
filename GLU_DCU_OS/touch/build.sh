#!/bin/sh
# Rebuild the checked-in glu-touch binary; needs gcc but no 32-bit libc.
set -eu
cd "$(dirname "$0")"
gcc -m32 -march=i686 -idirafter /usr/include/x86_64-linux-gnu -Os -Wall -Wextra -ffreestanding -fno-pic -no-pie -fno-stack-protector \
  -fno-asynchronous-unwind-tables -nostdlib -static -Wl,--build-id=none -s -o glu-touch glu-touch.c
