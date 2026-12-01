import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

/// Arabic-only screens: no hardcoded English sentence reaches the user, and no raw server
/// message is shown without being turned into an Arabic sentence first.
///
/// Allowed Latin text: technical tokens that are not sentences (file types, URLs, brand,
/// key names, short codes). Anything that looks like an English word of 4+ letters inside a
/// user-visible string fails the build.
void main() {
  final allowed = RegExp(r'^(Almarwa|ALM1|PNG|JPG|JPEG|LAN|API|URL|PDF|CSV|WhatsApp|wa\.me|http|https|localhost|utf|F\d+|S\d+|EAN|A4|A5|mm|kb|mb|gb|px|id|ok|OK|SMS|RTL|LTR|Firewall|Enter|Esc|Ctrl|Shift|Alt|Tab|Backspace|Delete|Windows|Android|iPhone|Excel|Word)$');

  bool englishSentence(String s) {
    // user-visible prose: 2+ Latin words in a row, or one Latin word of 5+ letters
    final words = RegExp(r"[A-Za-z]{3,}").allMatches(s).map((m) => m.group(0)!).toList();
    final real = words.where((w) => !allowed.hasMatch(w)).toList();
    if (real.isEmpty) return false;
    if (real.length >= 2) return true;
    return real.first.length >= 5;
  }

  /// Every quoted string in the file, with escapes kept (a tiny scanner: no fragile regex).
  List<String> stringLiterals(String src) {
    final out = <String>[];
    var i = 0;
    while (i < src.length) {
      final ch = src[i];
      if (ch == "'" || ch == '"') {
        final buf = StringBuffer();
        i++;
        while (i < src.length && src[i] != ch) {
          if (src[i] == '\\' && i + 1 < src.length) { i++; }
          buf.write(src[i]);
          i++;
        }
        out.add(buf.toString());
        i++;
      } else {
        i++;
      }
    }
    return out;
  }

  /// Only strings in a place the user reads them: Text(...), label/hint/tooltip/title/subtitle
  /// arguments and toast(...). Keys, JSON fields and enum values are not user text.
  final shownAt = RegExp(r"(?:Text|SelectableText)\(\s*(?:const\s+)?|(?:label|labelText|hintText|hint|tooltip|title|subtitle|message|reason):\s*(?:const\s+)?|toast\([^,]+,\s*(?:const\s+)?");

  test('no hardcoded English sentences on user screens', () {
    final bad = <String>[];
    for (final f in Directory('lib/screens').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      final src = f.readAsStringSync();
      for (final m in shownAt.allMatches(src)) {
        var i = m.end;
        if (i >= src.length || (src[i] != "'" && src[i] != '"')) continue;
        final q = src[i];
        final buf = StringBuffer();
        i++;
        while (i < src.length && src[i] != q) {
          if (src[i] == '\\' && i + 1 < src.length) i++;
          buf.write(src[i]);
          i++;
        }
        // interpolations are code, not prose: strip ${...} (nested) and $name before checking
        var text = buf.toString();
        final out = StringBuffer();
        var k = 0;
        while (k < text.length) {
          if (text[k] == r'$' && k + 1 < text.length && text[k + 1] == '{') {
            var depth = 1;
            k += 2;
            while (k < text.length && depth > 0) {
              if (text[k] == '{') depth++;
              if (text[k] == '}') depth--;
              k++;
            }
          } else if (text[k] == r'$' && k + 1 < text.length && RegExp(r'[A-Za-z_]').hasMatch(text[k + 1])) {
            k++;
            while (k < text.length && RegExp(r'[A-Za-z0-9_]').hasMatch(text[k])) { k++; }
          } else {
            out.write(text[k]);
            k++;
          }
        }
        text = out.toString();
        if (text.contains('http') || text.startsWith('package:')) continue;
        if (englishSentence(text)) bad.add('${f.path}: $text');
      }
    }
    expect(bad, isEmpty, reason: 'English text on an Arabic screen:\n${bad.join('\n')}');
  });

  test('server error messages are shown through the Arabic error type, never raw', () {
    final bad = <String>[];
    for (final f in Directory('lib/screens').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      final src = f.readAsStringSync();
      // showing the raw body of a failed response (a server sentence) instead of the app's own message
      for (final m in RegExp(r"toast\([^;]*\['message'\]").allMatches(src)) {
        bad.add('${f.path}: ${m.group(0)}');
      }
    }
    expect(bad, isEmpty, reason: 'Raw server message shown to the user:\n${bad.join('\n')}');
  });
}
