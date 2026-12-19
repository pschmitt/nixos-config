{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:

let
  wiitOvpnConfig = pkgs.fetchurl {
    url = "https://vpn.wiit.one/wiit.ovpn";
    sha256 = "sha256-HsUD8scOdJZSbT1GUTMftrrEodQo34VcqqC78WaAl50=";
  };

  wiitFilteredConfig = pkgs.runCommand "wiit-filtered.ovpn" { } ''
    ${lib.getExe pkgs.gnused} -e '/^auth-user-pass$/d' -e '/^dev tun$/d' ${wiitOvpnConfig} > "$out"
  '';

  wiitAuthUserPass = "/run/secrets/openvpn-wiit";

  # Append custom config options
  wiitOvpnConfigMod = lib.removeSuffix "\n" ''
    config ${wiitFilteredConfig}

    dev ovpn-wiit
    dev-type tun
    auth-user-pass ${wiitAuthUserPass}
    setenv UV_IP4_TABLE FRA
  '';

  # WIIT: the VPN login is the local part of the work address.
  wiitUsername = lib.head (lib.splitString "@" config.mainUser.email.work);

  updateSystemdResolvedPackageCompat = pkgs.symlinkJoin {
    name = "update-systemd-resolved-with-openvpn-conf";
    paths = [ pkgs.update-systemd-resolved ];
    postBuild = ''
      mkdir -p "$out/share/doc/openvpn"
      cat > "$out/share/doc/openvpn/update-systemd-resolved.conf" <<EOF
      script-security 2
      up $out/libexec/openvpn/update-systemd-resolved
      up-restart
      down $out/libexec/openvpn/update-systemd-resolved
      down-pre
      EOF
    '';
  };
in
{
  imports = [ inputs.update-systemd-resolved.nixosModules.update-systemd-resolved ];

  options.services.wiit-vpn.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = ''
      Whether to provision the WIIT work VPN (OpenVPN unit `openvpn-wiit`,
      started by hand unless a host enables autoStart). Hosts that do not need
      it (laptops, since rofl-wiit-01 keeps it always on) turn it off.
    '';
  };

  config = lib.mkIf config.services.wiit-vpn.enable {
    environment.systemPackages = with pkgs; [ openvpn ];

    services.openvpn.servers = {
      wiit = {
        config = wiitOvpnConfigMod;
        autoStart = false;
        updateResolvConf = false;
      };
    };

    sops.secrets = {
      "openvpn/wiit/password" = { };
      "openvpn/wiit/totp" = { };
    };

    systemd.services.openvpn-wiit = {
      path = with pkgs; [
        oath-toolkit
        shadow.su
      ];

      preStart = ''
        echo "PreStart: recreate auth file"
        umask 077
        rm -vf "${wiitAuthUserPass}"

        PASSWORD_PREFIX=$(cat ${config.sops.secrets."openvpn/wiit/password".path})
        TOTP=$(oathtool --base32 --totp --digits=6 \
          @${config.sops.secrets."openvpn/wiit/totp".path})
        PASSWORD="''${PASSWORD_PREFIX}''${TOTP}"
        CREDENTIALS="${wiitUsername}\n$PASSWORD"

        echo -e "$CREDENTIALS" > "${wiitAuthUserPass}"
        chmod 400 "${wiitAuthUserPass}"
      '';

      postStart = ''
        echo "PostStart: delete auth file"
        rm -vf "${wiitAuthUserPass}"
      '';

      preStop = ''
        echo "PreStop: delete auth file"
        rm -vf "${wiitAuthUserPass}"
      '';
    };

    # nixpkgs' package lacks share/doc/openvpn/update-systemd-resolved.conf.
    programs.update-systemd-resolved.package = updateSystemdResolvedPackageCompat;

    programs.update-systemd-resolved.servers = {
      wiit = {
        includeAutomatically = true;
        settings.defaultRoute = false;
      };
    };

    # XXX Once connected to the VPN inno-cloud.de is not resolving correctly
    # dig git.wiit.one @1.1.1.1 A +short
    # networking.extraHosts = "185.32.80.217 git.wiit.one";
    networking.extraHosts = ''
      2001:4ba0:133b:39::2b0 docker-hub-proxy.prod.capp.wiit-cloud.io
      2001:4ba0:133b:39::1f6 docker-hub-proxy.prod.capp.wiit-cloud.io
    '';
  };
}
