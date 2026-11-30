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
/// A page still has to look like a page, so this draws the markup itself: the tree of elements, the
/// stylesheet read for the classes and tags it styles, boxes with their background, radius, padding
/// and margin, text with its colour, size, weight, alignment and direction, images over https, and
/// links that leave for the browser. What it cannot do is run anything - there is no engine here to
/// run it with, which is a stronger promise than a browser told not to.
///
/// One thing a browser does that this must not: show nothing. A page written against its own dark
/// background and dropped on the app's light card is white text on white - the words are there and
/// nobody sees them. So the background the author asked for is painted, and a colour that would land
/// too close to the surface under it is replaced with one that reads.
class PanelHtml extends StatefulWidget {
  const PanelHtml({super.key, required this.html, this.style, this.linkColor, this.surface});

  final String html;

  /// The paragraph style to write on, so the caller's theme is what shows through.
  final TextStyle? style;

  final Color? linkColor;

  /// What the page sits on - the card or the dialog behind it. Colours chosen against [surface] are
  /// kept; the ones that would vanish on it are not.
  final Color? surface;

  @override
  State<PanelHtml> createState() => _PanelHtmlState();
}

class _PanelHtmlState extends State<PanelHtml> {
  /// The tap handles behind the links, kept so they can be freed: a recognizer left behind by a
  /// replaced widget is a small leak that grows for as long as the page is open.
  final List<TapGestureRecognizer> _held = [];
  late final _Doc _doc = _Doc(widget.html);

  @override
  void dispose() {
    _free();
    super.dispose();
  }

  void _free() {
    for (final r in _held) {
      r.dispose();
    }
    _held.clear();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final base = widget.style ?? theme.textTheme.bodyMedium ?? const TextStyle();
    _free();
    final page = _Draw(
      theme: theme,
      held: _held,
      doc: _doc,
      linkColor: widget.linkColor,
      surface: widget.surface ?? theme.cardColor,
      start: _Text(
        color: base.color ?? theme.colorScheme.onSurface,
        size: base.fontSize ?? 15,
        weight: base.fontWeight,
        rtl: Directionality.of(context) == TextDirection.rtl,
      ),
    );
    final ground = page.ground;
    final body = page.blocks(_doc.root, ground);
    if (body.isEmpty) return const SizedBox.shrink();
    Widget w = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: body);
    // The page's own ground, painted: its colours were chosen against it, and the fallback that
    // keeps them readable is only right when the surface under them is the one they were picked on.
    final b = ground.box;
    if (b.drawn || b.pad != null) {
      w = Container(
        padding: b.pad ?? const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: b.bg,
          borderRadius: BorderRadius.circular(b.radius ?? 14),
          border: b.border == null
              ? null
              : Border.all(
                  color: b.borderColor ?? theme.dividerColor,
                  width: b.border!,
                ),
        ),
        child: w,
      );
    }
    return w;
  }
}

/// ---------------------------------------------------------------------------
/// The document: a tree of elements, and the rules a `<style>` block carried
/// ---------------------------------------------------------------------------

class _El {
  _El(this.tag, this.attrs);

  final String tag;
  final Map<String, String> attrs;
  final List<_El> kids = [];
  String? text;

  bool get isText => text != null;

  List<String> get classes =>
      (attrs['class'] ?? '').split(RegExp(r'\s+')).where((c) => c.isNotEmpty).toList();
}

class _Rule {
  _Rule(this.tag, this.classes, this.props);

  /// null when the selector named only classes.
  final String? tag;
  final List<String> classes;
  final Map<String, String> props;

  bool matches(_El e) {
    if (tag == null && classes.isEmpty) return false;
    if (tag != null && tag != e.tag) return false;
    if (classes.isEmpty) return true;
    final have = e.classes;
    return classes.every(have.contains);
  }
}

