import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../platform.dart';

/// The panel's HTML, drawn by the app instead of by a browser.
///
/// The admin's text was handed to a web view with JavaScript turned off, which was the right rule
/// and the wrong machinery: a web view brings its own surface, and on the handset that reported it -
/// Android 9 on an x86 image - opening the page that holds one aborted inside the system's own
/// buffer allocator, with no frame of ours in the trace and nothing the app could catch.
///
/// A browser is not needed for what the panel is allowed to write. The tags below are drawn as text
/// in the app's own theme, and a link still leaves for the browser when it is tapped. What the admin
/// cannot do is run anything, because there is no engine here to run it with.
class PanelHtml extends StatefulWidget {
  const PanelHtml({super.key, required this.html, this.style, this.linkColor});

  final String html;

  /// The paragraph style to write on, so the caller's theme is what shows through.
  final TextStyle? style;

  final Color? linkColor;

  @override
  State<PanelHtml> createState() => _PanelHtmlState();
}

class _PanelHtmlState extends State<PanelHtml> {
  /// The tap handles behind the links. They belong to the parsed text rather than to one build: a
  /// recognizer made inside `build` is a new leak every frame the page is on screen.
  final List<TapGestureRecognizer> _held = [];
  late final List<_Piece> _pieces = _read(widget.html, _held);

  @override
  void dispose() {
    for (final r in _held) {
      r.dispose();
    }
    _held.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final base = widget.style ?? theme.textTheme.bodyMedium ?? const TextStyle();
    final out = <Widget>[];
    for (final p in _pieces) {
      if (p.rule) {
        out.add(Divider(color: theme.dividerColor, height: 24));
        continue;
      }
      if (p.spans.every((s) => s.text.trim().isEmpty)) continue;
      final heading = p.level > 0;
      final size = p.size ?? (heading ? 24.0 - p.level * 2.0 : base.fontSize);
      out.add(Padding(
        padding: EdgeInsets.only(top: out.isEmpty ? 0 : (heading ? 18 : 8)),
        child: Text.rich(
          TextSpan(
            children: [
              for (final s in p.spans)
                TextSpan(
                  text: s.text,
                  style: base.copyWith(
                    fontSize: size,
                    color: s.link != null
                        ? (widget.linkColor ?? theme.colorScheme.primary)
                        : (s.color ?? p.color ?? base.color),
                    fontWeight: s.bold || heading ? FontWeight.w700 : base.fontWeight,
                    fontStyle: s.italic ? FontStyle.italic : FontStyle.normal,
                    decoration: s.link != null || s.underline
                        ? TextDecoration.underline
                        : null,
                  ),
                  recognizer: s.tap,
                ),
            ],
          ),
          textAlign: p.align,
          textDirection: p.rtl ? TextDirection.rtl : null,
        ),
      ));
    }
    if (out.isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: out);
  }
}

/// One paragraph of the admin's page: how it sits, and the runs of text inside it.
class _Piece {
  _Piece({this.level = 0, this.align = TextAlign.start, this.rtl = false, this.rule = false});

  /// 0 for a paragraph, 1 for h1, 2 for h2, 3 for h3; a rule is an `<hr>`.
  final int level;
  final bool rule;
  final TextAlign align;
  final bool rtl;
  Color? color;
  double? size;
  final List<_Run> spans = [];
}

class _Run {
  _Run(
    this.text, {
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.color,
    this.link,
    this.tap,
  });

  final String text;
  final bool bold;
  final bool italic;
  final bool underline;
  final Color? color;
  final String? link;
  final TapGestureRecognizer? tap;
}

/// A tag, its name, whether it closes, and its attributes - with quoted values kept whole, because a
/// style is full of characters that would otherwise end the match.
final RegExp _tag = RegExp(
  r'''<(/?)([a-zA-Z][a-zA-Z0-9]*)((?:"[^"]*"|'[^']*'|[^"'<>])*)>''',
);

final RegExp _attr = RegExp(
  r'''([a-zA-Z-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))''',
);

/// What starts and ends a paragraph of its own.
const _block = {'p', 'div', 'h1', 'h2', 'h3', 'h4', 'li', 'ul', 'ol', 'blockquote'};

/// Dropped with everything inside them. A style sheet and a script mean nothing here; a frame, an
/// object or a form is exactly the thing that would bring a browser back into the page.
const _skip = {
  'style', 'script', 'head', 'title', 'meta', 'link', 'noscript',
  'svg', 'iframe', 'object', 'embed', 'form', 'table',
};

