# TECHO5 for the Lenovo Smart Clock (board "sparrow"). Upstream releases carry
# no image for it, so this makes one: the release's root filesystem for the
# Echo Shows, plus what upstream's tools/linux/sparrow/rootfs-from-release.sh
# adds (board configuration, busybox-extras, Bluetooth modules), with the
# daemon built from source.
#
# With updateUrl and updateKey the daemon asks that server for updates before
# the release channel, and the output also holds the (unsigned) manifest for
# it. modules/techo5-updates.nix signs and serves it.
{
  lib,
  buildGoModule,
  callPackage,
  curl,
  fetchFromGitHub,
  fetchurl,
  jq,
  openssl,
  python3,
  runCommand,
  writeShellApplication,

  # http://host:port, without a trailing slash
  updateUrl ? "",
  # base64 of the raw ed25519 public key
  updateKey ? "",
}:

assert (updateUrl == "") == (updateKey == "");

let
  # Written by update.sh.
  pins = lib.importJSON ./pins.json;
  version = lib.removePrefix "v" pins.tag;

  src = fetchFromGitHub {
    owner = "HuskerMinion";
    repo = "techo5";
    rev = pins.tag;
    hash = pins.srcHash;
  };

  # The board's own files as a fixed-output copy: the kernel modules, which
  # take a whole kernel build, are only rebuilt when these change and not with
  # every release. The image build below checks that the copy is current.
  boardFiles = runCommand "techo5-sparrow-board-files" {
    outputHashMode = "recursive";
    outputHashAlgo = "sha256";
    outputHash = pins.boardHash;
  } "cp -r ${src}/tools/linux/sparrow $out";

  btModules = callPackage ./bt-modules.nix { inherit boardFiles; };

  # Upstream picks the Bluetooth modules by the kernel's build date and knows
  # two. Our clock's kernel is a third, of November 2020, which takes the same
  # modules as the one of December 2020.
  overlay = runCommand "techo5-sparrow-overlay" { } ''
    cp -r --no-preserve=mode ${boardFiles}/overlay $out
    substituteInPlace $out/etc/techo5/device.conf --replace-fail \
      '*" 06:40:10 UTC 2020"*)' \
      '*" 06:40:10 UTC 2020"* | *" Nov 18 20:44:19 UTC 2020"*)'
  '';

  releaseRootfs = fetchurl {
    url = "https://github.com/HuskerMinion/techo5/releases/download/${pins.tag}/rootfs-${pins.tag}.tar.gz";
    hash = pins.rootfsHash;
  };

  # udhcpd for the setup hotspot. Alpine's mirrors only keep the latest build
  # of a package: when this 404s, take the current one.
  busyboxExtras = fetchurl {
    url = "https://dl-cdn.alpinelinux.org/alpine/v3.24/main/armv7/busybox-extras-1.37.0-r35.apk";
    hash = "sha256-Xkbzuoq94dvfUV3o4t3euEXCuNclQI4U5CkObwasBfI=";
  };

  echod = buildGoModule {
    pname = "techo5-echod-sparrow";
    inherit version src;
    inherit (pins) vendorHash;
    modRoot = "echod";
    subPackages = [ "cmd/echod" ];

    # The updater adds the board to the root filesystem's key twice. Fixed
    # after v1.6.91 (HuskerMinion/techo5#1358); then this changes nothing.
    postPatch = ''
      sed -i '/boardRootfs = "sparrow"/d' echod/internal/update/sparrow.go
    '';

    env.CGO_ENABLED = 0;
    # 32-bit, like the release's: the clock's display calls need it.
    preBuild = ''
      export GOOS=linux GOARCH=arm GOARM=7
    '';
    ldflags =
      let
        module = "github.com/HuskerMinion/techo5/echod/internal";
      in
      [
        "-s"
        "-w"
        "-X ${module}/layout.Version=${pins.tag}"
        "-X ${module}/layout.GitCommit=nix"
        "-X ${module}/layout.BuildDate=${pins.date}"
      ]
      ++ lib.optionals (updateUrl != "") [
        "-X ${module}/update.customURL=${updateUrl}"
        "-X ${module}/update.customKey=${updateKey}"
      ];

    # The binary is for another architecture.
    doCheck = false;
    dontFixup = true;
    postInstall = ''
      mv "$out/bin/linux_arm/echod" "$out/bin/echod"
      rmdir "$out/bin/linux_arm"
    '';
  };

  updateScript = writeShellApplication {
    name = "techo5-sparrow-update";
    runtimeInputs = [
      curl
      jq
      openssl
    ];
    text = builtins.readFile ./update.sh;
  };
in
runCommand "techo5-sparrow-${version}"
  {
    pname = "techo5-sparrow";
    inherit version src;

    nativeBuildInputs = [
      jq
      python3
    ];

    passthru = {
      inherit btModules echod;
      # A list: scripts/nix-update.sh does not recognize a bare package.
      updateScript = [ (lib.getExe updateScript) ];
      inherit (echod) goModules;
      rootfsName = "rootfs-${pins.tag}.tar.gz";
    };

    meta = {
      description = "TECHO5 root filesystem for the Lenovo Smart Clock";
      homepage = "https://github.com/HuskerMinion/techo5";
      changelog = "https://github.com/HuskerMinion/techo5/releases/tag/${pins.tag}";
      # TECHO5 itself, and the kernel's Bluetooth modules
      license = [
        lib.licenses.mit
        lib.licenses.gpl2Only
      ];
      maintainers = [ lib.maintainers.pschmitt ];
      platforms = [ "x86_64-linux" ];
    };
  }
  (
    ''
      diff -r ${boardFiles} ${src}/tools/linux/sparrow || {
        echo "boardHash in pins.json is not this release's, run update.sh" >&2
        exit 1
      }

      mkdir -p "$out"
      rootfs=rootfs-${pins.tag}.tar.gz
      python3 ${./make-rootfs.py} \
        --release ${releaseRootfs} \
        --apk ${busyboxExtras} \
        --overlay ${overlay} \
        --modules ${btModules} \
        --daemon ${echod}/bin/echod \
        --daemon-version '${pins.tag} (nix, ${pins.date})' \
        --out "$out/$rootfs"
    ''
    + lib.optionalString (updateUrl != "") ''
      cp ${echod}/bin/echod "$out/echod"

      entry() {
        jq -n --arg url "${updateUrl}/fetch/firmware/arm-sparrow/$1" \
          --arg sha256 "$(sha256sum "$out/$1" | cut -d' ' -f1)" \
          --argjson size "$(stat -c %s "$out/$1")" \
          '{$url, $sha256, $size}'
      }

      jq -n \
        --argjson rootfs "$(entry "$rootfs")" \
        --argjson binary "$(entry echod)" \
        '{
          version: "${pins.tag}",
          binaries: {"arm-sparrow": $binary},
          rootfs: {"arm-sparrow": $rootfs},
          notes: "Built with Nix. [What is new](https://github.com/HuskerMinion/techo5/releases/tag/${pins.tag})",
          release_url: "https://github.com/HuskerMinion/techo5/releases/tag/${pins.tag}"
        }' > "$out/manifest.json"
    ''
  )
