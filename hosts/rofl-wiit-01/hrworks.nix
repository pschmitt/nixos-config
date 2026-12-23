# The HR WORKS CLI; it runs on the local browser-daemon.
{
  programs.hrworks.enable = true;

  # Vault entry the CLI takes its credentials from (a name, not a secret).
  environment.variables.HRWORKS_RBW_ENTRY = "hrworks.de";
}
