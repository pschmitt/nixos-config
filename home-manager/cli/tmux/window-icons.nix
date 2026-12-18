# Window icons for the status line, by pane_current_command (config/status.conf).
# The coding agents come first, from ../agents.nix; the programs follow.
let
  agents = import ../agents.nix;
  agentIcons = map (
    a:
    {
      commands = a.processes;
      inherit (a) icon;
    }
    // (if a ? agent then { inherit (a) agent; } else { })
    // (if a ? color then { inherit (a) color; } else { })
  ) agents;
in
{
  default = "";
  icons = agentIcons ++ [
    {
      commands = [
        "vim"
        "nvim"
        "vi"
        "hx"
      ];
      icon = "";
    }
    {
      commands = [ "nano" ];
      icon = "";
    }
    {
      commands = [ "emacs" ];
      icon = "";
    }
    {
      commands = [
        "code"
        "code-insiders"
        "zed"
        "subl"
      ];
      icon = "";
    }
    {
      commands = [
        "bash"
        "zsh"
        "fish"
        "sh"
        "dash"
        "nu"
      ];
      icon = "";
    }
    {
      commands = [
        "ssh"
        "scp"
        "sftp"
        "mosh"
      ];
      icon = "󰢩";
    }
    {
      commands = [
        "wezterm"
        "ghostty"
        "kitty"
        "alacritty"
      ];
      icon = "";
    }
    {
      commands = [
        "git"
        "lazygit"
        "tig"
        "gitui"
      ];
      icon = "";
    }
    {
      commands = [ "gh" ];
      icon = "";
    }
    {
      commands = [
        "node"
        "yarn"
        "pnpm"
        "vite"
        "next"
      ];
      icon = "";
    }
    {
      commands = [
        "npm"
        "npx"
      ];
      icon = "";
    }
    {
      commands = [
        "bun"
        "redis-cli"
      ];
      icon = "";
    }
    {
      commands = [ "deno" ];
      icon = "";
    }
    {
      commands = [
        "python"
        "python3"
        "pip"
        "pipenv"
        "poetry"
        "uv"
        "pytest"
        "ipython"
      ];
      icon = "";
    }
    {
      commands = [
        "ruby"
        "irb"
        "rails"
        "bundle"
      ];
      icon = "";
    }
    {
      commands = [ "go" ];
      icon = "";
    }
    {
      commands = [
        "cargo"
        "rustc"
      ];
      icon = "";
    }
    {
      commands = [
        "java"
        "gradle"
        "mvn"
      ];
      icon = "";
    }
    {
      commands = [
        "docker"
        "podman"
      ];
      icon = "";
    }
    {
      commands = [
        "kubectl"
        "k9s"
        "kubecolor"
        "helm"
      ];
      icon = "󱃾";
    }
    {
      commands = [ "terraform" ];
      icon = "";
    }
    {
      commands = [ "psql" ];
      icon = "";
    }
    {
      commands = [ "mysql" ];
      icon = "";
    }
    {
      commands = [ "mongosh" ];
      icon = "";
    }
    {
      commands = [
        "htop"
        "top"
        "btop"
        "btm"
        "glances"
      ];
      icon = "󰓅";
    }
    {
      commands = [ "tmux" ];
      icon = "";
    }
    {
      commands = [
        "ranger"
        "nnn"
        "yazi"
        "lf"
        "mc"
      ];
      icon = "";
    }
    {
      commands = [
        "fzf"
        "rg"
        "fd"
      ];
      icon = "";
    }
    {
      commands = [
        "bat"
        "man"
        "less"
      ];
      icon = "";
    }
    {
      commands = [ "curl" ];
      icon = "";
    }
    {
      commands = [ "wget" ];
      icon = "";
    }
    {
      commands = [
        "make"
        "cmake"
      ];
      icon = "";
    }
  ];
}
