import 'package:flutter/services.dart';

/// Installed app that can be launched from the home screen.
class AppInfo {
  AppInfo({required this.packageName, required this.label, this.icon});
  final String packageName;
  final String label;
  final Uint8List? icon;
}

/// Usage of one app for a day.
class AppUsage {
  AppUsage({required this.packageName, required this.label, required this.minutes, required this.lastUsed});
  final String packageName;
  final String label;
  final int minutes;
  final DateTime? lastUsed;
}

/// Bridge to the Kotlin side (see android/.../MainActivity.kt).
class NativeLauncher {
  static const _ch = MethodChannel('growth_launcher/native');

  static Future<List<AppInfo>> installedApps() async {
    final list = await _ch.invokeListMethod<Map>('getInstalledApps') ?? [];
    final apps = list
        .map((m) => AppInfo(
              packageName: m['packageName'] as String,
              label: m['label'] as String,
              icon: m['icon'] as Uint8List?,
            ))
        .toList()
      ..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
    return apps;
  }

  /// Phone, camera, WhatsApp, messages and browser, using the phone's own default apps.
  static Future<List<AppInfo>> dockApps() async {
    final list = await _ch.invokeListMethod<Map>('getDockApps') ?? [];
    return list
        .map((m) => AppInfo(
              packageName: m['packageName'] as String,
              label: m['label'] as String,
              icon: m['icon'] as Uint8List?,
            ))
        .toList();
  }

  static Future<void> launch(String packageName) =>
      _ch.invokeMethod('launchApp', {'packageName': packageName});

  static Future<bool> hasUsagePermission() async =>
      await _ch.invokeMethod<bool>('hasUsagePermission') ?? false;

  static Future<void> openUsageSettings() => _ch.invokeMethod('openUsageSettings');

  static Future<bool> isDefaultHome() async => await _ch.invokeMethod<bool>('isDefaultHome') ?? false;

  static Future<void> requestDefaultHome() => _ch.invokeMethod('requestDefaultHome');

  static Future<void> openHomeSettings() => _ch.invokeMethod('openHomeSettings');

  /// Per-app foreground minutes from local midnight until now, plus unlock count.
  static Future<({List<AppUsage> apps, int unlocks})> usageToday() async {
    final res = await _ch.invokeMapMethod<String, dynamic>('getUsageToday') ?? {};
    final apps = ((res['apps'] as List?) ?? [])
        .cast<Map>()
        .map((m) => AppUsage(
              packageName: m['packageName'] as String,
              label: m['label'] as String,
              minutes: (m['minutes'] as num).toInt(),
              lastUsed: m['lastUsed'] == null
                  ? null
                  : DateTime.fromMillisecondsSinceEpoch((m['lastUsed'] as num).toInt()),
            ))
        .where((a) => a.minutes > 0)
        .toList()
      ..sort((a, b) => b.minutes.compareTo(a.minutes));
    return (apps: apps, unlocks: (res['unlocks'] as num?)?.toInt() ?? 0);
  }

  /// Total foreground minutes per package over the last [days] days (today included).
  static Future<Map<String, int>> usageRange(int days) async {
    final res = await _ch.invokeMapMethod<String, dynamic>('getUsageRange', {'days': days}) ?? {};
    return res.map((k, v) => MapEntry(k, (v as num).toInt()));
  }

  /// Foreground minutes of one app since [since].
  static Future<int> minutesSince(String packageName, DateTime since) async =>
      await _ch.invokeMethod<int>('getMinutesSince',
          {'packageName': packageName, 'since': since.millisecondsSinceEpoch}) ??
      0;

  static Future<bool> canOpenDigitalWellbeing() async =>
      await _ch.invokeMethod<bool>('canOpenDigitalWellbeing') ?? false;

  static Future<void> openDigitalWellbeing() => _ch.invokeMethod('openDigitalWellbeing');
}
