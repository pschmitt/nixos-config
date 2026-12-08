let
  # Magic Trackpad tuning. Clickfinger: two fingers pressed down right-click,
  # as on a Mac; Hyprland otherwise forces button areas on every touchpad.
  magicTrackpad = {
    sensitivity = 0.3;
    accel_profile = "adaptive";
    scroll_factor = 1.8;
    clickfinger_behavior = true;
  };
in
{
  # Input devices, keyboard layout and touchpad gestures.
  # Docs: https://wiki.hypr.land/Configuring/Variables/#input
  wayland.windowManager.hyprland.settings = {
    # Per-device overrides -> hl.device({ ... }).
    device =
      map (name: magicTrackpad // { inherit name; }) [
        "apple-inc.-magic-trackpad-usb-c"
        # The same trackpad passed through from another PC by Mickey.
        "mickey-virtual-touchpad-for-apple-inc.-magic-trackpad-usb-c"
      ]
      ++ [
        # GPD Pocket 4 keyboard and touchpad.
        # NOTE: relevant even on other hosts because of the KVM module.
        {
          name = "hailuck-co.-ltd-usb-keyboard";
          kb_layout = "gpdpocket4-de,gpdpocket4-us,us,de";
        }
        {
          # Inverted scrolling for the built-in touchpad.
          name = "hailuck-co.-ltd-usb-keyboard-mouse";
          natural_scroll = true;
        }
      ];

    config = {
      input = {
        kb_layout = "de,us";
        kb_variant = "";
        kb_model = "";
        kb_options = "";
        kb_rules = "";
        follow_mouse = 2;
        sensitivity = 0;
        touchpad.natural_scroll = false;
      };
      gestures.workspace_swipe_invert = false;
    };

    # Touchpad gestures (core Hyprland; touchscreen gestures live in hyprgrass).
    gesture = [
      {
        fingers = 3;
        direction = "horizontal";
        action = "workspace";
      }
      {
        fingers = 3;
        direction = "up";
        scale = 1.5;
        action = "fullscreen";
      }
      {
        fingers = 3;
        direction = "down";
        scale = 1.5;
        action = "fullscreen";
      }
    ];
  };
}