class _Doc {
  _Doc(String src) {
    var s = _strip(src);
    // A page whose markup arrived escaped - pasted from something that escaped it, or saved twice -
    // has no '<' for the scanner to find, and would otherwise be printed as the code it is.
    if (!s.contains('<') && s.contains('&lt;')) s = _strip(_words(s));
    s = _takeStyles(s, rules, page);
    s = _dropUnrendered(s);
    _build(s);
  }

  final _El root = _El('root', const {});
  final List<_Rule> rules = [];

  /// What `body`, `html` or `*` asked for: the page's own ground, not any one element's.
  final Map<String, String> page = {};

  void _build(String s) {
    final stack = <_El>[root];
    var at = 0;
    for (final m in _tag.allMatches(s)) {
      if (m.start > at) _say(stack.last, s.substring(at, m.start));
      at = m.end;
      final closing = m.group(1) == '/';
      final name = m.group(2)!.toLowerCase();
      if (closing) {
        // The nearest open element of that name: a page with an unclosed <div> must still end up
        // with the shape the admin meant, not swallow the rest of the document.
        for (var i = stack.length - 1; i > 0; i--) {
          if (stack[i].tag == name) {
            stack.removeRange(i, stack.length);
            break;
          }
        }
        continue;
      }
      final el = _El(name, _attrs(m.group(3) ?? ''));
      stack.last.kids.add(el);
      if (!_void.contains(name)) stack.add(el);
    }
    if (at < s.length) _say(stack.last, s.substring(at));
  }

  void _say(_El into, String raw) {
    final t = _words(raw);
    if (t.isEmpty) return;
    into.kids.add(_El('#text', const {})..text = t);
  }
}

/// ---------------------------------------------------------------------------
/// What a piece of the page looks like
/// ---------------------------------------------------------------------------

class _Text {
  const _Text({
    this.color,
    this.size,
    this.weight,
    this.italic = false,
    this.underline = false,
    this.align,
    this.rtl = false,
    this.opacity,
    this.height,
  });

  final Color? color;
  final double? size;
  final FontWeight? weight;
  final bool italic;
  final bool underline;
  final TextAlign? align;
  final bool rtl;
  final double? opacity;
  final double? height;

  /// The colour as written, with its own opacity: what it lands on is decided later.
  Color? get ink =>
      color == null || opacity == null ? color : color!.withValues(alpha: color!.a * opacity!);

  TextStyle style() => TextStyle(
        color: ink,
        fontSize: size,
        fontWeight: weight,
        fontStyle: italic ? FontStyle.italic : FontStyle.normal,
        decoration: underline ? TextDecoration.underline : null,
        height: height,
      );

  /// The style as it will actually read on [under]: kept when it reads, replaced when it would be
  /// invisible.
  TextStyle styleOn(Color under) {
    final c = ink;
    if (c == null) return style();
    return style().copyWith(color: _legible(c, under));
  }

  _Text css(Map<String, String> p) => p.isEmpty
      ? this
      : _Text(
          color: _color(p['color']) ?? color,
          size: _px(p['font-size']) ?? size,
          weight: _weight(p['font-weight']) ?? weight,
          italic: p.containsKey('font-style') ? p['font-style'] == 'italic' : italic,
          underline: p.containsKey('text-decoration')
              ? (p['text-decoration'] ?? '').contains('underline')
              : underline,
          align: _align(p['text-align']) ?? align,
          rtl: p.containsKey('direction') ? p['direction'] == 'rtl' : rtl,
          opacity: _num(p['opacity']) ?? opacity,
          height: _num(p['line-height']) ?? height,
        );
}

class _Box {
  const _Box({this.bg, this.radius, this.pad, this.margin, this.border, this.borderColor});

  final Color? bg;
  final double? radius;
  final EdgeInsets? pad;
  final EdgeInsets? margin;
  final double? border;
  final Color? borderColor;

  bool get drawn => bg != null || radius != null || border != null;

  /// What the text inside this box really sits on: a translucent background is painted over what is
  /// under it, and the colour that comes out is the one the next colour has to read against.
  Color over(Color under) => bg == null ? under : Color.alphaBlend(bg!, under);

