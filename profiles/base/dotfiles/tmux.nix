{
  lib,
  options,
  pkgs,
  ...
}:
let
  hasConfigBeforePlugins = options.programs.tmux ? extraConfigBeforePlugins;
  # default-shell is a runtime path on purpose: a tmux server outlives system
  # switches, and a store path would keep starting the old zsh, which rejects
  # the plugins and functions zcompiled for the new version.
  initialConfig = ''
    set -g set-titles on
    set -g mouse on
    set -g default-shell /run/current-system/sw/bin/zsh
  '';
in
{
  programs.tmux = {
    enable = true;
    clock24 = true;
    terminal = "tmux-direct";
    aggressiveResize = true;
    # Set prefix to Ctrl-a
    shortcut = "a";
    keyMode = "vi";
    extraConfig = lib.optionalString (!hasConfigBeforePlugins) initialConfig + ''
      # binds
      # switch to main session
      unbind M
      bind M switch-client -t main

      # vertical split
      unbind S
      bind S split-window -v

      # disable confirmation when killing pane
      unbind x
      bind x kill-pane

      # Select next/previous pane
      unbind Tab
      bind Tab select-pane -t:.+
      unbind BTab
      bind BTab select-pane -t:.-
    '';
    plugins = with pkgs.tmuxPlugins; [
      fuzzback # prefix-?
      mode-indicator
      pain-control
      sensible
    ];
  }
  // lib.optionalAttrs hasConfigBeforePlugins {
    extraConfigBeforePlugins = initialConfig;
  };
}
