# Home Assistant Cloud TTS to an MP3 file; used by soundboard and zsh `tts`.
{
  lib,
  writeShellApplication,
  curl,
  jq,
  coreutils,
}:
writeShellApplication {
  name = "ha-tts";
  runtimeInputs = [
    curl
    jq
    coreutils
  ];
  text = builtins.readFile ./ha-tts.sh;
  meta = {
    description = "Fetch Home Assistant Cloud TTS audio for a text";
    platforms = lib.platforms.unix;
    mainProgram = "ha-tts";
    license = lib.licenses.gpl3Only;
    maintainers = with lib.maintainers; [ pschmitt ];
  };
}
