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
  };
}
