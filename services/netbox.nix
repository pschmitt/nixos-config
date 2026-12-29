{
  config,
  pkgs,
  ...
}:
let
  netboxHost = "netbox.${config.domains.main}";
  netboxBind = "127.0.0.1:8001";
  netboxPort = 8001;
  assetLinks = pkgs.writeText "netbox-assetlinks.json" (
    builtins.toJSON [
      {
        relation = [ "delegate_permission/common.handle_all_urls" ];
        target = {
          namespace = "android_app";
          package_name = "dev.pschmitt.nyetbox";
          sha256_cert_fingerprints = [
            "78:60:64:2E:A3:B6:85:0D:97:CF:5C:F1:05:31:80:8A:2E:FA:5F:1A:68:97:51:77:03:25:B3:73:2F:AB:96:32"
          ];
        };
      }
      {
        relation = [ "delegate_permission/common.handle_all_urls" ];
        target = {
          namespace = "android_app";
          package_name = "dev.pschmitt.nyetbox.debug";
          sha256_cert_fingerprints = [
            "8D:EA:37:C7:65:BA:92:33:F1:A4:F9:72:51:AC:BD:81:A7:B2:E7:FC:B2:32:19:30:6B:68:EA:65:3A:14:89:37"
            "78:60:64:2E:A3:B6:85:0D:97:CF:5C:F1:05:31:80:8A:2E:FA:5F:1A:68:97:51:77:03:25:B3:73:2F:AB:96:32"
          ];
        };
      }
    ]
  );
