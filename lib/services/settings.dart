/// Per-user launcher settings stored on the user doc (users/{uid}).
class UserSettings {
  UserSettings(Map<String, dynamic>? d)
      : distractingApps = {
          ...((d?['distractingApps'] as List?) ?? defaultDistractingApps).cast<String>(),
        },
        dailyLimitMinutes = (d?['dailyLimitMinutes'] as num?)?.toInt() ?? 30,
        pinned = ((d?['pinnedApps'] as List?) ?? []).cast<String>(),
        work = WorkSchedule.fromMap(d?['workSchedule'] as Map?);

  static const defaultDistractingApps = ['com.instagram.android'];

  final Set<String> distractingApps;
  final int dailyLimitMinutes;
  final List<String> pinned;
  final WorkSchedule work;

  bool isDistracting(String pkg) => distractingApps.contains(pkg);
}

/// Office hours. days use Sun=0 .. Sat=6; times are "HH:mm" in [tz].
class WorkSchedule {
  const WorkSchedule({required this.days, required this.start, required this.end, required this.tz});

  factory WorkSchedule.fromMap(Map? m) => m == null
      ? defaults
      : WorkSchedule(
          days: ((m['days'] as List?) ?? defaults.days).map((e) => (e as num).toInt()).toList(),
          start: m['start'] as String? ?? defaults.start,
          end: m['end'] as String? ?? defaults.end,
          tz: m['tz'] as String? ?? defaults.tz,
        );

  static const defaults = WorkSchedule(days: [0, 1, 2, 3, 4], start: '09:30', end: '17:00', tz: 'Asia/Qatar');

  final List<int> days;
  final String start;
  final String end;
  final String tz;

  Map<String, dynamic> toMap() => {'days': days, 'start': start, 'end': end, 'tz': tz};

  /// Wall-clock time in the schedule's zone. Qatar has no DST, so a fixed +3 is exact;
  /// for any other zone fall back to the phone's own clock.
  static DateTime localNow(String tz) =>
      tz == 'Asia/Qatar' ? DateTime.now().toUtc().add(const Duration(hours: 3)) : DateTime.now();

  static int _mins(String hhmm) {
    final p = hhmm.split(':');
    return int.parse(p[0]) * 60 + int.parse(p[1]);
  }

  bool isWorkTime([DateTime? at]) {
    final t = at ?? localNow(tz);
    final dow = t.weekday % 7; // Dart: Mon=1..Sun=7 -> Sun=0
    final m = t.hour * 60 + t.minute;
    return days.contains(dow) && m >= _mins(start) && m < _mins(end);
  }

  /// 22:30 to 05:00: the hours that push Fajr late.
  bool isLateNight([DateTime? at]) {
    final t = at ?? localNow(tz);
    final m = t.hour * 60 + t.minute;
    return m >= 22 * 60 + 30 || m < 5 * 60;
  }
}
