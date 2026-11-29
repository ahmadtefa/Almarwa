/// Tells a barcode reader from a person typing: a reader sends 8+ characters
/// with a few milliseconds between them, then Enter. Hand typing is far slower.
class BadgeScanner {
  BadgeScanner({this.maxGapMs = 60, this.minLength = 8});
  final int maxGapMs, minLength;
  final StringBuffer _buf = StringBuffer();
  int _last = 0;

  void reset() => _buf.clear();

  /// A printable character arrived at [ms] (milliseconds, any clock).
  void char(String c, int ms) {
    if (_buf.isNotEmpty && ms - _last > maxGapMs) _buf.clear();
    _buf.write(c);
    _last = ms;
  }

  /// Enter arrived. Returns the code when the burst looked like a reader, else null.
  String? enter(int ms) {
    final code = _buf.toString();
    final ok = code.length >= minLength && ms - _last <= maxGapMs * 3;
    _buf.clear();
    return ok ? code : null;
  }
}
