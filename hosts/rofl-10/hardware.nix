{ lib, ... }:
{
  hardware = {
    cattle = false;
    biosBoot = lib.mkForce false;
  };
}