  _Box css(Map<String, String> p) => p.isEmpty
      ? this
      : _Box(
          bg: _color(p['background-color']) ?? _color(p['background']) ?? bg,
          radius: _px(p['border-radius']) ?? radius,
          pad: _edges(p['padding']) ?? pad,
          margin: _edges(p['margin']) ?? margin,
          border: _borderWidth(p['border']) ?? border,
          borderColor: _borderColor(p['border']) ?? borderColor,
        );
}

class _Look {
  const _Look(this.text, this.box, this.surface);

  final _Text text;
  final _Box box;

  /// The colour behind this element's own text.
  final Color surface;
}

/// ---------------------------------------------------------------------------
/// Drawing
/// ---------------------------------------------------------------------------

class _Draw {
  _Draw({
    required this.theme,
    required this.held,
    required this.doc,
    required this.start,
    required this.surface,
    this.linkColor,
  });

  final ThemeData theme;
  final List<TapGestureRecognizer> held;
  final _Doc doc;
  final _Text start;
  final Color surface;
  final Color? linkColor;

  /// The page's ground: the app's card, then what `body` asked for - its background included, which
  /// is the surface every colour in the page was chosen against.
  _Look get ground {
    final b = const _Box().css(doc.page);
    return _Look(start.css(doc.page), b, b.over(surface));
  }

  /// The rules that match, then the element's own style attribute: what the admin wrote on the tag
  /// itself wins, which is what a browser does too.
  _Look look(_El el, _Look parent) {
    var t = parent.text;
    var b = const _Box();
    for (final r in doc.rules) {
      if (r.matches(el)) {
        t = t.css(r.props);
        b = b.css(r.props);
      }
    }
    final own = _props(el.attrs['style'] ?? '');
    if (own.isNotEmpty) {
      t = t.css(own);
      b = b.css(own);
    }
    final heading = _heading(el.tag);
    if (heading > 0) {
      final size = t.size ??
          (parent.text.size ?? start.size ?? 15) *
              (heading == 1 ? 1.6 : heading == 2 ? 1.35 : 1.15);
      t = _Text(
        color: t.color,
        size: size,
        weight: t.weight ?? FontWeight.w700,
        italic: t.italic,
        underline: t.underline,
        align: t.align,
        rtl: t.rtl,
        opacity: t.opacity,
        height: t.height ?? 1.3,
      );
    }
    return _Look(t, b, b.over(parent.surface));
  }

  static int _heading(String tag) => switch (tag) {
        'h1' => 1,
        'h2' => 2,
        'h3' || 'h4' || 'h5' || 'h6' => 3,
        _ => 0,
      };

  /// The blocks under [el]: runs of inline content become paragraphs, block children become boxes.
  List<Widget> blocks(_El el, _Look look0) {
    final out = <Widget>[];
    final run = <InlineSpan>[];
    final plain = look0.text.styleOn(look0.surface);

    void flush() {
      if (run.isEmpty) return;
      final spans = List<InlineSpan>.from(run);
      run.clear();
      if (!spans.any((s) => s.toPlainText().trim().isNotEmpty)) return;
      out.add(_para(spans, look0));
    }

    for (final k in el.kids) {
      if (k.isText) {
        run.add(TextSpan(text: k.text, style: plain));
        continue;
      }
      if (k.tag == 'br') {
        run.add(TextSpan(text: '\n', style: plain));
        continue;
      }
      final child = look(k, look0);
      if (_inline.contains(k.tag)) {
        run.add(_inlineSpan(k, child));
        continue;
      }
      flush();
      if (k.tag == 'hr') {
        out.add(_rule(child));
      } else if (k.tag == 'img') {
        out.add(_image(k, child));
      } else if (k.tag == 'table') {
        out.add(_table(k, child));
      } else if (k.tag == 'li') {
        out.add(_item(k, child));
      } else if (k.tag == 'ul' || k.tag == 'ol' || _transparent.contains(k.tag)) {
        // A list is only a wrapper: its items carry the spacing and the boxes.
        out.addAll(blocks(k, child));
      } else {
        out.add(_box(k, child));
      }
    }
    flush();
    return out;
  }

