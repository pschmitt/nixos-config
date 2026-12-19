{
  config,
  lib,
  pkgs,
  ...
}:
{
  # See also:
  # https://github.com/nix-community/srvos/blob/main/nixos/roles/nix-remote-builder.nix
  users.users.nix-remote-builder = {
    isSystemUser = true;
    description = "User for remote builds (see services/nix-distributed-build.nix)";
    group = "nix-remote-builder";
    shell = pkgs.bash;
    # TODO Do we need this?
    # extraGroups = [ "wheel" ];
    openssh.authorizedKeys.keys = config.mainUser.authorizedKeys ++ [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIICyWHQNmz85w1IPJIzmK6DFg2T0XOOazVjeymiaCb98 nix-remote-builder@nixos-config"
      # Post-quantum replacement (ssh/nix-remote-builder/mldsa44-ed25519/privkey).
      # The ed25519 key above goes once every client uses this one.
      "ssh-mldsa44-ed25519 AAAAE3NzaC1tbGRzYTQ0LWVkMjU1MTkAAAVAqdKITO9mJXpbALfJMBhFJ9+74+EdAqS+oxW9Z1klBpf0S+vmJoagtaPMjZ3eDd7LhQNwNZpTrYD1m/FTjXWFKTaPicmvVssgNwuqjt27hTcwax2rIADjKGofVVoV7kc2c9Ozp2BUTuJyTIMBjTGD9F42ChQVWYJTFvV/JjMW5DeUmO7kTiUPnbHRN7Ke20tnr+KnIFbhpK55rEAUozFAqDFi5yJZfw+NNf753jSQSuLCsCPNzOO1gAHkLkZXxWDTy8/1PPCKdKjj7rIP+/NACGwEPhjnUaRz9CmSDweD7ZMhhedwWJUPDZ8upeFldmiZLVz7AMALsvJzUMEBTN2eg2Xo14d0Hg4LQTTJwfTQ/IZzJtoLz1OVMb/ABN/ZhIjka1REv3FZa9YYNmpm5d3WfMYJhPxeTbg8HVqfLvf8s+EuiXixGF8a2v06J3L8hROp35B16n7tBYz76vFiQcQ7NOMtELsgDSRVnGqJq8nLhDIFrI76Qo7A0A79be0z+okEvu+v2jrDJJRzCmSJG+W9rZlmneP/EzrEsalF47luO4SD6fhtbASZdxuE9yXYUY39Zfp+geemlLbl56Wb/rivmyn+6rNm0P4i5UHVyo9sPQsR08BcnjM1US5JsOuaZR2jrsd6nGwSwmRbwX/y7WN6KK0Tzckzu+Ldi42zHfQckfuKC7BNW0KhCwNs7Hd3g3bvEDG/IjPLxBzysiEHirNScacDXZgtTXgwRbz0Ff0VCVhy96SGCupiKbsCyL4DtP1IMut16/bAWnJQL09LfF7fCtXnVt4iziMAzwtmI7TTPl9YdBWkKZar3iuW2ZanNmc4K0is6A8qRQDtI/7tNmgiF70EFihLjCHGEpvk8w8RJYoQXCUFFs3DoTVuQG2v2PzHvZQYClDbg158MGpuwiYfO7GpxQJjMAdEVuZe968OLAerQ55Rr5qW3L0zPmFJj+EyIEfIZMANrY68i/Uh8GxQDx244CXIMVtRKz5Sc0BF7s8Hak3CboMIEIEBI8xfZuUXCCcrhrBNYcVQ4eFr8BV+sjunIttGLsFJ4VSP+8wqP/4mR+NBmLwxQfnaLaXCxe8Cb0R+64/cDgqZWlSnOX9jiBIzhN3ZSx5Sc/gphUOTTBBwAUeGh8uS9MqAbAK/zC5pqS6/CdLAwGVlUwBeeWOjAIoXPuQLQ6ZJPk0VhC/BnFo2B88/00sDfZXQUn/6IZsMsA35ZwbEOHrCJ1ZmvtlHncG5eqOR9K8VMI3J2HmORTKe6w2x+5H0PXYHJJkcKWMbD0biELAGdG2t43ethDQkDWl5BtVhyF8JpGQuqsgxMLBjJNSlonY8JCyZwhQSjLqRuhAHY05D3hfkVljW28mDpPGHqpX1tr8riHD2Qmk+P6CjpSty1puwFKpm12tb/zEkrIqdPzCkRne8zhG98udQu16008Ea9uUrVn87IC5CD2g2ERPlKfAIzqQNjY06gMS7YxVpDrMKUrD7Qoit4j5iAEIdiln563UZECMWVYwKUmUXvpRCVljNO/4TepId0YLlHI3oxMqGhonI4JHTXgaMaUUtS7c82juiCKwUJLfp5nKrQlgusJ210NCYsmeUJANpfQDIPZH33hR07EwaSOYMBFZPt5HBTvX0/cykJlqmR26J7cpRphFxj5MNxOvyq6lOM+BxOGflhYzSTto94qdKEvEBkHXNAGZezk0qPulCyBlIeCh9SfRdd04Lo4lVcp/ShVaRDvsHX6MI6OVm0vPsY0uCcA6313N9Vpbpm3jbSsRT9fBNZAyRuUKTlUmy+seu nix-remote-builder-pq@nixos-config"
      # Hermes (see services/hermes.nix). Grants Hermes' key login as a Nix
      # trusted-user here, not just the unprivileged hermes account.
      config.services.hermes.sshPublicKey
    ];
  };

  users.groups.nix-remote-builder = { };
  nix.settings.trusted-users = lib.mkAfter [ "nix-remote-builder" ];
}
