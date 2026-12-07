{ prev }:
{
  # Python 3.14 no longer creates an implicit event loop, so wsapi() fails with
  # "There is no current event loop in thread 'MainThread'" (hass-cli raw ws,
  # service call via websocket). Observed 2026-11-11 with home-assistant-cli
  # 1.0.0. Upstream 1.0.1 no longer calls asyncio.get_event_loop(), so only
  # patch older versions; delete this file once nixpkgs ships 1.0.1.
  home-assistant-cli = prev.home-assistant-cli.overrideAttrs (old: {
    postPatch =
      (old.postPatch or "")
      + prev.lib.optionalString (prev.lib.versionOlder old.version "1.0.1") ''
        substituteInPlace homeassistant_cli/remote.py \
          --replace-fail 'loop = asyncio.get_event_loop()' 'loop = asyncio.new_event_loop()'
      '';
  });
}