  Widget _para(List<InlineSpan> spans, _Look look) => Padding(
        padding: const EdgeInsets.only(top: 2, bottom: 8),
        child: Text.rich(
          TextSpan(children: spans),
          textAlign: look.text.align ?? TextAlign.start,
          textDirection: look.text.rtl ? TextDirection.rtl : TextDirection.ltr,
        ),
      );

  /// A block with its own box: background, radius, border, padding, margin - what makes a page look
  /// like a page rather than a document.
  Widget _box(_El el, _Look child) {
    final kids = blocks(el, child);
    if (kids.isEmpty) return const SizedBox.shrink();
    final b = child.box;
    Widget w = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: kids);
    if (b.drawn || b.pad != null) {
      w = Container(
        padding: b.pad ?? (b.drawn ? const EdgeInsets.all(14) : null),
        decoration: BoxDecoration(
          color: b.bg,
          borderRadius: b.radius == null ? null : BorderRadius.circular(b.radius!),
          border: b.border == null
              ? null
              : Border.all(color: b.borderColor ?? theme.dividerColor, width: b.border!),
        ),
        child: w,
      );
    }
    if (b.margin != null) w = Padding(padding: b.margin!, child: w);
    return w;
  }

  Widget _item(_El el, _Look child) {
    final on = child.text.styleOn(child.surface);
    final spans = <InlineSpan>[TextSpan(text: '•  ', style: on)];
    for (final k in el.kids) {
      if (k.isText) {
        spans.add(TextSpan(text: k.text, style: on));
      } else if (k.tag == 'br') {
        spans.add(TextSpan(text: '\n', style: on));
      } else if (_inline.contains(k.tag)) {
        spans.add(_inlineSpan(k, look(k, child)));
      } else {
        spans.add(TextSpan(text: _text(k), style: on));
      }
    }
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 8, end: 8, top: 2, bottom: 2),
      child: Text.rich(
        TextSpan(children: spans),
        textAlign: child.text.align ?? TextAlign.start,
        textDirection: child.text.rtl ? TextDirection.rtl : TextDirection.ltr,
      ),
    );
  }

  Widget _rule(_Look child) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Divider(
          color: child.box.borderColor ?? theme.dividerColor,
          height: 1,
          thickness: child.box.border ?? 1,
        ),
      );

  Widget _image(_El el, _Look child) {
    final src = el.attrs['src'] ?? '';
    final scheme = (Uri.tryParse(src)?.scheme ?? '').toLowerCase();
    if (scheme != 'http' && scheme != 'https') return const SizedBox.shrink();
    final width = _px(el.attrs['width']);
    return Padding(
      padding: child.box.margin ?? const EdgeInsets.symmetric(vertical: 8),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(child.box.radius ?? 10),
        child: Image.network(
          src,
          width: width,
          fit: width == null ? BoxFit.cover : BoxFit.contain,
          errorBuilder: (_, __, ___) => const SizedBox.shrink(),
        ),
      ),
    );
  }

  Widget _table(_El el, _Look child) {
    final rows = <Widget>[];
    for (final tr in _down(el, 'tr')) {
      final cells = <Widget>[];
      for (final td in tr.kids.where((k) => k.tag == 'td' || k.tag == 'th')) {
        final own = look(td, child);
        cells.add(Expanded(
          child: Container(
            padding: own.box.pad ?? const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            decoration: BoxDecoration(color: own.box.bg),
            child: Text(
              _text(td),
              textAlign: own.text.align ?? TextAlign.center,
              textDirection: own.text.rtl ? TextDirection.rtl : TextDirection.ltr,
              style: own.text.styleOn(own.surface).copyWith(
                fontWeight: td.tag == 'th' ? FontWeight.w700 : own.text.weight,
              ),
            ),
          ),
        ));
      }
      if (cells.isNotEmpty) {
        rows.add(Row(crossAxisAlignment: CrossAxisAlignment.start, children: cells));
      }
    }
    if (rows.isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows);
  }

  InlineSpan _inlineSpan(_El el, _Look child) {
    final on = child.text.styleOn(child.surface);
    final spans = <InlineSpan>[];
    for (final k in el.kids) {
      if (k.isText) {
        spans.add(TextSpan(text: k.text, style: on));
      } else if (k.tag == 'br') {
        spans.add(TextSpan(text: '\n', style: on));
      } else if (_inline.contains(k.tag)) {
        spans.add(_inlineSpan(k, look(k, child)));
      } else {
        spans.add(TextSpan(text: _text(k), style: on));
      }
    }
    final href = el.tag == 'a' ? _href(el.attrs['href'] ?? '') : null;
    if (href == null) return TextSpan(children: spans, style: on);
    final tap = TapGestureRecognizer()..onTap = () => openUrl(href);
    held.add(tap);
    return TextSpan(
      children: spans,
      style: on.copyWith(
        color: _legible(linkColor ?? theme.colorScheme.primary, child.surface),
        decoration: TextDecoration.underline,
      ),
      recognizer: tap,
    );
  }
}

