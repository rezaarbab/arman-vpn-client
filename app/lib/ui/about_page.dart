import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart' as wf;

import '../app_info.dart';
import '../core/admin_api.dart';
import '../core/core_controller.dart';
import '../core/server_pass.dart';
import '../l10n/app_localizations.dart';
import '../platform.dart';
import 'widgets.dart';

/// The versions, the places the app's files are, and whatever the panel wants said here.
///
/// There is no update check here on purpose. A phone's build came from wherever
/// its user got the APK, and the only release feed this code knew was another
/// project's - which could have handed a user someone else's file as "the new
/// version". The build's own commit is in the log page instead.
///
/// The panel's text arrives as HTML and is rendered with JavaScript off, exactly like the
/// advert: the admin is allowed to say something on this page, not to run code on the phone.
class AboutPage extends StatefulWidget {
  const AboutPage({super.key, required this.core});

  final CoreController core;

  @override
  State<AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends State<AboutPage> {
  wf.WebViewController? _view;
  AdminAbout? _panel;

  @override
  void initState() {
    super.initState();
    if (Platform.isAndroid) _load();
  }

  /// The panel's text, once the app's own pass over the list has had its say.
  ///
  /// That pass is the exchange with the worker, and the text comes back inside it - so a page
  /// opened a second after the app started would show the built-in copy and then change under the
  /// person's feet. Waiting costs nothing once the pass is done, which is the usual case.
  Future<void> _load() async {
    try {
      await serverPassDone;
      final a = await AdminApi.about();
      if (mounted) setState(() => _panel = a);
    } catch (_) {
      // no channel, no panel text: the app's own page is the answer
    }
  }

  /// The admin's HTML inside a page that matches the app, so a plain paragraph does not arrive
  /// black-on-black in a dark theme, and Persian arrives right-aligned by itself.
  String _page(String body) =>
      '<!doctype html><html dir="auto"><head><meta charset="utf-8">'
      '<meta name="viewport" content="width=device-width,initial-scale=1">'
      '<style>body{margin:0;padding:2px;font:15px/1.7 system-ui,sans-serif;'
      '-webkit-text-size-adjust:100%;word-break:break-word}'
      'img{max-width:100%;height:auto;border-radius:8px}'
      'h1,h2,h3{line-height:1.4;margin:14px 0 6px}'
      'a{color:#2f6fdb}</style></head><body>$body</body></html>';

  void _show(AdminAbout about) {
    if (_view != null) return;
    _view = wf.WebViewController()
      ..setJavaScriptMode(wf.JavaScriptMode.disabled)
      ..setBackgroundColor(Colors.transparent)
      ..setNavigationDelegate(
        wf.NavigationDelegate(
          onNavigationRequest: (req) {
            final scheme = Uri.tryParse(req.url)?.scheme ?? '';
            // A link belongs to the browser, not to this page.
            if (scheme == 'http' || scheme == 'https') openUrl(req.url);
            return wf.NavigationDecision.prevent;
          },
        ),
      )
      ..loadHtmlString(_page(about.html), baseUrl: null);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final core = widget.core;
    final status = core.status;
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final about = _panel;
    if (about != null && _view == null) _show(about);
    final view = _view;
    // The panel wrote this page, so the page is its: the text fills the screen and keeps its own
    // scroll, and the versions stay underneath, because "which copy is on this phone" is a fact
    // about the phone and no one else's text replaces it.
    if (about != null && view != null) {
      // The height is worked out here rather than left to "fill what is left", because a web view is
      // an Android surface and a surface is handed the size it must allocate: on a handset that
      // measures this page before it knows its own box, "what is left" is not a number the buffer
      // can be made from. Two bounds that are always real numbers, never zero, never infinite.
      return Padding(
        padding: pagePadding(context),
        child: LayoutBuilder(
          builder: (context, box) {
            final room = box.hasBoundedHeight
                ? box.maxHeight
                : MediaQuery.sizeOf(context).height;
            final tall = (room - 200).clamp(200.0, 4000.0).toDouble();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: tall,
                  child: Panel(
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                    child: wf.WebViewWidget(controller: view),
                  ),
                ),
                const SizedBox(height: 16),
                Panel(
                  child: Column(
                    children: [
                      const AppLogo(size: 44),
                      const SizedBox(height: 8),
                      Text(l.appTitle, style: theme.textTheme.titleMedium),
                      const SizedBox(height: 10),
                      _Line(label: l.appVersionLabel, value: appVersion),
                      const Divider(height: 24),
                      _Line(
                        label: l.coreVersionLabel,
                        value: status?.version ?? '—',
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      );
    }
    return ListView(
      padding: pagePadding(context),
      children: [
        PageTitle(l.navAbout),
        const SizedBox(height: 20),
        Panel(
          child: Column(
            children: [
              const AppLogo(size: 72),
              const SizedBox(height: 10),
              Text(l.appTitle, style: theme.textTheme.titleLarge),
              const SizedBox(height: 4),
              Text(l.unofficialNote, style: muted, textAlign: TextAlign.center),
              const SizedBox(height: 20),
              _Line(label: l.appVersionLabel, value: appVersion),
              const Divider(height: 24),
              _Line(label: l.coreVersionLabel, value: status?.version ?? '—'),
              if (Platform.isAndroid) ...[
                const Divider(height: 24),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l.webDashboard,
                            style: theme.textTheme.titleSmall,
                          ),
                          const SizedBox(height: 2),
                          Text(l.webDashboardHint, style: muted),
                        ],
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => runShowingErrors(
                        context,
                        () async => openUrl('${await core.dashboardLink()}'),
                      ),
                      icon: const Icon(Icons.open_in_new_rounded, size: 18),
                      label: Text(l.webDashboardOpen),
                    ),
                  ],
                ),
              ],
              // The data folder: not on a phone, where it is the app's
              // private storage, which nobody can open.
              if (!Platform.isAndroid &&
                  status != null &&
                  status.dataDir.isNotEmpty) ...[
                const Divider(height: 24),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(l.dataFolder, style: theme.textTheme.titleSmall),
                          const SizedBox(height: 2),
                          Text(
                            status.dataDir,
                            style: muted,
                            textDirection: TextDirection.ltr,
                          ),
                        ],
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: () =>
                          runShowingErrors(context, core.openFolder),
                      icon: const Icon(Icons.folder_open_rounded, size: 18),
                      label: Text(l.openFolder),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(child: Text(label, style: theme.textTheme.titleSmall)),
        Text(
          value,
          style: theme.textTheme.bodyMedium,
          textDirection: TextDirection.ltr,
        ),
      ],
    );
  }
}
