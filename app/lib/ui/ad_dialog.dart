import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../core/admin_api.dart';
import 'panel_html.dart';

/// The panel's advert, shown the way the panel described it: its HTML, its
/// seconds before the close button frees itself, and - if it asked for that -
/// only while the tunnel is up.
///
/// The HTML is drawn by the app, not by a browser: an advert is allowed to say something and to
/// hand a link to the browser, not to run code on someone's phone, and not to bring a web view -
/// with its own surface - onto a screen the person is trying to use.
class AdminAdDialog extends StatefulWidget {
  const AdminAdDialog({super.key, required this.ad});

  final AdminAd ad;

  @override
  State<AdminAdDialog> createState() => _AdminAdDialogState();
}

class _AdminAdDialogState extends State<AdminAdDialog> {
  Timer? _tick;
  int _left = 0;

  @override
  void initState() {
    super.initState();
    _left = widget.ad.secs < 0 ? 0 : widget.ad.secs;
    if (_left > 0) {
      _tick = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        setState(() {
          _left -= 1;
          if (_left <= 0) _tick?.cancel();
        });
      });
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      content: SizedBox(
        width: 420,
        height: 360,
        child: SingleChildScrollView(
          // The dialog's own background is what the advert's colours were chosen against, so it is
          // the surface the page is read on - and what an unreadable colour is corrected against.
          child: PanelHtml(html: widget.ad.html, surface: theme.dialogBackgroundColor),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _left > 0 ? null : () => Navigator.pop(context),
          child: Text(_left > 0 ? 'Close ($_left)' : 'Close'),
        ),
      ],
    );
  }
}

/// Shows the advert once per app run per id, and only when the panel's own
/// condition is met; the receipt goes back so the counter is honest.
///
/// It asks the phone for the advert itself, because the app is never told when
/// a sync finished: the panel's advert arrives inside one, and the moment to
/// notice it is the next time this page is stood on or the tunnel changes.
class AdGate extends StatefulWidget {
  const AdGate({super.key, required this.connected, required this.stand});

  final bool connected;

  /// Whatever changes when the person moves around the app - a reason to look
  /// again, since nothing announces a finished sync.
  final Object? stand;

  @override
  State<AdGate> createState() => _AdGateState();
}

class _AdGateState extends State<AdGate> {
  /// Shown ids for this process. A person who closed an advert must not be
  /// handed it again because they opened Settings and came back.
  static final _shown = <String>{};

  AdminAd? _ad;
  bool _asking = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybe());
  }

  @override
  void didUpdateWidget(AdGate old) {
    super.didUpdateWidget(old);
    if (widget.connected != old.connected || widget.stand != old.stand) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _maybe());
    }
  }

  Future<void> _maybe() async {
    if (!mounted) return;
    if (_ad == null && !_asking) {
      _asking = true;
      try {
        final bundle = await AdminApi.load();
        _ad = bundle.ad;
      } catch (_) {
        // no channel, no advert: a phone with no gate is a phone with nothing
        // to say, and the page must not care
      }
      _asking = false;
    }
    _try();
  }

  void _try() {
    final ad = _ad;
    if (!mounted || ad == null || !ad.worthShowing) return;
    if (_shown.contains(ad.id)) return;
    // The Android web view only. The computer's copy uses a different plugin,
    // and an advert is not worth a second renderer.
    if (!Platform.isAndroid) return;
    // "after the VPN" means exactly that: a phone that is not connected is
    // left alone, and the panel's counter is not spent on a show it refused.
    if (ad.after && !widget.connected) return;
    _shown.add(ad.id);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AdminAdDialog(ad: ad),
    ).then((_) => AdminApi.seen('ad', ad.id));
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
