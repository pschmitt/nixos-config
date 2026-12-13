# Banking/finance apps, shared across every device that imports this --
# the union of what px5 and zf10 each had device-locally before. Unlike
# imports/media.nix, this one *is* shared as one list across both
# devices: a device that doesn't want a specific entry excludes itself via
# if: (zf10, codename ASUS_AI2302, for Curve Pay/PayPal/Trade Republic)
# rather than this file staying device-exclusive.
_: {
  apps = {
    "com.boursorama.android.clients" = {
      name = "BoursoBank";
    };
    "fr.lcl.android.customerarea" = {
      name = "Mes Comptes - LCL";
    };
    "com.bunq.android" = {
      name = "bunq";
    };
    "com.coinbase.android" = {
      name = "Coinbase";
    };
    "lu.post.finance.mobile.eboo" = {
      name = "eboo";
      state = {
        installed = false;
      };
    };
    "de.ingdiba.bankingapp" = {
      name = "ING";
    };
    "com.db.mm.norisbank" = {
      name = "norisbank";
    };
    "com.paypal.android.p2pmobile" = {
      name = "PayPal";
    };
    "de.traderepublic.app" = {
      name = "Trade Republic";
    };
    # Not currently wanted -- commented out on purpose.
    # "eu.epicompany.wero.wallet".name = "Wero";
  };
}