List<_Piece> _read(String html, List<TapGestureRecognizer> held) {
  // A page whose markup arrived escaped - pasted from something that escaped it, or saved twice -
  // has no '<' for the scanner to find, and would otherwise be printed to the person as the code
  // they wrote. Decoding it once and reading it again is what they meant to send.
  if (!html.contains('<') && html.contains('&lt;')) html = _words(html);
  html = _plain(html);
  final out = <_Piece>[];
  var cur = _Piece();
  var bold = 0;
  var italic = 0;
  var under = 0;
  Color? ink;
  String? link;
  String? dropTag;

  /// The blocks open right now, innermost last, each with the direction and the alignment it
  /// settled on: its own when it wrote one, its parent's otherwise. The panel wraps a page in one
  /// `<div style="direction:rtl">` and a heading inside it has to inherit that, or a Persian page
  /// arrives left-aligned with its punctuation at the wrong end of the line.
  final open = <(bool, TextAlign)>[];
  bool inheritedRtl() => open.isNotEmpty && open.last.$1;
  TextAlign inheritedAlign() => open.isNotEmpty ? open.last.$2 : TextAlign.start;

  void flush() {
    if (cur.spans.any((s) => s.text.trim().isNotEmpty)) out.add(cur);
    cur = _Piece(rtl: inheritedRtl(), align: inheritedAlign());
  }

  void say(String raw, {bool line = false}) {
    final text = line ? '\n' : _words(raw);
    if (text.isEmpty) return;
    final at = link;
    TapGestureRecognizer? tap;
    if (at != null) {
      tap = TapGestureRecognizer()..onTap = () => openUrl(at);
      held.add(tap);
    }
    cur.spans.add(
      _Run(
        text,
        bold: bold > 0,
        italic: italic > 0,
        underline: under > 0,
        color: ink,
        link: at,
        tap: tap,
      ),
    );
  }

  var at = 0;
  for (final m in _tag.allMatches(html)) {
    final closing = m.group(1) == '/';
    final name = m.group(2)!.toLowerCase();
    final attrs = m.group(3) ?? '';
    // Text is only spoken when it is not inside an element this page refuses: `alert(1)` would
    // otherwise arrive as a sentence, which is the one thing the drop exists to prevent.
    if (m.start > at && dropTag == null) say(html.substring(at, m.start));
    at = m.end;

    if (dropTag != null) {
      // The element whose close ends the drop is the one that opened it: a `<style>` inside a
      // dropped `<head>` must not leave the rest of the page unrendered.
      if (name == dropTag) dropTag = null;
      continue;
    }
    if (_skip.contains(name)) {
      if (!closing) dropTag = name;
      continue;
    }

    final styles = _styles(attrs);
    if (_block.contains(name)) {
      flush();
      if (closing) {
        if (open.isNotEmpty) open.removeLast();
        continue;
      }
      final rtl = styles['direction'] == 'rtl' || _value(attrs, 'dir') == 'rtl' || inheritedRtl();
      final align = _align(styles) ?? inheritedAlign();
      open.add((rtl, align));
      cur = _Piece(
        level: switch (name) {
          'h1' => 1,
          'h2' => 2,
          'h3' || 'h4' => 3,
          _ => 0,
        },
        align: align,
        rtl: rtl,
      );
      cur.color = _color(styles['color']);
      cur.size = _px(styles['font-size']);
      if (name == 'li') cur.spans.add(_Run('•  '));
      continue;
    }
    if (name == 'br') {
      if (!closing) say('', line: true);
      continue;
    }
    if (name == 'hr') {
      if (!closing) {
        flush();
        out.add(_Piece(rule: true));
      }
      continue;
    }
    if (name == 'img') continue;

    if (!closing) {
      if (name == 'b' || name == 'strong') bold++;
      if (name == 'i' || name == 'em') italic++;
      if (name == 'u') under++;
      if (name == 'a') link = _href(attrs);
      if (name == 'span' || name == 'font') ink = _color(styles['color']) ?? ink;
    } else {
      if (name == 'b' || name == 'strong') bold = bold > 0 ? bold - 1 : 0;
      if (name == 'i' || name == 'em') italic = italic > 0 ? italic - 1 : 0;
      if (name == 'u') under = under > 0 ? under - 1 : 0;
      if (name == 'a') link = null;
      if (name == 'span' || name == 'font') ink = null;
    }
  }
  if (at < html.length && dropTag == null) say(html.substring(at));
  flush();
  return out;
}

