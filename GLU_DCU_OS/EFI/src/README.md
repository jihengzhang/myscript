# GLU build sources

- `grub-2.12/` contains the GNU GRUB 2.12 source archive and its signature-verification keyring. SHA-256 of the archive: `f3c97391f7c4eaa677a78e090c7e97e6dc47b16f655f04683ebd37bef7fe0faa`. The configured/compiled GRUB tree remains under `.build/`.
- `igc-i226-centos7-3.10/` is the IGC driver source at commit `62c309b4b841ecdb1dc23430706f3679f338fc30`. It includes PCI ID `8086:0d9f` (Intel I225-IT); its CentOS 7.3 kernel 3.10 port has not been validated with Wind River Linux.
- `igc-build-env/` contains a container recipe and wrapper for building the module against a supplied kernel SDK. The wrapper rejects SDK build trees without `.config`, `Module.symvers`, generated release headers, or the exact target kernel release.

Build the container with `docker build -t wrl-igc-build:local GLU_DCU_OS/EFI/src/igc-build-env`, then pass the SDK root and the kernel build directory relative to it:

```sh
GLU_DCU_OS/EFI/src/igc-build-env/build.sh /path/to/sdk path/to/kernel/build
```

If the SDK includes a cross-compiler, pass its prefix as the third argument using its path inside the container (under `/sdk`). The target-SDK driver build has not yet been run.

No Wind River kernel SDK or source has been downloaded. `codewarrior.zip` is CodeWarrior Development Studio for Microcontrollers V6.2, not a Linux SDK. The existing GLU root filesystem archive does not include the matching kernel build tree. Obtain the 32-bit Wind River Linux 3.10.62 SDK/build output and toolchain from the original product vendor before compiling a loadable module.

## WR6-adjacent POC (2026-12-28)

- The closest public build identification found is `3.10.62-ltsi-WR6.0.0.27_standard`, not the target `.18`. The [NCC Group ASA firmware metadata](https://github.com/nccgroup/asafw/blob/09d33ca8b632b664822a4678a8f17d2ac241830a/asadb.json) identifies it with Wind River Sourcery CodeBench 4.8-47; this is firmware metadata, not a kernel SDK or build tree. Another [recovery log](https://github.com/arthurcadore/network-captures/blob/6987d5a7847272c79c4315383ac890b111cad548/Logs/FW-Recovery/Recovery-AN6000-G16.log) reports the same `.27` release but uses a different Buildroot toolchain.
- A compile probe was run against the signature-verified upstream Linux 3.10.62 source with `ARCH=i386`. This is not Wind River source. The candidate IGC port does not compile against stock 3.10.62: after temporary header/compiler compatibility shims, it still requires numerous networking, PCI, DMA, IRQ, and timekeeping APIs absent from that upstream baseline. No `.ko` was produced.
- This failure does not prove that the Wind River `.27` build lacks those backports, but it does show the candidate CentOS 7.3/3.10 port is not a drop-in driver for stock 3.10.62. No module was loaded and no OS image or test board was modified. Do not treat this POC as ABI validation for the target `.18` kernel.
