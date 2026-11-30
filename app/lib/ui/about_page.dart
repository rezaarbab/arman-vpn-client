import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../app_info.dart';
import '../core/admin_api.dart';
import '../core/core_controller.dart';
import '../core/server_pass.dart';
import '../l10n/app_localizations.dart';
import '../platform.dart';
import 'panel_html.dart';
import 'widgets.dart';

/// The versions, the places the app's files are, and whatever the panel wants said here.
///
/// There is no update check here on purpose. A phone's build came from wherever
/// its user got the APK, and the only release feed this code knew was another
/// project's - which could have handed a user someone else's file as "the new
/// version". The build's own commit is in the log page instead.
///
/// The panel's text arrives as HTML and is drawn by [PanelHtml]: the admin is allowed to say
/// something on this page, not to run code on the phone, and not to bring a browser onto it either.
class AboutPage extends StatefulWidget {
  const AboutPage({super.key, required this.core});

  final CoreController core;

  @override
  State<AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends State<AboutPage> {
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
    // The panel wrote this page, so its text leads and scrolls as the page itself. The two version
    // lines stay underneath: "which copy is on this phone" is a fact about the phone, and no
    // delivered text replaces it.
    return ListView(
      padding: pagePadding(context),
      children: [
        if (about == null) PageTitle(l.navAbout),
        if (about != null) ...[
          Panel(
            child: PanelHtml(html: about.html, style: theme.textTheme.bodyLarge),
          ),
          const SizedBox(height: 16),
        ] else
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
