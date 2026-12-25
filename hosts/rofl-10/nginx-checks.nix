{
  # nixpkgs checks nginx configs with Gixy-Next since 2026-12-21. These rules
  # flag older sites of this host that set their own headers or use fixed
  # upstream names on purpose (Home Assistant, Kanidm, blobs, the browser-daemon
  # hops). The `return` findings are plain redirects. Drop a rule once its
  # findings are fixed; the other hosts pass without these skips.
  services.nginx.checkConfig.skips = [
    # NixOS defaults, which this definition replaces.
    "default_server_flag"
    "proxy_buffering_off"
    "ssl_ecdh_curve"
    "try_files_is_evil_too"

    "if_is_evil"
    "proxy_set_header_redefinition"
    "resolver_external"
    "return_bypasses_allow_deny"
    "stale_dns_cache"
  ];
}
