import '../domain/tariff.dart';

String watts(double w) => w >= 1000 ? '${(w / 1000).toStringAsFixed(2)} kW' : '${w.round()} W';

/// Keeps a number and its unit on the same line.
String unbroken(String s) => s
    .replaceAllMapped(RegExp(r'(\d) (kWh|kW|W|min|sen|s)\b'), (m) => '${m[1]}\u00A0${m[2]}')
    .replaceAll('RM ', 'RM\u00A0');
String rm(double v) => 'RM ${grouped(v, 2)}';
String kwh(double v) => '${grouped(v, 1)} kWh';
String percent(double part, double whole) => whole <= 0 ? '0%' : '${(part / whole * 100).round()}%';

String grouped(double v, int places) {
  final s = v.abs().toStringAsFixed(places);
  final dot = s.indexOf('.');
  final whole = (dot < 0 ? s : s.substring(0, dot)).replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => ',');
  return '${v < 0 && double.parse(s) != 0 ? '-' : ''}$whole${dot < 0 ? '' : s.substring(dot)}';
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// Dates and times are shown in Malaysia time, matching the tariff bands.
String dayMonth(DateTime at) {
  final m = malaysiaTime(at);
  return '${m.day} ${_months[m.month - 1]}';
}

String clock(DateTime at, {bool seconds = false}) {
  final m = malaysiaTime(at);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(m.hour)}:${two(m.minute)}${seconds ? ':${two(m.second)}' : ''}';
}

String when(DateTime at, DateTime now) {
  final a = malaysiaTime(at), n = malaysiaTime(now);
  final days = DateTime.utc(n.year, n.month, n.day).difference(DateTime.utc(a.year, a.month, a.day)).inDays;
  return switch (days) {
    0 => 'Today ${clock(at)}',
    1 => 'Yesterday ${clock(at)}',
    _ => '${dayMonth(at)}, ${clock(at)}',
  };
}
