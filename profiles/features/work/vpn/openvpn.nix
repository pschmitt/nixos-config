{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.services.wiit-vpn;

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

    # Pushed routes go into a table of our own (see routeTable below)
    script-security 2
    route-noexec
    setenv WIIT_VPN_ROUTE_TABLE ${toString cfg.routeTable}
    route-up ${lib.getExe wiitRouteUp}
  '';

  wiitRouteUp = pkgs.writeShellApplication {
    name = "wiit-vpn-route-up";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.iproute2
    ];
    text = builtins.readFile ./scripts/wiit-vpn-route-up.sh;
  };

  # One policy rule per address family, sending everything to the VPN's
  # table at rulePriority; ip rule has no replace, so delete first.
  # Before it, at a lower priority, one rule per bypass prefix sends that
  # prefix to the main table.
  familyOf = prefix: if lib.hasInfix ":" prefix then "-6" else "-4";
  ipRules =
    action:
    lib.concatStringsSep "\n" (
      map (
        prefix:
        "${pkgs.iproute2}/bin/ip ${familyOf prefix} rule ${action} to ${prefix} lookup main priority ${
          toString (cfg.rulePriority - 1)
        }"
      ) cfg.bypassPrefixes
      ++
        map
          (
            family:
            "${pkgs.iproute2}/bin/ip ${family} rule ${action} lookup ${toString cfg.routeTable} priority ${toString cfg.rulePriority}"
          )
          [
            "-4"
            "-6"
          ]
    );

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

  options.services.wiit-vpn = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Whether to provision the WIIT work VPN (OpenVPN unit `openvpn-wiit`,
        started by hand unless a host enables autoStart). Hosts that do not need
        it (laptops, since rofl-wiit-01 keeps it always on) turn it off.
      '';
    };

    routeTable = lib.mkOption {
      type = lib.types.ints.between 1 4294967295;
      default = 7300;
      description = ''
        Routing table the routes pushed by the VPN are installed into, instead
        of the main table. The VPN pushes broad private ranges (10.0.0.0/8,
        172.16.0.0/12, 192.168.0.0/16); in the main table they shadow the
        more specific routes of NetBird and Tailscale, whose policy rules
        consult the main table before their own.
      '';
    };

    rulePriority = lib.mkOption {
      type = lib.types.ints.between 1 32765;
      default = 5300;
      description = ''
        Priority of the policy rule that looks up {option}`routeTable`. The
        default sits after NetBird (110) and Tailscale (5270) and before the
        main table (32766): overlay routes win over the VPN's.
      '';
    };

    bypassPrefixes = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "2001:db8:1::/64" ];
      description = ''
        Prefixes that never go through the VPN, even when a pushed route
        covers them: they are looked up in the main table just before
        {option}`routeTable`. For a host whose own network, or that of its
        neighbours, lies inside a range the VPN pushes.
      '';
    };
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

    # Pulled in by openvpn-wiit; stays up when the VPN restarts.
    systemd.services.wiit-vpn-route-rules = {
      description = "Policy rules for the WIIT VPN routing table";
      before = [ "openvpn-wiit.service" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        { ${ipRules "del"}; } 2>/dev/null || true
        ${ipRules "add"}
      '';
      preStop = "{ ${ipRules "del"}; } || true";
    };

    systemd.services.openvpn-wiit = {
      wants = [ "wiit-vpn-route-rules.service" ];
      after = [ "wiit-vpn-route-rules.service" ];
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
