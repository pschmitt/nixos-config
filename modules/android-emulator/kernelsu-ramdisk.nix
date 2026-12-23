# An emulator ramdisk with KernelSU in it: its init loads the KernelSU kernel
# module before Android starts. The system image itself stays untouched.
{
  fetchurl,
  runCommand,
  # The system image's own ramdisk
  ramdisk,
}:
let
  # Keep the manager app (me.weishu.kernelsu) on the device at this version.
  version = "3.3.2";
  # Kernel of the Android 17 (37.0) images; a mismatch does not boot.
  kmi = "android16-6.12";
  asset =
    name: hash:
    fetchurl {
      url = "https://github.com/tiann/KernelSU/releases/download/v${version}/${name}";
      inherit hash;
    };
  ksud = asset "ksud-x86_64-unknown-linux-musl" "sha256-qcT//hdQ4T5/NU+mj1m3DKbGPD4sUHpuM1+lZYp3Wyg=";
  ksuinit = asset "ksuinit-x86_64" "sha256-SlJWtSB4k9vIi+Jvyg9TpB58GfAppja3kaBJtl4kx2Q=";
  lkm = asset "lkm-x86_64-${kmi}_kernelsu.ko" "sha256-kBc4OQ0VK5xe16OizIcrd6sgc2hzm7lrg55k0m7nokY=";
in
runCommand "kernelsu-ramdisk-${version}" { } ''
  install -m 0755 ${ksud} ksud
  # The patcher reads and backs up its input: give it a writable copy.
  install -m 0644 ${ramdisk} ramdisk.img
  mkdir "$out"
  ./ksud boot-patch --ramdisk --arch x86_64 --kmi ${kmi} --allow-shell \
    --boot ramdisk.img --init ${ksuinit} --module ${lkm} \
    --out "$out" --out-name ramdisk.img
  test -s "$out/ramdisk.img"
''
