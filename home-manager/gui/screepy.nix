{ inputs, ... }:
{
  imports = [ inputs.screepy.homeManagerModules.default ];

  programs.screepy = {
    enable = true;
    # Same folder as swappy: XDG pictures dir / Screenshots
    settings.folders.pictures = "Screenshots";
  };
}
