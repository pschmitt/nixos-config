{
  description = "Tiny Android launcher APKs that open another app with fixed extras (e.g. scrcpy remote apps)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    android-nixpkgs = {
      url = "github:tadfisher/android-nixpkgs";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      nixpkgs,
      android-nixpkgs,
      ...
    }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};

      buildToolsVersion = "36.1.0";
      platformVersion = "36";

      sdk = android-nixpkgs.sdk.${system} (sdkPkgs: [
        sdkPkgs.cmdline-tools-latest
        sdkPkgs."build-tools-${builtins.replaceStrings [ "." ] [ "-" ] buildToolsVersion}"
        sdkPkgs."platforms-android-${platformVersion}"
      ]);
      sdkRoot = "${sdk}/share/android-sdk";
      buildTools = "${sdkRoot}/build-tools/${buildToolsVersion}";
      androidJar = "${sdkRoot}/platforms/android-${platformVersion}/android.jar";

      # The launcher activity, compiled once; every generated APK reuses it
      launcher-dex = pkgs.stdenvNoCC.mkDerivation {
        name = "remote-app-launcher-dex";
        src = ./src;
        nativeBuildInputs = [ pkgs.jdk21_headless ];
        buildPhase = ''
          mkdir classes
          javac --release 8 -Xlint:-options -classpath ${androidJar} -d classes \
            remote/launcher/Launch.java
          ${buildTools}/d8 --min-api 26 --lib ${androidJar} --output . \
            classes/remote/launcher/*.class
        '';
        installPhase = ''
          install -Dm644 classes.dex $out/classes.dex
        '';
      };

      build = pkgs.writeShellApplication {
        name = "remote-app-build";
        runtimeInputs = [
          pkgs.python3
          pkgs.jdk21_headless
        ];
        text = ''
          export ANDROID_JAR=${androidJar}
          export LAUNCHER_DEX=${launcher-dex}/classes.dex
          export PATH=${buildTools}:$PATH
          exec python3 -I ${./build.py} "$@"
        '';
      };
    in
    {
      packages.${system} = {
        inherit launcher-dex build;
        default = build;
      };
      apps.${system}.default = {
        type = "app";
        program = "${build}/bin/remote-app-build";
      };
      formatter.${system} = pkgs.nixfmt;
    };
}