/// ---------------------------------------------------------------------------
/// The reading of the markup
/// ---------------------------------------------------------------------------

/// A colour that would disappear on the surface under it is not the admin's message, it is an empty
/// page. The colour is kept whenever it reads; when it would not, the ink of that surface is used -
/// dark on a light ground, light on a dark one.
Color _legible(Color ink, Color surface) {
  final laid = Color.alphaBlend(ink, surface);
  if ((laid.computeLuminance() - surface.computeLuminance()).abs() >= 0.22) return ink;
  return surface.computeLuminance() > 0.5 ? const Color(0xFF101418) : const Color(0xFFF2F5FA);
}

final RegExp _tag = RegExp(
  r'''<(/?)([a-zA-Z][a-zA-Z0-9]*)((?:"[^"]*"|'[^']*'|[^"'<>])*)>''',
);

final RegExp _attr = RegExp(
  r'''([a-zA-Z-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))''',
);

const _void = {'br', 'hr', 'img', 'input', 'meta', 'link'};

const _inline = {
  'b', 'strong', 'i', 'em', 'u', 's', 'strike', 'a', 'span', 'font', 'small',
  'label', 'code', 'mark', 'sub', 'sup', 'cite', 'q', 'big', 'abbr', 'time',
};

/// Wrappers that add no box of their own: their children keep laying out, so a `<body>` or a
/// `<section>` with nothing written on it does not put a frame around the whole page.
const _transparent = {'root', 'html', 'body', 'section', 'article', 'main', 'nav', 'aside', 'figure'};

/// Cut with everything inside them. A script has no meaning here, and a frame, a form or a canvas is
/// exactly the thing that would bring a browser back into the page.
const _unrendered = {
  'script', 'style', 'head', 'noscript', 'iframe', 'object', 'embed', 'form',
  'svg', 'canvas', 'video', 'audio', 'button', 'select', 'textarea',
};

/// A comment and a doctype are not words: the scanner only knows elements, so a page written with
/// `<!DOCTYPE html>` and `<!-- ===== هدر ===== -->` would show its own notes to the reader.
String _strip(String s) => s
    .replaceAll(RegExp(r'<!--[\s\S]*?(?:-->|$)'), '')
    .replaceAll(RegExp(r'<[!?][^>]*>?'), '');

/// Takes every `<style>` block out of the markup and leaves its rules behind: the classes the admin
/// wrote are the page's look, and without this a card whose background is in CSS arrives as plain text.
String _takeStyles(String s, List<_Rule> into, Map<String, String> page) =>
    s.replaceAllMapped(
      RegExp(r'<style[^>]*>([\s\S]*?)</style>', caseSensitive: false),
      (m) {
        into.addAll(_rules(m.group(1) ?? '', page));
        return '';
      },
    );

