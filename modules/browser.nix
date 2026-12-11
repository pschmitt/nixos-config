{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  rbwBrowserPackages = inputs.rbw.packages.${pkgs.stdenv.hostPlatform.system};
  rbwNativeHost = rbwBrowserPackages.browser-native-host;
  rbwFirefoxAddon = rbwBrowserPackages.firefox-addon;
  rbwChromiumAddon = rbwBrowserPackages.chromium-addon;
  nodePackages = inputs.browser-daemon.packages.${pkgs.stdenv.hostPlatform.system};
in
{
  options.dotfiles.desktop.browser = {
    enable = lib.mkEnableOption "shared browser stack";

    node = {
      enable = lib.mkEnableOption "temporary selected-tab browser nodes and the Firefox control companion";
      allowlistMode = lib.mkOption {
        type = lib.types.enum [
          "auto"
          "custom"
        ];
        default = "custom";
        description = "Whether daemon origins are discovered from a configured daemon or entered explicitly.";
      };
      discoveryOrigin = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Trusted daemon origin that supplies the automatic daemon origin list.";
      };
      signals = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Send the paired daemon (and so Home Assistant) small facts derived
          from all tabs: a tab playing sound, a meeting open, signalRules
          matches. Not the tabs themselves.
        '';
      };
      signalRules = lib.mkOption {
        type = lib.types.listOf (
          lib.types.submodule {
            options = {
              name = lib.mkOption {
                type = lib.types.strMatching "[a-z][a-z0-9_]{0,31}";
                description = "The signal's name (its Home Assistant entity).";
              };
              url = lib.mkOption {
                type = lib.types.nullOr lib.types.str;
                default = null;
                description = "Regex a tab's URL must match (case-insensitive).";
              };
              title = lib.mkOption {
                type = lib.types.nullOr lib.types.str;
                default = null;
                description = "Regex a tab's title must match (case-insensitive).";
              };
              match = lib.mkOption {
                type = lib.types.nullOr lib.types.str;
                default = null;
                description = "Regex the title or the URL must match (case-insensitive).";
              };
            };
          }
        );
        default = [ ];
        description = "Own signals: on while a tab matches; only the name and a count leave the browser.";
      };
    };

    systemPackages = lib.mkOption {
      type = lib.types.listOf lib.types.package;
      # Firefox comes from programs.firefox, wrapped with the policies.
      default = with pkgs; [ chromium ];
      description = "System-wide browser packages to install.";
    };

    userPackages = lib.mkOption {
      type = lib.types.listOf lib.types.package;
      default = [
        pkgs.tor-browser
        inputs.zen-browser.packages.${pkgs.stdenv.hostPlatform.system}.default
      ];
      description = "User-level browser packages to install via Home Manager.";
    };

    firefox = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Whether to enable Firefox.";
      };

      policies = lib.mkOption {
        inherit (pkgs.formats.json { }) type;
        default =
          lib.recursiveUpdate
            {
              ExtensionSettings."rbw-browser@pschmitt.dev" = {
                installation_mode = "normal_installed";
                # A new store path triggers Firefox's managed update mechanism.
                # Profile symlinks keep Nix's fixed mtime and can retain stale metadata.
                install_url = "file://${rbwFirefoxAddon}/rbw-browser@pschmitt.dev.xpi";
                updates_disabled = true;
                default_area = "navbar";
              };
            }
            (
              lib.optionalAttrs config.dotfiles.desktop.browser.node.enable {
                ExtensionSettings."browser-daemon-node@pschmitt.dev" = {
                  # Keep the managed node installed and its declared permissions enforced.
                  installation_mode = "force_installed";
                  install_url = "file://${nodePackages.firefox-addon}/browser-daemon-node@pschmitt.dev.xpi";
                  updates_disabled = true;
                  default_area = "navbar";
                };
              }
            );
        description = "Firefox enterprise policies shared by system and user wrappers.";
      };

      nativeMessagingHosts = lib.mkOption {
        type = lib.types.listOf lib.types.package;
        default =
          with pkgs;
          [
            rbwNativeHost
            fx-cast-bridge
            native-client
            tridactyl-native
          ]
          ++ lib.optional config.dotfiles.desktop.browser.node.enable nodePackages.browser-native-host;
        description = "Firefox native messaging host packages.";
      };

      extensions = lib.mkOption {
        type = lib.types.listOf lib.types.package;
        default = with pkgs.firefox-addons; [
          auto-tab-discard
          bitwarden
          consent-o-matic
          don-t-fuck-with-paste
          dont-unload-pinned-tabs
          external-application
          firefox-translations
          foxyproxy-standard
          french-dictionary
          fx_cast
          languagetool
          linkding-extension
          linkding-injector
          multi-account-containers
          refined-github
          re-enable-right-click
          single-file
          sponsorblock
          ublock-origin
          video-downloadhelper
          vimium-c
        ];
        description = "Firefox extension packages for the default profile.";
      };

      settings = lib.mkOption {
        type = lib.types.attrs;
        default = {
          "toolkit.legacyUserProfileCustomizations.stylesheets" = true;
          "privacy.webrtc.legacyGlobalIndicator" = false;
          "privacy.webrtc.hideGlobalIndicator" = true;
          "browser.fixup.domainsuffixwhitelist.lan" = true;
          "browser.ml.chat.page" = false;
          # Firefox 161's default list minus accounts.firefox.com, so the rbw
          # extension can answer its passkey prompts (no extension runs on a
          # restricted domain). Recheck the default after Firefox upgrades.
          "extensions.webextensions.restrictedDomains" = lib.concatStringsSep "," [
            "accounts-static.cdn.mozilla.net"
            "addons.cdn.mozilla.net"
            "addons.mozilla.org"
            "api.accounts.firefox.com"
            "content.cdn.mozilla.net"
            "discovery.addons.mozilla.org"
            "oauth.accounts.firefox.com"
            "profile.accounts.firefox.com"
            "support.mozilla.org"
            "sync.services.mozilla.com"
          ];
        };
        description = "Firefox about:config settings for the default profile.";
      };

      search = {
        default = lib.mkOption {
          type = lib.types.str;
          default = "Unduck";
          description = "Default Firefox search engine.";
        };

        engines = lib.mkOption {
          type = lib.types.attrs;
          default = {
            ddg = {
              name = "DuckDuckGo";
              url = "https://www.duckduckgo.com/?q={searchTerms}";
              hidden = false;
              definedAliases = [ "ddg" ];
            };

            perplexity = {
              name = "Perplexity";
              urls = [ { template = "https://www.perplexity.ai/?q={searchTerms}"; } ];
              icon = "https://www.perplexity.ai/favicon.ico";
              updateInterval = 24 * 60 * 60 * 1000;
              definedAliases = [ "pp" ];
            };

            nix-packages = {
              name = "Nix Packages";
              urls = [
                {
                  template = "https://search.nixos.org/packages";
                  params = [
                    {
                      name = "type";
                      value = "packages";
                    }
                    {
                      name = "channel";
                      value = "unstable";
                    }
                    {
                      name = "query";
                      value = "{searchTerms}";
                    }
                  ];
                }
              ];
              icon = "${pkgs.nixos-icons}/share/icons/hicolor/scalable/apps/nix-snowflake.svg";
              definedAliases = [ "nixp" ];
            };

            nix-options = {
              name = "Nix Options";
              urls = [
                {
                  template = "https://search.nixos.org/options";
                  params = [
                    {
                      name = "type";
                      value = "options";
                    }
                    {
                      name = "channel";
                      value = "unstable";
                    }
                    {
                      name = "query";
                      value = "{searchTerms}";
                    }
                  ];
                }
              ];
              icon = "${pkgs.nixos-icons}/share/icons/hicolor/scalable/apps/nix-snowflake.svg";
              definedAliases = [ "nixopt" ];
            };

            nixos-wiki = {
              name = "NixOS Wiki";
              urls = [ { template = "https://nixos.wiki/index.php?search={searchTerms}"; } ];
              icon = "https://nixos.wiki/favicon.png";
              updateInterval = 24 * 60 * 60 * 1000;
              definedAliases = [ "nixw" ];
            };

            nixpkgs-prs = {
              name = "Nixpkgs PRs";
              urls = [
                {
                  template = "https://github.com/NixOS/nixpkgs/pulls";
                  params = [
                    {
                      name = "q";
                      value = "in:title {searchTerms}";
                    }
                  ];
                }
              ];
              icon = "${pkgs.nixos-icons}/share/icons/hicolor/scalable/apps/nix-snowflake.svg";
              definedAliases = [ "npr" ];
            };

            archwiki = {
              name = "ArchWiki";
              urls = [
                {
                  template = "https://wiki.archlinux.org/index.php?title=Special%3ASearch&profile=default&fulltext=1&search={searchTerms}";
                }
              ];
              icon = "https://wiki.archlinux.org/favicon.ico";
              updateInterval = 24 * 60 * 60 * 1000;
              definedAliases = [ "aw" ];
            };

            searXng = {
              name = "SearxNG@brkn.lol";
              urls = [
                {
                  template = "https://search.brkn.lol/search";
                  method = "POST";
                  params = [
                    {
                      name = "q";
                      value = "{searchTerms}";
                    }
                  ];
                }
              ];
              icon = "https://search.brkn.lol/static/themes/simple/img/favicon.svg";
              updateInterval = 24 * 60 * 60 * 1000;
              definedAliases = [ "sx" ];
            };

            bing.metaData.hidden = true;
            google.metaData.alias = "g";
            wikipedia.metaData.alias = "wiki";

            github = {
              name = "GitHub";
              urls = [ { template = "https://github.com/search?q={searchTerms}"; } ];
              icon = "https://github.com/fluidicon.png";
              updateInterval = 24 * 60 * 60 * 1000;
              definedAliases = [ "gh" ];
            };

            youtube = {
              name = "YouTube";
              urls = [ { template = "https://www.youtube.com/results?search_query={searchTerms}"; } ];
              icon = "https://www.youtube.com/s/desktop/6ca9d352/img/favicon_144x144.png";
              updateInterval = 24 * 60 * 60 * 1000;
              definedAliases = [ "y" ];
            };

            amazon-de = {
              name = "Amazon.de";
              urls = [ { template = "https://www.amazon.de/s?k={searchTerms}"; } ];
              icon = "https://www.amazon.de/favicon.ico";
              updateInterval = 24 * 60 * 60 * 1000;
              definedAliases = [ "am" ];
            };

            amazon-de-orders = {
              name = "Amazon.de Orders";
              urls = [ { template = "https://www.amazon.de/your-orders/search?search={searchTerms}"; } ];
              icon = "https://www.amazon.de/favicon.ico";
              updateInterval = 24 * 60 * 60 * 1000;
              definedAliases = [ "amo" ];
            };

            gmail = {
              name = "GMail";
              urls = [ { template = "https://mail.google.com/mail/u/0/#search/{searchTerms}"; } ];
              icon = "https://www.google.com/a/cpanel/schmitt.co/images/favicon.ico";
              updateInterval = 24 * 60 * 60 * 1000;
              definedAliases = [ "gm" ];
            };

            unduck = {
              name = "Unduck";
              urls = [ { template = "https://unduck.link?q={searchTerms}"; } ];
              icon = "https://unduck.link/search.svg";
              updateInterval = 24 * 60 * 60 * 1000;
              definedAliases = [ "ud" ];
            };

            netbox = {
              name = "NetBox";
              urls = [ { template = "https://netbox.${config.domains.main}/search/?q={searchTerms}"; } ];
              icon = "https://netbox.${config.domains.main}/static/netbox_touch-icon-180.png";
              updateInterval = 24 * 60 * 60 * 1000;
              definedAliases = [ "nb" ];
            };
          };
          description = "Firefox search engine definitions.";
        };
      };
    };

    chromium = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Whether to enable Chromium.";
      };

      nativeMessagingHosts = lib.mkOption {
        type = lib.types.listOf lib.types.package;
        default = [
          rbwNativeHost
        ]
        # The node extension's local tab API host.
        ++ lib.optional config.dotfiles.desktop.browser.node.enable nodePackages.browser-native-host;
        description = "Chromium native messaging host packages.";
      };

      extensions = lib.mkOption {
        type = lib.types.listOf lib.types.attrs;
        default =
          lib.optional config.dotfiles.desktop.browser.node.enable {
            id = nodePackages.chromium-addon.extensionId;
            crxPath = "${nodePackages.chromium-addon}/browser-daemon-node.crx";
            inherit (nodePackages.chromium-addon) version;
          }
          ++ [
            {
              id = rbwChromiumAddon.extensionId;
              crxPath = "${rbwChromiumAddon}/rbw.crx";
              inherit (rbwChromiumAddon) version;
            }
            {
              id = "nngceckbapebfimnlniiiahkandclblb";
            }
            {
              id = "ddkjiahejlhfcafbddmgiahcphecmpfh";
            }
          ];
        description = "Chromium extension definitions.";
      };
    };
  };
}
