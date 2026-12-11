# The private values every TermuxPP guest shares for reaching the rworker
# controller and the signed cache, as termuxpp's `nixpp.setup` settings: the
# bootstrap's etc/nixpp/setup.conf, the guests' upgrade lease and their Nix's
# cache keys all come from them (mk-system.nix, and the termuxpp-setup-conf
# package of flake.nix). They come from nixos-config-private
# (lib.termuxppSetup), the controller's host key from its
# data/ssh-hosts.generated.json and the cache keys from cache-public-keys.nix.
{ lib, inputs }:
let
  inherit (lib) assertMsg concatStringsSep hasInfix;
  private = inputs.nixos-config-private;
  values = private.lib.termuxppSetup;
  hostKeys = builtins.fromJSON (builtins.readFile "${private.outPath}/data/ssh-hosts.generated.json");
  # Type and key only: the generated data keeps the key's comment.
  controllerHostKey = concatStringsSep " " (
    lib.take 2 (lib.splitString " " (lib.trim hostKeys.${values.controllerHost}.ed25519))
  );
in
assert assertMsg (lib.hasPrefix "ssh-ed25519 " controllerHostKey)
  "nixpp setup config: no ed25519 host key for ${values.controllerHost}";
assert assertMsg (lib.hasPrefix "s3://" values.cache.store)
  "nixpp setup config: cache.store must be an s3:// store";
assert assertMsg (hasInfix "{host}" values.cache.pinUrl)
  "nixpp setup config: cache.pinUrl must contain {host}";
{
  inherit (values) user controller;
  inherit controllerHostKey;
  email = values.email or null;
  sshInputs = values.sshInputs or [ ];
  workerProfiles = values.workerProfiles or [ ];
  dotfilesRepo = values.dotfilesRepo or null;
  cacheStore = values.cache.store;
  cachePublicKeys = import ./cache-public-keys.nix;
  cachePinUrl = values.cache.pinUrl;
}
