# Lets the tmux-harness web UI on fnuc (hosts/fnuc/tmux-harness-web.nix) show
# this host's conversations and terminals. Its key is for the main user only,
# and only from the mesh; it needs a terminal and the forwarding of the
# daemon's socket.
{
  mainUser.extraAuthorizedKeys = [
    ''from="100.64.0.0/10,fd00::/8",restrict,pty,port-forwarding ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOm0F1fggVyElNeWbDo9FFDMX9RLP+NWcOB/AIwRHuti tmux-harness-web@fnuc''
  ];
}