in
{
  sops.secrets = {
    "netbox/secretKey" = config.sops.mkHostSecret {
      owner = "netbox";
      group = "netbox";
      mode = "0400";
      restartUnits = [ "netbox.service" ];
    };
    # Shared with the Kanidm client (services/kanidm).
    "netbox/oidc-client-secret" = config.sops.mkHostSecret {
      owner = "netbox";
      group = "netbox";
      mode = "0400";
      restartUnits = [ "netbox.service" ];
    };
    "netbox/apiTokenPeppers" = config.sops.mkHostSecret {
      owner = "netbox";
      group = "netbox";
      mode = "0400";
      restartUnits = [ "netbox.service" ];
    };
  };

  services = {
    netbox = {
      enable = true;
      package = pkgs.master.netbox_4_7;
      bind = netboxBind;
      dataDir = "/mnt/data/srv/netbox";
      secretKeyFile = config.sops.secrets."netbox/secretKey".path;
      apiTokenPepperFiles."1" = config.sops.secrets."netbox/apiTokenPeppers".path;
      plugins =
        _ps: with pkgs.master.netbox_4_7.plugins; [
          netbox-custom-objects
          netbox-documents
          netbox-interface-synchronization
          netbox-qrcode
          netbox-topology-views
        ];
      settings = {
        ALLOWED_HOSTS = [
          netboxHost
          "127.0.0.1"
        ];
        # Sign-in through Kanidm (python-social-auth, OIDC). Local accounts keep
        # working. An existing user is linked by email; the Kanidm group
        # netbox-users gates access (scope map), "admins" makes a superuser.
        REMOTE_AUTH_ENABLED = true;
        REMOTE_AUTH_BACKEND = "social_core.backends.open_id_connect.OpenIdConnectAuth";
        SOCIAL_AUTH_OIDC_OIDC_ENDPOINT = "${config.services.kanidm.server.settings.origin}/oauth2/openid/netbox";
        SOCIAL_AUTH_OIDC_KEY = "netbox";
        SOCIAL_AUTH_OIDC_SCOPE = [
          "openid"
          "profile"
          "email"
          "groups_name"
        ];
        SOCIAL_AUTH_REDIRECT_IS_HTTPS = true;
        SOCIAL_AUTH_PIPELINE = [
          "social_core.pipeline.social_auth.social_details"
          "social_core.pipeline.social_auth.social_uid"
          "social_core.pipeline.social_auth.auth_allowed"
          "social_core.pipeline.social_auth.social_user"
          "social_core.pipeline.social_auth.associate_by_email"
          "social_core.pipeline.user.get_username"
          "social_core.pipeline.user.create_user"
          "social_core.pipeline.social_auth.associate_user"
          "social_core.pipeline.social_auth.load_extra_data"
          "social_core.pipeline.user.user_details"
          "netbox.configuration.kanidm_roles"
        ];
        PLUGINS = [
          "netbox_custom_objects"
          "netbox_documents"
          "netbox_interface_synchronization"
          "netbox_qrcode"
          "netbox_topology_views"
        ];
      };
      extraConfig = ''
        with open('${config.sops.secrets."netbox/oidc-client-secret".path}') as f:
            SOCIAL_AUTH_OIDC_SECRET = f.read().strip()


        def kanidm_roles(response, user=None, **kwargs):
            # Superuser follows the Kanidm "admins" group on every login.
            if user is None:
                return
            is_admin = 'admins' in (response.get('groups') or [])
            if user.is_superuser != is_admin:
                user.is_superuser = is_admin
                user.save()


        PLUGINS_CONFIG = {
            'netbox_custom_objects': {},
            'netbox_documents': {
                'documents_location': 'right',
                'allowed_doc_types': {
                    '__all__': [
                        'manual',
                        'purchaseorder',
                        'floorplan',
                        'supportcontract',
                        'other',
                    ],
                },
            },
            'netbox_interface_synchronization': {},
            'netbox_qrcode': {
                'device': {
                    'label_height': '12mm',
                    'label_qr_width': '10mm',
                    'label_qr_height': '10mm',
                    'label_qr_text_distance': '0.5mm',
                    'label_edge_top': '0.5mm',
                    'label_edge_bottom': '0.5mm',
                    'label_edge_left': '1mm',
                    'label_edge_right': '0.5mm',
                    'font_size': '2mm',
                    'text_fields': ['name', 'asset_tag', 'serial'],
                },
            },
        }
      '';
    };

    nginx.virtualHosts."${netboxHost}" = {
      enableACME = true;
      forceSSL = true;
      locations = {
        "= /.well-known/assetlinks.json" = {
          alias = assetLinks;
          extraConfig = ''
            default_type application/json;
          '';
        };
        "/static/" = {
          alias = "${config.services.netbox.dataDir}/static/";
        };
        # NetBox serves uploads with "sandbox; default-src 'none'", which strips
        # the inlined CSS and images from SingleFile page snapshots. Allow only
        # what is embedded in the file; scripts and remote content stay blocked.
        "~* ^/media/.+\\.html?$" = {
          proxyPass = "http://${netboxBind}";
          recommendedProxySettings = true;
          extraConfig = ''
            proxy_hide_header Content-Security-Policy;
            add_header Content-Security-Policy "sandbox; default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:" always;
          '';
        };
        "/" = {
          proxyPass = "http://${netboxBind}";
          proxyWebsockets = true;
          recommendedProxySettings = true;
        };
      };
    };

    monit.checks = {
      netbox = {
        type = "host";
        address = "127.0.0.1";
        group = "services";
        restartProgram = "${pkgs.systemd}/bin/systemctl restart netbox.service netbox-rq.service";
        conditions = ''
          if failed
            port ${toString netboxPort}
            protocol http
            request "/"
            with hostheader "${netboxHost}"
            with timeout 15 seconds
            for 3 cycles
          then restart
          if 3 restarts within 15 cycles then alert
        '';
      };
    };
  };

  # NetBox's upstream module hardcodes StateDirectory = "netbox", which only
  # grants ProtectSystem=strict write access to /var/lib/netbox. Since dataDir
  # here is a custom path, it must be added explicitly or the service
  # crash-loops trying to write static/media/reports files.
  systemd.services = {
    netbox.serviceConfig.ReadWritePaths = [ config.services.netbox.dataDir ];
    netbox-rq.serviceConfig.ReadWritePaths = [ config.services.netbox.dataDir ];
    netbox-housekeeping.serviceConfig.ReadWritePaths = [ config.services.netbox.dataDir ];
  };

  users.users.nginx.extraGroups = [ "netbox" ];

  # Fix permissions after UID changes (e.g., after reinstall)
  systemd.tmpfiles.rules = [
    "d ${config.services.netbox.dataDir} 0750 netbox netbox - -"
    "Z ${config.services.netbox.dataDir} 0750 netbox netbox - -"
  ];
}
