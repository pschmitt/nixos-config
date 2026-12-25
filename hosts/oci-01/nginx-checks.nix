{
  # nixpkgs checks nginx configs with Gixy-Next since 2026-12-21. These rules
  # flag the public sites this host shares with rofl-10 (services/http,
  # services/kanidm), which set their own headers and use fixed mesh upstreams.
  # Drop a rule once its findings are fixed.
  services.nginx.checkConfig.skips = [
    # NixOS defaults, which this definition replaces.
    "default_server_flag"
    "proxy_buffering_off"
    "ssl_ecdh_curve"
    "try_files_is_evil_too"

    "proxy_set_header_redefinition"
    "resolver_external"
    "stale_dns_cache"
  ];
}
