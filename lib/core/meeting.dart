import 'links.dart';

/// A planned meeting or call. It lives in a note, beside what is written and
/// recorded there.
class Meeting {
  const Meeting(this.at, {this.minutes = 30, this.call = false, this.remind = 10, this.join});
  final DateTime at;
  final int minutes;
  final bool call;
  final int? remind; // minutes before; null for no reminder
  final String? join; // a web address or a telephone number

  DateTime get end => at.add(Duration(minutes: minutes));
  bool over(DateTime now) => !end.isAfter(now);
  String get word => call ? 'Call' : 'Meeting';

  /// What the button opens. Only the web and the dialler: a note may have
  /// been written by someone else.
  Uri? get uri {
    final s = join?.trim() ?? '';
    if (firstUrl(s) case final u?) return u;
    final digits = s.replaceAll(RegExp(r'[\s().\-]'), '');
    return RegExp(r'^\+?\d{3,15}$').hasMatch(digits) ? Uri(scheme: 'tel', path: digits) : null;
  }

  String? get button => switch (uri?.scheme) { null => null, 'tel' => 'Call', _ => 'Join' };

  /// "Asha, 98250 12345" is kept as typed; a pasted invitation gives its link.
  static String? joinFrom(String typed) => firstUrl(typed)?.toString() ?? (typed.trim().isEmpty ? null : typed.trim().replaceAll(RegExp(r'\s+'), ' '));
}