String _dropUnrendered(String s) {
  for (final t in _unrendered) {
    s = s.replaceAll(RegExp('<$t[^>]*>[\\s\\S]*?</$t>', caseSensitive: false), '');
    s = s.replaceAll(RegExp('<$t[^>]*/?>', caseSensitive: false), '');
  }
  return s;
}

List<_Rule> _rules(String css, Map<String, String> page) {
  final out = <_Rule>[];
  for (final m in RegExp(r'([^{}]+)\{([^{}]*)\}').allMatches(css)) {
    final props = _props(m.group(2) ?? '');
    if (props.isEmpty) continue;
    for (final part in (m.group(1) ?? '').split(',')) {
      final sel = part.trim();
      if (sel.isEmpty) continue;
      if (sel == 'body' || sel == 'html' || sel == '*') {
        page.addAll(props);
        continue;
      }
      // A descendant selector (`.stats span`) is answered by its last simple part: these pages are
      // small, and the alternative is a selector engine.
      final last = sel.split(RegExp(r'[\s>+~]')).where((x) => x.isNotEmpty).last;
      final m2 = RegExp(r'^([a-zA-Z][a-zA-Z0-9-]*)?((?:\.[a-zA-Z0-9_-]+)*)$').firstMatch(last);
      if (m2 == null) continue;
      out.add(
        _Rule(
          m2.group(1)?.toLowerCase(),
          (m2.group(2) ?? '').split('.').where((c) => c.isNotEmpty).toList(),
          props,
        ),
      );
    }
  }
  return out;
}

Map<String, String> _attrs(String s) {
  final out = <String, String>{};
  for (final m in _attr.allMatches(s)) {
    out[m.group(1)!.toLowerCase()] = _one(m);
  }
  return out;
}

Map<String, String> _props(String s) {
  final out = <String, String>{};
  for (final part in s.split(';')) {
    final at = part.indexOf(':');
    if (at <= 0) continue;
    out[part.substring(0, at).trim().toLowerCase()] = part.substring(at + 1).trim();
  }
  return out;
}

String _one(RegExpMatch m) => m.group(2) ?? m.group(3) ?? m.group(4) ?? '';

String _text(_El el) {
  final b = StringBuffer();
  void walk(_El e) {
    if (e.isText) {
      b.write(e.text);
      return;
    }
    if (e.tag == 'br') b.write('\n');
    for (final k in e.kids) {
      walk(k);
    }
  }

  walk(el);
  return b.toString().trim();
}

List<_El> _down(_El el, String tag) {
  final out = <_El>[];
  void walk(_El e) {
    for (final k in e.kids) {
      if (k.tag == tag) out.add(k);
      walk(k);
    }
  }

  walk(el);
  return out;
}

/// Entities a plain paragraph needs, and the whitespace between tags collapsed into one space,
/// which is what HTML means by it.
String _words(String s) => s
    .replaceAll('&nbsp;', ' ')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'")
    .replaceAll('&amp;', '&')
    .replaceAll(RegExp(r'[ \t\r\n]+'), ' ');

double? _num(String? v) => double.tryParse((v ?? '').trim());

double? _px(String? v) {
  final s = (v ?? '').trim();
  final n = double.tryParse(s.endsWith('px') ? s.substring(0, s.length - 2).trim() : s);
  if (n == null || n < 0 || n > 96) return null;
  return n;
}

FontWeight? _weight(String? v) {
  final s = (v ?? '').trim().toLowerCase();
  return switch (s) {
    'bold' || '700' || '800' || '900' => FontWeight.w700,
    '600' => FontWeight.w600,
    '500' => FontWeight.w500,
    '300' || 'light' => FontWeight.w300,
    'normal' || '400' => FontWeight.w400,
    _ => null,
  };
}

