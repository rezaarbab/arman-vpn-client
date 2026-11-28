import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart' as wf;

import '../app_info.dart';
import '../core/admin_api.dart';
import '../core/core_controller.dart';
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
    // The Android web view only: the computer's copy uses a different plugin, and the panel's
    // text is not worth a second renderer.
    if (Platform.isAndroid) {
      AdminApi.about().then((a) {
        if (mounted) setState(() => _panel = a);
      }).catchError((_) {});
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
    return ListView(
      padding: pagePadding(context),
      children: [
        PageTitle(l.navAbout),
        const SizedBox(height: 20),
        if (about != null && view != null) ...[
          Panel(
            // The text is the admin's and can be any length, so it keeps its own scroll rather
            // than pushing the versions off a screen the app does not control.
            child: SizedBox(height: 380, child: wf.WebViewWidget(controller: view)),
          ),
          const SizedBox(height: 16),
        ],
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
