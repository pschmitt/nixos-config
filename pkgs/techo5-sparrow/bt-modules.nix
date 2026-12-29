# The Smart Clock's Bluetooth stack as modules for Lenovo's two stock kernels
# (2020/ and 2021/), made by upstream's build-bt-modules.sh. The script checks
# that every symbol the modules import has the stock kernel's version.
{
  lib,
  bc,
  bison,
  boardFiles,
  fetchFromGitHub,
  fetchFromGitLab,
  flex,
  openssl,
  perl,
  pkgsCross,
  python3,
  stdenv,
  writeShellApplication,
}:

let
  # Both commits are named in build-bt-modules.sh as well. When it moves on,
  # the git stand-in below fails the build.
  kernelCommit = "c30552e46c0a2aaa4e997745b0d8b213a98c7f3d";
  cipCommit = "e5b7cf3a31a3280485ecbd28e460139ce327210e";

  kernel = fetchFromGitHub {
    owner = "BotchedRPR";
    repo = "cube-kernel";
    rev = kernelCommit;
    hash = "sha256-Hk3R/79o2evposnrhqy7hUdOovj7v/0FhyO7/acQITY=";
  };
  # The Bluetooth code: v4.4.302-cip116 of the Civil Infrastructure Platform.
  cip = fetchFromGitLab {
    owner = "cip-project";
    repo = "cip-kernel/linux-cip";
    rev = cipCommit;
    hash = "sha256-JEWGZ0TIdf+bAUmAXGW6AulNtbVfxFiKxBnGU5UPmYY=";
    nonConeMode = true;
    sparseCheckout = [
      "/net/bluetooth/"
      "/include/net/bluetooth/"
      "/drivers/bluetooth/hci_vhci.c"
    ];
  };

  # The script fetches its sources with git; they are already here.
  git = writeShellApplication {
    name = "git";
    text = ''
      [[ "$1" == "-C" ]] || { echo "git stand-in: unexpected: $*" >&2; exit 1; }
      tree="$2"
      shift 2
      case "$1" in
        rev-parse)
          case "$tree:''${*: -1}" in
            'src:${kernelCommit}^{commit}') echo ${kernelCommit} ;;
            'cip:${cipCommit}^{commit}') echo ${cipCommit} ;;
            *) echo "git stand-in: not the pinned source: $tree $*" >&2; exit 1 ;;
          esac
          ;;
        checkout | clean) ;;
        archive)
          shift 2
          tar -C "$tree" -c "$@"
          ;;
        *) echo "git stand-in: unexpected: $*" >&2; exit 1 ;;
      esac
    '';
  };

  cross = pkgsCross.aarch64-multiplatform.stdenv.cc;
in
stdenv.mkDerivation {
  name = "techo5-sparrow-bt-modules";

  dontUnpack = true;

  nativeBuildInputs = [
    bc
    bison
    cross
    flex
    git
    openssl
    perl
    python3
  ];

  hardeningDisable = [ "all" ];
  # The output is for the clock, and stripped already.
  dontFixup = true;

  buildPhase = ''
    runHook preBuild

    # The script calls the cross tools by Debian's names.
    mkdir -p cross-bin
    for tool in ${cross}/bin/${cross.targetPrefix}*; do
      ln -s "$tool" "cross-bin/aarch64-linux-gnu-''${tool##*/${cross.targetPrefix}}"
    done
    export PATH="$PWD/cross-bin:$PATH"
    export CC=aarch64-linux-gnu-gcc

    mkdir -p repo/tools/linux
    cp -r ${boardFiles} repo/tools/linux/sparrow

    # The script's fixed work directory is in /var/tmp, which the sandbox lacks.
    work=/tmp/techo5-sparrow-kernel
    substituteInPlace repo/tools/linux/sparrow/build-bt-modules.sh \
      --replace-fail "W=/var/tmp/techo5-sparrow-kernel" "W=$work"
    mkdir -p "$work"
    cp -r ${kernel} "$work/src"
    cp -r ${cip} "$work/cip"
    chmod -R u+w repo "$work"
    patchShebangs "$work/src/scripts"
    grep -rlZ --include='Makefile*' /bin/pwd "$work/src" | xargs -0 -r sed -i 's|/bin/pwd|pwd|g'

    bash repo/tools/linux/sparrow/build-bt-modules.sh

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    for set in 2020 2021
    do
      install -Dm644 -t "$out/$set" "repo/build/sparrow-bt-modules/$set"/*.ko
    done
    runHook postInstall
  '';

  meta = {
    description = "Bluetooth kernel modules for the Lenovo Smart Clock's stock kernels";
    license = lib.licenses.gpl2Only;
    platforms = [ "x86_64-linux" ];
  };
}
