/// Small date helpers, so the app does not need a locale package.
const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const weekdayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

String two(int v) => v.toString().padLeft(2, '0');

DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

/// Calendar arithmetic, safe across daylight-saving changes.
DateTime addDays(DateTime d, int n) => DateTime(d.year, d.month, d.day + n);

int daysBetween(DateTime a, DateTime b) =>
    DateTime.utc(b.year, b.month, b.day).difference(DateTime.utc(a.year, a.month, a.day)).inDays;

String isoDate(DateTime d) => '${d.year}-${two(d.month)}-${two(d.day)}';
String isoMinute(DateTime d) => '${isoDate(d)} ${two(d.hour)}:${two(d.minute)}';
String isoSecond(DateTime d) => '${isoDate(d)}T${two(d.hour)}:${two(d.minute)}:${two(d.second)}';

DateTime? parseIsoDate(String s) {
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(s.trim());
  if (m == null) return null;
  final d = DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
  return d.month == int.parse(m[2]!) ? d : null;
}

/// The Monday of the week of [d].
DateTime weekStart(DateTime d) => addDays(d, 1 - d.weekday);

String clock(DateTime d) {
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  return '$h:${two(d.minute)} ${d.hour < 12 ? 'AM' : 'PM'}';
}

/// "Today", "Yesterday", "Wed 24 Dec" or "24 Dec 2025".
String dayLabel(DateTime d, DateTime now) => switch (daysBetween(now, d)) {
      0 => 'Today',
      1 => 'Tomorrow',
      -1 => 'Yesterday',
      _ => d.year == now.year
          ? '${weekdayNames[d.weekday - 1]} ${d.day} ${months[d.month - 1]}'
          : '${d.day} ${months[d.month - 1]} ${d.year}',
    };

String whenLabel(DateTime d, DateTime now) => '${dayLabel(d, now)}, ${clock(d)}';

/// 2:05 or 1:02:05.
String formatDuration(Duration d) {
  final s = two(d.inSeconds % 60);
  return d.inHours > 0 ? '${d.inHours}:${two(d.inMinutes % 60)}:$s' : '${d.inMinutes}:$s';
}

/// Reads "2:05", "1:02:05" or a number of seconds.
Duration? parseDuration(Object? value) {
  if (value is num) return Duration(milliseconds: (value * 1000).round());
  final parts = '${value ?? ''}'.trim().split(':');
  if (parts.length > 3) return null;
  var seconds = 0;
  for (final part in parts) {
    final v = int.tryParse(part);
    if (v == null || v < 0) return null;
    seconds = seconds * 60 + v;
  }
  return Duration(seconds: seconds);
}
