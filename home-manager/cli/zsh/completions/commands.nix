# Completions of the public local functions (files/functions, files/plugins).
# One entry per command; aliases complete as what they expand to and need
# none. See ./README.md.
{ pkgs, ... }:
let
  nlogSshFixture = pkgs.runCommand "nlog-ssh-fixture" { } ''
    mkdir -p "$out/config.d"
    cat > "$out/config" <<'EOF'
    Include config.d/*
    Host *
      User testuser
    EOF
    cat > "$out/config.d/gk4" <<'EOF'
    Host gk4 k
      Hostname gk4.example.invalid
    EOF
  '';
in
{
  programs.zsh.localConfig = {
    completions = {
      # journald
      "journalctl::last-run".as = "systemctl cat";
      "journalctl::since-unit-active".as = "systemctl cat";

      # nmap
      wnmap.as = "nmap";

      # ps
      "ps::attach-to-pid".as = "kill";
      "ps::parent".as = "kill";
      "ps::parent-is".as = "kill";
      "ps::restart-app".using = "_precommand";
      "pstree::find".as = "kill";

      # commands that take a command line
      cmdiff.using = "_precommand";
      "fzf::vim".using = "_precommand";
      zdbg.using = "_precommand";

      # users
      "group::delete".using = "_groups";
      "group::member".using = "_groups";
      "setfactl::grant".as = "chown";
      "user::delete".using = "_users";

      # wireshark
      "wireshark::remote".using = "_hosts";

      # systemd (the scu-* aliases expand to sc-* --user)
      sc-cat-execstart.as = "systemctl cat";
      sc-cat-field.as = "systemctl cat";
      sc-devel.as = "systemctl status";
      sc-unit-path.as = "systemctl cat";
      sc-vim.as = "systemctl edit";
      "systemctl::unit-exists".as = "systemctl status";
      "systemctl::unit-property".as = "systemctl status";
      "systemctl::wait-for-new-invocation".as = "systemctl status";
      "systemctl::wait-for-unit-settle".as = "systemctl status";
      # created in a loop by plugins/local/systemd.zsh
      sc-restart-with-logs = {
        as = "systemctl restart";
        external = true;
      };
      sc-start-with-logs = {
        as = "systemctl start";
        external = true;
      };
      scu-restart-with-logs = {
        as = "systemctl --user restart";
        external = true;
      };
      scu-start-with-logs = {
        as = "systemctl --user start";
        external = true;
      };
    };

    # Arguments nothing can offer values for (remote images, stream URLs, ...)
    noCompletion = [
      "container::image-expand"
      "container::list-architectures"
      "container::list-tags"
      "ffmpeg::stream-to-webcam"
      "fzf::interactive-cmd"
      "pw::unlink"
    ];

    # Run at build time (./test-completions.zsh): line as typed -> candidates
    completionTests = {
      # hand-written (functions/_cgroup-run): options, no -vi-* functions
      "cgroup-run -" = {
        expect = [
          "--cpu"
          "--slay"
        ];
        reject = [ "-vi-cmd-mode" ];
      };
      # hand-written (functions/_nlog): options, SSH config aliases (via Include) and user@host
      "nlog -".expect = [
        "-h"
        "--help"
        "-H"
        "--host"
      ];
      "nlog ".expect = [
        "k"
        "gk4"
      ];
      "nlog root@".expect = [ "k" ];
      "nlog -H ".expect = [ "k" ];
      "nlog --host=".expect = [ "k" ];
      # as: complete like `kill`
      "ps::parent -".expect = [ "-HUP" ];
      # using: _precommand, then the command's own completion
      "zdbg ".expect = [ "ls" ];
      "zdbg ls -".expect = [ "-l" ];
      "group::member ".expect = [ "root" ];
    };

    completionTestEnv.NLOG_SSH_CONFIG = "${nlogSshFixture}/config";
  };
}