TextAlign? _align(String? v) => switch ((v ?? '').trim()) {
      'center' => TextAlign.center,
      'right' => TextAlign.end,
      'left' => TextAlign.start,
      'justify' => TextAlign.justify,
      _ => null,
    };

/// `padding: 10px 20px` and its four-value form, in the order CSS writes them.
EdgeInsets? _edges(String? v) {
  final parts = (v ?? '').trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
  if (parts.isEmpty || parts.length > 4) return null;
  final n = [for (final p in parts) _px(p)];
  if (n.any((x) => x == null)) return null;
  final top = n[0]!;
  final right = n.length > 1 ? n[1]! : top;
  final bottom = n.length > 2 ? n[2]! : top;
  final left = n.length > 3 ? n[3]! : right;
  return EdgeInsets.fromLTRB(left, top, right, bottom);
}

double? _borderWidth(String? v) {
  final s = (v ?? '').trim();
  if (s.isEmpty || s == 'none') return null;
  for (final part in s.split(' ')) {
    final n = _px(part);
    if (n != null) return n;
  }
  return 1;
}

Color? _borderColor(String? v) {
  for (final part in (v ?? '').split(' ')) {
    final c = _color(part);
    if (c != null) return c;
  }
  return null;
}

Color? _color(String? v) {
  final s = (v ?? '').trim();
  if (s.isEmpty) return null;
  if (s.startsWith('#')) {
    var hex = s.substring(1);
    if (hex.length == 3) hex = hex.split('').map((c) => '$c$c').join();
    if (hex.length == 8) {
      // CSS writes #rrggbbaa; Flutter's Color wants the alpha first.
      final rgb = int.tryParse(hex.substring(0, 6), radix: 16);
      final a = int.tryParse(hex.substring(6), radix: 16);
      return (rgb == null || a == null) ? null : Color((a << 24) | rgb);
    }
    if (hex.length != 6) return null;
    final n = int.tryParse(hex, radix: 16);
    return n == null ? null : Color(0xFF000000 | n);
  }
  final rgb = RegExp(r'rgba?\(([^)]*)\)').firstMatch(s);
  if (rgb != null) {
    final n = [
      for (final x in rgb.group(1)!.split(',')) double.tryParse(x.trim()) ?? -1,
    ];
    if (n.length < 3 || n.any((x) => x < 0)) return null;
    // `rgb(1, 2, 3)` is bytes; `rgba(.2,.4,.6,.5)` is fractions. The values say which.
    final fraction = n[0] <= 1 && n[1] <= 1 && n[2] <= 1;
    int ch(double x) => (fraction ? x * 255 : x).round().clamp(0, 255);
    final a = n.length >= 4 ? (n[3] <= 1 ? n[3] * 255 : n[3]).round().clamp(0, 255) : 255;
    return Color.fromARGB(a, ch(n[0]), ch(n[1]), ch(n[2]));
  }
  return switch (s.toLowerCase()) {
    'black' => const Color(0xFF000000),
    'white' => const Color(0xFFFFFFFF),
    'red' => const Color(0xFFFF0000),
    'green' => const Color(0xFF008000),
    'blue' => const Color(0xFF0000FF),
    'orange' => const Color(0xFFFFA500),
    'yellow' => const Color(0xFFFFFF00),
    'purple' => const Color(0xFF800080),
    'gray' || 'grey' => const Color(0xFF808080),
    'transparent' => const Color(0x00000000),
    _ => null,
  };
}

/// Only a real address leaves for the browser. A `javascript:` or a `data:` href is drawn as the
/// plain text it is: the rule this page stands on is that the admin says something, not that the
/// admin runs something.
String? _href(String v) {
  final s = v.trim();
  final scheme = (Uri.tryParse(s)?.scheme ?? '').toLowerCase();
  if (scheme == 'http' || scheme == 'https' || scheme == 'mailto' || scheme == 'tg') return s;
  return null;
}
