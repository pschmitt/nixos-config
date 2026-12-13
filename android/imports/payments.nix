_: {
  apps = {
    "com.imaginecurve.curve.prd" = {
      name = "Curve";
      "if" = {
        not = {
          "ro.product.device" = "ASUS_AI2302";
        };
      };
    };
    # Not wanted on px5 (redfin).
    "com.google.android.apps.walletnfcrel" = {
      name = "Google Wallet";
      "if" = {
        not = {
          "ro.product.device" = "redfin";
        };
      };
    };
  };
}
