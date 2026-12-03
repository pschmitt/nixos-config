{ pkgs, ... }:
let
  restartAudio = import ./restart-audio.nix pkgs;
in
{
  xdg.configFile = {
    "pipewire/pipewire.conf.d/90-microphone.conf" = {
      # Home Manager can update the graph after PipeWire has already started.
      onChange = ''
        run ${restartAudio}/bin/restart-audio pipewire.service pipewire-pulse.service wireplumber.service
      '';

      # Restrict the denoiser to physical microphones, never the combined source.
      text = builtins.toJSON {
        # RNNoise's recurrent state decays into denormals on (near-)silent input
        # such as a muted mic. Denormal math is slow enough to keep the realtime
        # data loop busy past RLIMIT_RTTIME, and the kernel then kills PipeWire.
        "context.properties"."cpu.zero.denormals" = true;
        "context.modules" = [
          {
            name = "libpipewire-module-filter-chain";
            args = {
              "node.description" = "Microphone (RNNoise)";
              "audio.rate" = 48000;
              "audio.position" = [ "MONO" ];
              "filter.graph".nodes = [
                {
                  type = "ladspa";
                  name = "rnnoise";
                  plugin = "${pkgs.rnnoise-plugin}/lib/ladspa/librnnoise_ladspa.so";
                  label = "noise_suppressor_mono";
                  control = {
                    "VAD Threshold (%)" = 50.0;
                    "VAD Grace Period (ms)" = 200;
                    "Retroactive VAD Grace (ms)" = 0;
                  };
                }
              ];
              "capture.props" = {
                "node.name" = "capture.rnnoise_source";
                "node.passive" = true;
              };
              "playback.props" = {
                "node.name" = "rnnoise_source";
                "media.class" = "Audio/Source";
                "filter.smart" = true;
                "filter.smart.name" = "rnnoise";
                "filter.smart.targetable" = true;
                "filter.smart.target" = {
                  "media.class" = "Audio/Source";
                  "device.api" = "alsa";
                };
              };
            };
          }
        ];
      };
    };

    "wireplumber/wireplumber.conf.d/90-microphone-target.conf" = {
      onChange = ''
        run ${restartAudio}/bin/restart-audio pipewire.service pipewire-pulse.service wireplumber.service
      '';
      text = builtins.toJSON {
        "wireplumber.components" = [
          {
            name = "${./wireplumber/microphone-target.lua}";
            type = "script/lua";
            provides = "custom.microphone-target";
          }
        ];
        "wireplumber.profiles".main."custom.microphone-target" = "required";
      };
    };
  };
}
