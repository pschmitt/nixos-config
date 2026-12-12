{ lib, ... }:
{
  options.services.sso = {
    extraAuthenticatedDomains = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = ''
        Domains that must be authenticated even for clients on the trusted
        mesh and local networks (no kanidmMeshBypass by default), for apps with
        no login of their own that trust the reverse proxy for auth (e.g.
        AUTHENTICATIONMETHOD=External or X-Auth-User-style proxy auth) and for
        sensitive control-plane applications. Without this, the mesh bypass
        would leave them reachable unauthenticated from anywhere on the mesh.
        Populated by same-host modules (e.g. a private flake input's per-host
        file): each host builds as an independent NixOS system, so an option
        set on another host never reaches this one.
      '';
    };
  };
}
