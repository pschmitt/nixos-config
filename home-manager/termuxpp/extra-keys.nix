# The extra keys of the TermuxPP phones. The web UI of tmux-harness has the same
# ones below its terminals (hosts/fnuc/tmux-harness-web.nix).
let
  keycap = {
    inset = 2;
  };
  arrow = keycap;
in
[
  [
    {
      key = "ESC";
      display = "Esc";
      inset = 2;
      popup = "DEL";
      fling-down.action = "hide-extra-keys";
    }
    (
      keycap
      // {
        key = "ALT";
        display = "Alt";
        hold = "_";
      }
    )
    (
      keycap
      // {
        key = "HOME";
        display = "Home";
        double-tap = {
          key = "PGUP";
          display = "PgUp";
        };
        # Long press opens the command palette.
        hold.action = "open-palette";
      }
    )
    (
      arrow
      // {
        key = "UP";
      }
    )
    (
      keycap
      // {
        key = "END";
        display = "End";
        double-tap = {
          key = "PGDN";
          display = "PgDn";
        };
        # Long press toggles the Chat View.
        hold.action = "toggle-chat-view";
      }
    )
    (
      keycap
      // {
        key = "|";
        # A double tap types "/".
        double-tap = "/";
        # Long press opens a Gboard-style menu; slide to an item and lift.
        menu = [
          "~"
          "/"
          "\\"
          "-"
          "$"
          "<"
          ">"
        ];
      }
    )
  ]
  [
    (
      keycap
      // {
        key = "TAB";
      }
    )
    (
      keycap
      // {
        key = "CTRL";
        display = "Ctrl";
        hold = "SHIFT";
        hold-display = "Shift";
      }
    )
    (
      arrow
      // {
        key = "LEFT";
        fling-left = "HOME";
        popup = {
          key = "HOME";
          display = "Home";
        };
      }
    )
    (
      arrow
      // {
        key = "DOWN";
      }
    )
    (
      arrow
      // {
        key = "RIGHT";
        fling-right = "END";
        popup = {
          key = "END";
          display = "End";
        };
      }
    )
    (
      keycap
      // {
        key = "-";
        # Same long-press menu as the pipe key, with the pipe in place of the minus;
        # "/" is the default: it sits above the key and a long press without sliding
        # types it.
        menu = [
          "~"
          {
            key = "/";
            default = true;
          }
          "\\"
          "|"
          "$"
          "<"
          ">"
        ];
      }
    )
  ]
]
