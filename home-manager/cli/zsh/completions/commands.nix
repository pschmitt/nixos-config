# Completions of the public local functions (files/functions, files/plugins).
# One entry per command; aliases complete as what they expand to and need
# none. See ./README.md.
{
  programs.zsh.localConfig.completions = {
    # journald
    "journalctl::last-run".as = "systemctl cat";
    "journalctl::since-unit-active".as = "systemctl cat";

    # nmap
    wnmap.as = "nmap";

    # ps
    "ps::parent".as = "kill";
    "pstree::find".as = "kill";

    # systemd (the scu-* aliases expand to sc-* --user)
    sc-cat-execstart.as = "systemctl cat";
    sc-cat-field.as = "systemctl cat";
    sc-devel.as = "systemctl status";
    sc-restart-with-logs.as = "systemctl restart";
    sc-start-with-logs.as = "systemctl start";
    sc-unit-path.as = "systemctl cat";
    sc-vim.as = "systemctl edit";
    scu-restart-with-logs.as = "systemctl --user restart";
    scu-start-with-logs.as = "systemctl --user start";
  };
}
