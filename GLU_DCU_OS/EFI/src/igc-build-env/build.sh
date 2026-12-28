#!/bin/sh
set -eu

if [ "$#" -lt 2 ] || [ "$#" -gt 3 ]; then
    echo "Usage: $0 SDK_ROOT KERNEL_BUILD_RELATIVE_PATH [CROSS_COMPILE_PREFIX]" >&2
    exit 2
fi

sdk_root=$(realpath "$1")
kernel_build_rel=$2
cross_compile=${3:-}
kernel_build="$sdk_root/$kernel_build_rel"
driver_dir=$(realpath "$(dirname "$0")/../igc-i226-centos7-3.10")
env_dir=$(realpath "$(dirname "$0")")
image=wrl-igc-build:local
expected_release=3.10.62-ltsi-WR6.0.0.18_standard

for required in Makefile .config Module.symvers include/generated/utsrelease.h; do
    if [ ! -f "$kernel_build/$required" ]; then
        echo "Missing required SDK file: $kernel_build/$required" >&2
        exit 1
    fi
done

actual_release=$(sed -n 's/^#define UTS_RELEASE "\(.*\)"/\1/p' \
    "$kernel_build/include/generated/utsrelease.h")
if [ "$actual_release" != "$expected_release" ]; then
    echo "Kernel release mismatch: expected $expected_release, got ${actual_release:-unknown}" >&2
    exit 1
fi

if ! docker image inspect "$image" >/dev/null 2>&1; then
    docker build --tag "$image" "$env_dir"
fi

docker run --rm --platform linux/amd64 \
    --volume "$sdk_root:/sdk:ro" \
    --volume "$driver_dir:/src" \
    --env KERNEL_BUILD_REL="$kernel_build_rel" \
    --env CROSS_COMPILE="$cross_compile" \
    "$image" sh -ec '
        make -C "/sdk/$KERNEL_BUILD_REL" M=/src ARCH=i386 \
            CROSS_COMPILE="$CROSS_COMPILE" modules
        file /src/igc.ko
    '
