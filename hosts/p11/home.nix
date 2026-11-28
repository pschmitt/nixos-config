{
  # The first session of an app start attaches to tmux on fnuc; later sessions
  # are plain shells. p11 only: zf10 starts with a plain shell.
  nixpp.settings.sessions.startup-command = "ssh::tmux f";
}
