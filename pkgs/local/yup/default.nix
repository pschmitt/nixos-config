{
  coreutils,
  git,
  jq,
  gnused,
  hostname,
  nh,
  nix,
  openssh,
  rsync,
  writeShellApplication,
}:

writeShellApplication {
  name = "yup";
  runtimeInputs = [
    coreutils
    git
    jq
    gnused
    hostname
    nh
    nix
    openssh
    rsync
  ];
  text = builtins.readFile ../../../scripts/yup.sh;
}
