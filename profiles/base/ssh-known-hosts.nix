{ domains, inputs }:
let
  tailnet =
    if domains.tailnet or null != null then
      domains.tailnet
    else
      (inputs.nixos-config-private.lib.network or { }).tailnet or null;

  readHostKeys =
    name:
    let
      p = inputs.nixos-config-private.outPath + "/data/${name}";
    in
    if builtins.pathExists p then builtins.fromJSON (builtins.readFile p) else { };

  # Helper to build hostnames across all known suffixes
  mkHostnames =
    host:
    [
      host
      "${host}.lan"
      "${host}.${domains.main}"
      "${host}.vpn.${domains.main}"
      "${host}.${domains.netbird}"
      "${host}.${domains.tailscale}"
    ]
    ++ (if tailnet != null then [ "${host}.${tailnet}" ] else [ ])
    ++ [ "${host}.netbird.cloud" ];

  # NOTE data/ssh-hosts.generated.json is generated using
  # nixos-config-private/secrets/ssh-gen-known-hosts.sh.
  generatedHostKeys = readHostKeys "ssh-hosts.generated.json";

  # Hosts whose keys are not in SOPS (Home Assistant's SSH add-on), kept by hand.
  staticHostKeys = readHostKeys "ssh-hosts.static.json";

  # Default map of hosts to their pubkeys
  defaultHostKeys = {
    turris = {
      ed25519 = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPjswu65NVxB2Hqv8gEora8i9c67+vsYg/a1z2DKM+qW";
      rsa = "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABAQCqxSS3jiyz7lQSDIYLECoCjwxAGNlLjfxH8a4UE1ZQkuZDhNQYWKOET62rZ+CGEzGMcdAkgkvI/M046hhIOOSgyJb6ygx5FkMf46jzaz3JkFhAhIVeA6Rgbqf08mpk2jShSRaqDKugDZciuE3vEGdCGARMz3Kdo1kVavmOTUR+sl//DrWavvTEIsXMCaQ7o0CKL4RpdOKl8lHG2U1iPrytC5TPA34iECtQEbvXBG8gamcqi8kSurBRFWGK/LW9giu3zPGzNB8WBiaQ8MyR9gGBELKSgy5U4qjpeH6UMpRPgGXLUsnoa3fvO1BD0ftagk7/OdWWmoqZQaxAf+gSiJRD";
    };
    fnuc = {
      ed25519 = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMUasZ5NmpBE1LDa/sdD4F9dhlB4DpCUY0g2kQpSCmfo";
      rsa = "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQCxPqTGClmwptv+dPHd0NBFmpp4WjVP8/D1r3rFu6d/JDQ6/hk5PWqu+dGrNLh5FLamNXRK5LWG2LDftCGC2lAcTWzFqIt9PDT019vj/idpBpZd/PQOwnQ03YED1IsPH+KVHjp9PG/VkNL1m2FdHciCvz9bh/U5DFvAiCzhCGgNB2JdGvEL3gi9TXTQx95vMNCc0bvEF1KNZV+VGhxIwdTT2Y/CKtcjkZUc+ERa/jhZ3mmdMSvubvMyKfrpQ3GO9PNEb1To0OybjcgmbpuJpXbAAtnyJIxurSm+Mwx1KAxVtoi/40Fp2MDuLjN2R96iqRpLjihwxaBZN/J3Slc4BIkWYB6EhI6vPTHS5ZaanrnmFQw/HzQnNKegZMr8oilj1iw+IpTC78mIvGQXQdHfxPWAbTebTgeYTDOFLZWA0LUfqLHX6Z72o4thm1UBSYa3Hs+IOsBSVNuwMBpvdxcGzJoTN7WFj4XLtxqIIc3Epe4yuyZCwgwLHAqvBJZkYmVPYb8=";
    };
  };

  # Merge generated keys (if any) over defaults
  hostKeys = defaultHostKeys // staticHostKeys // generatedHostKeys;

  # Turn a host + keys into knownHosts entries for available key types
  # Hosts with a non-default sshd port (keys.port) are only matched under the
  # bracketed "[name]:port" form; keys.aliases are extra short names and
  # keys.extraNames complete names or addresses, taken as they are.
  mkKnownHostEntries =
    host: keys:
    let
      names =
        builtins.concatMap mkHostnames ([ host ] ++ (keys.aliases or [ ])) ++ (keys.extraNames or [ ]);
      hostNames = if keys ? port then builtins.map (n: "[${n}]:${toString keys.port}") names else names;
      types = builtins.filter (t: builtins.hasAttr t keys) [
        "ed25519"
        "rsa"
        # Hybrid post-quantum host key (OpenSSH >= 10.6)
        "mldsa44-ed25519"
      ];
      mk = typ: {
        name = "${host}-${typ}";
        value = {
          inherit hostNames;
          publicKey = keys.${typ};
        };
      };
    in
    builtins.map mk types;

  # Flatten all host entries to a single list and build attrset
  generatedHosts = builtins.listToAttrs (
    builtins.concatLists (
      builtins.map (h: mkKnownHostEntries h hostKeys.${h}) (builtins.attrNames hostKeys)
    )
  );
in
# https://github.com/nix-community/srvos/blob/main/nixos/common/well-known-hosts.nix
# Avoid TOFU MITM with known forges.
{
  "github.com".hostNames = [
    "github.com"
    "[ssh.github.com]:443"
  ];
  "github.com".publicKey =
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl";

  "gitlab.com".hostNames = [ "gitlab.com" ];
  "gitlab.com".publicKey =
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAfuCHKVTjquxvt6CM6tdG4SLp1Btn/nOeHHE5UOzRdf";

  "git.sr.ht".hostNames = [ "git.sr.ht" ];
  "git.sr.ht".publicKey =
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMZvRd4EtM7R+IHVMWmDkVU3VLQTSwQDSAvW0t2Tkj60";
}
// generatedHosts
