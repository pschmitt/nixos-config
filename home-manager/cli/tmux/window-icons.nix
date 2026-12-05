# Window icons for the status line, by pane_current_command (config/status.conf)
{
  default = "";
  icons = [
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
    # Nerd Fonts codicons (3.5+): cod-claude, cod-openai, cod-copilot
    # Colors match the provider badges of the resume picker
    # (pkgs/resume/src/ui.rs); only the current window shows them. All
    # Claude variants run as `claude`; the wrapper's pane @agent tells them
    # apart.
    {
      commands = [ "claude" ];
      agent = "claude-work";
      icon = "";
      color = "af87ff";
    }
    {
      commands = [ "claude" ];
      agent = "claude-auto";
      icon = "";
      color = "005faf";
    }
    {
      commands = [ "claude" ];
      icon = "";
      color = "f5a582";
    }
    {
      commands = [ "codex" ];
      icon = "";
      color = "48cdb9";
    }
    {
      commands = [ "copilot" ];
      icon = "";
    }
    {
      commands = [ "agy" ];
      icon = "󰊭";
      color = "8bb5ff";
    }
    {
      commands = [
        "opencode"
        "mimo"
        "aider"
        "gemini"
      ];
      icon = "󰚩";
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
