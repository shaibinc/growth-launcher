import 'package:flutter/material.dart';

import '../screens/pause_screen.dart';
import 'native_launcher.dart';
import 'repo.dart';

/// A distracting app opened through the Pause screen, so home can check it on return.
class DistractingSession {
  DistractingSession(this.packageName, this.label, this.startedAt);
  final String packageName;
  final String label;
  final DateTime startedAt;
}

/// Every app launch from the launcher goes through here, so distracting apps get the Pause screen.
class AppOpener {
  static DistractingSession? lastSession;

  static Future<void> open(BuildContext context, AppInfo app) async {
    final settings = await Repo.instance.settings();
    if (!context.mounted) return;
    if (settings.isDistracting(app.packageName)) {
      await Navigator.push(
          context, MaterialPageRoute(builder: (_) => PauseScreen(app: app, settings: settings)));
    } else {
      await NativeLauncher.launch(app.packageName);
    }
  }

  /// Called by the Pause screen once the user chooses to open the app anyway.
  static Future<void> launchDistracting(AppInfo app) async {
    lastSession = DistractingSession(app.packageName, app.label, DateTime.now());
    await NativeLauncher.launch(app.packageName);
  }
}
