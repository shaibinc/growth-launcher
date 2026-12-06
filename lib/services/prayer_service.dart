import 'package:adhan/adhan.dart';

const prayerNames = ['fajr', 'dhuhr', 'asr', 'maghrib', 'isha'];

/// Prayer times for Doha using the Qatar calculation method.
/// Swap the coordinates for GPS later if needed.
class PrayerService {
  PrayerService({double lat = 25.2854, double lng = 51.5310})
      : _coords = Coordinates(lat, lng),
        _params = CalculationMethod.qatar.getParameters();

  final Coordinates _coords;
  final CalculationParameters _params;

  PrayerTimes today() => PrayerTimes.today(_coords, _params);

  Map<String, DateTime> todayMap() {
    final t = today();
    return {
      'fajr': t.fajr,
      'dhuhr': t.dhuhr,
      'asr': t.asr,
      'maghrib': t.maghrib,
      'isha': t.isha,
    };
  }

  /// Next prayer name and time (rolls over to tomorrow's Fajr after Isha).
  ({String name, DateTime time}) next() {
    final now = DateTime.now();
    for (final e in todayMap().entries) {
      if (e.value.isAfter(now)) return (name: e.key, time: e.value);
    }
    final tomorrow = DateTime.now().add(const Duration(days: 1));
    final t = PrayerTimes(_coords, DateComponents.from(tomorrow), _params);
    return (name: 'fajr', time: t.fajr);
  }
}