/// A comment and a doctype are not words: the scanner only knows elements, so a page written with
/// `<!DOCTYPE html>` and `<!-- ===== هدر ===== -->` would otherwise show its own notes to the person
/// reading it, right above the text they meant to see.
String _plain(String s) => s
    .replaceAll(RegExp(r'<!--[\s\S]*?(?:-->|$)'), '')
    .replaceAll(RegExp(r'<[!?][^>]*>?'), '');

/// Entities a plain paragraph needs; the rest stays as the admin wrote it. Runs of spaces and the
/// newlines the panel's own editor puts between tags collapse into one space, which is what HTML
/// means by them.
String _words(String s) => s
    .replaceAll('&nbsp;', ' ')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'")
    .replaceAll('&amp;', '&')
    .replaceAll(RegExp(r'[ \t\r\n]+'), ' ');

Map<String, String> _styles(String attrs) {
  final out = <String, String>{};
  for (final m in _attr.allMatches(attrs)) {
    if (m.group(1)!.toLowerCase() != 'style') continue;
    final body = _one(m);
    for (final part in body.split(';')) {
      final at = part.indexOf(':');
      if (at <= 0) continue;
      out[part.substring(0, at).trim().toLowerCase()] = part.substring(at + 1).trim();
    }
  }
  return out;
}

/// An attribute's value, whichever of the three ways the panel writes it.
String? _value(String attrs, String which) {
  for (final m in _attr.allMatches(attrs)) {
    if (m.group(1)!.toLowerCase() != which) continue;
    return _one(m).trim();
  }
  return null;
}

String _one(RegExpMatch m) => m.group(2) ?? m.group(3) ?? m.group(4) ?? '';

/// The alignment the admin asked for, or null when the paragraph inherits its block's.
TextAlign? _align(Map<String, String> s) => switch (s['text-align']) {
      'center' => TextAlign.center,
      'right' => TextAlign.end,
      'left' => TextAlign.start,
      'justify' => TextAlign.justify,
      _ => null,
    };

double? _px(String? v) {
  final s = (v ?? '').trim();
  final n = double.tryParse(s.endsWith('px') ? s.substring(0, s.length - 2).trim() : s);
  if (n == null || n < 8 || n > 96) return null;
  return n;
}

Color? _color(String? v) {
  final s = (v ?? '').trim();
  if (s.startsWith('#')) {
    var hex = s.substring(1);
    if (hex.length == 3) hex = hex.split('').map((c) => '$c$c').join();
    if (hex.length != 6) return null;
    final n = int.tryParse(hex, radix: 16);
    return n == null ? null : Color(0xFF000000 | n);
  }
  final rgb = RegExp(r'rgba?\(([^)]*)\)').firstMatch(s);
  if (rgb != null) {
    final n = [
      for (final x in rgb.group(1)!.split(',')) double.tryParse(x.trim()) ?? 0,
    ];
    if (n.length >= 3) {
      final a = n.length >= 4 ? (n[3] * 255).round().clamp(0, 255) : 255;
      return Color.fromARGB(
        a,
        n[0].round().clamp(0, 255),
        n[1].round().clamp(0, 255),
        n[2].round().clamp(0, 255),
      );
    }
  }
  return switch (s.toLowerCase()) {
    'black' => const Color(0xFF000000),
    'white' => const Color(0xFFFFFFFF),
    'red' => const Color(0xFFFF0000),
    'green' => const Color(0xFF008000),
    'blue' => const Color(0xFF0000FF),
    'orange' => const Color(0xFFFFA500),
    'gray' || 'grey' => const Color(0xFF808080),
    _ => null,
  };
}

/// Only a real address leaves for the browser. A `javascript:` or a `data:` href is drawn as the
/// plain text it is: the rule this whole page stands on is that the admin says something, not that
/// the admin runs something.
String? _href(String attrs) {
  final v = _value(attrs, 'href') ?? '';
  final scheme = (Uri.tryParse(v)?.scheme ?? '').toLowerCase();
  if (scheme == 'http' || scheme == 'https' || scheme == 'mailto' || scheme == 'tg') return v;
  return null;
}
