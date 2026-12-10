package remote.launcher;

import android.app.Activity;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.content.pm.PackageManager;
import android.os.Bundle;
import android.widget.Toast;

/**
 * Starts another app's activity with fixed extras, then finishes.
 *
 * Everything comes from this activity's manifest meta-data, so one compiled
 * class serves every generated launcher APK:
 *   target.package   package of the app to start
 *   target.activity  its activity class
 *   target.action    intent action (default android.intent.action.VIEW)
 *   extra.NAME       string extra NAME
 *   extra.int.NAME   int extra NAME
 */
public class Launch extends Activity {
  private static final String EXTRA = "extra.";
  private static final String EXTRA_INT = "extra.int.";

  @Override
  protected void onCreate(Bundle savedInstanceState) {
    super.onCreate(savedInstanceState);
    try {
      ActivityInfo info = getPackageManager()
          .getActivityInfo(getComponentName(), PackageManager.GET_META_DATA);
      Bundle meta = info.metaData;
      String action = meta.getString("target.action", Intent.ACTION_VIEW);
      Intent intent = new Intent(action);
      intent.setClassName(
          String.valueOf(meta.get("target.package")),
          String.valueOf(meta.get("target.activity")));
      intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
      for (String key : meta.keySet()) {
        Object value = meta.get(key);
        if (key.startsWith(EXTRA_INT)) {
          intent.putExtra(key.substring(EXTRA_INT.length()),
              Integer.parseInt(String.valueOf(value)));
        } else if (key.startsWith(EXTRA)) {
          intent.putExtra(key.substring(EXTRA.length()), String.valueOf(value));
        }
      }
      startActivity(intent);
    } catch (Exception e) {
      Toast.makeText(this, "Launcher failed: " + e, Toast.LENGTH_LONG).show();
    }
    finish();
  }
}
