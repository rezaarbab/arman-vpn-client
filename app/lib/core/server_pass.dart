import 'dart:async';

import 'package:flutter/foundation.dart';

import '../app_settings.dart';
import 'ir_bridge.dart';
import 'ir_servers.dart';

/// What one run of the app already knows about the rows, kept in one place so every screen reads
/// the same thing: the measured delays, the countries, the last sessions, the rows it asked about,
/// the identified servers, the marks the person made.
///
/// These used to be statics of the server page, which is why a pass the app itself started had
/// nowhere to put its answers. They are kept for the run rather than per page on purpose: opening
/// Settings and coming back must not blank the flags and the numbers until the reads arrive again
/// a few seconds later.
final Map<String, int> runPing = <String, int>{};
final Map<String, String> runStats = <String, String>{};
final Map<String, String> runCc = <String, String>{};

/// "CC|address" for the rows whose own server was identified.
final Map<String, String> runSrv = <String, String>{};

/// Rows this run already asked about. A country is measured once per run: a row that did not
/// answer is not asked again every time a screen is stood on.
final Set<String> runAsked = <String>{};

/// The rows the person marked, so the marks are there before the phone's answer comes back.
final Set<String> runPins = <String>{};

/// Rows whose delay is being measured right now, so the number on its way shows as on its way.
final Set<String> runBusy = <String>{};

/// The list itself, held for the run: the app reads it at its first frame and the server page
/// shows those same rows instead of asking the library a second time.
final IrServers runServers = IrServers();

/// The row the tunnel dials, as this run last knew it. "" when nobody has chosen.
String runPicked = '';

/// Whether the list has already been asked for the worker's answer in this run - the "first time
/// only" choice needs the memory.
bool runSynced = false;

bool _flagging = false;
bool _pinging = false;

/// Whether a country pass is running, so a button can say so instead of starting a second one.
bool get runFlagging => _flagging;

/// Whether a delay round is running.
bool get runPinging => _pinging;

/// Tells the screens that show the list that a pass filled something in it. The fills happen in
/// this file, whoever started the pass, so a page that joined a pass the app began still repaints.
class RowMarks extends ChangeNotifier {
  void changed() => notifyListeners();
}

final RowMarks rowMarks = RowMarks();

/// Whether the panel's command lets the app run a pass of its own. The two commands - for start,
/// and for the rows this run has never seen - both have to allow it, and a worker that says
/// nothing ("a") leaves the choice with the person's own switch. A button the person presses is
/// never gated: these commands are about what the app does without being asked.
bool allowed(String adm, bool user) => adm == '1' || (adm != '0' && user);

bool autoFlags(AppSettings s) =>
    allowed(IrRowsBridge.adminFlag(IrRowsBridge.adminFlagStart), s.autoFlags) &&
    allowed(IrRowsBridge.adminFlag(IrRowsBridge.adminFlagNew), s.autoFlags);

bool autoPing(AppSettings s) =>
    allowed(IrRowsBridge.adminFlag(IrRowsBridge.adminPingStart), s.autoPing) &&
    allowed(IrRowsBridge.adminFlag(IrRowsBridge.adminPingNew), s.autoPing);

/// [alive] says whether anything is still watching; a pass with nobody left stops between groups.
typedef Alive = bool Function();

/// The rows a pass measures: what a person can actually see, not the whole store. A pass over
/// hundreds of hosts is what made "update" feel like it never finished.
List<String> passIds([int limit = 60]) => [
      for (final r in runServers.rows.take(limit)) r.id,
    ];

/// The store's delays, so a list that was measured earlier does not look unmeasured.
Future<void> loadStoredPings() async {
  try {
    final m = await IrRowsBridge.pingsAll();
    // what a ping round already measured wins over the store
    if (m.isNotEmpty) {
      for (final e in m.entries) {
        runPing.putIfAbsent(e.key, () => e.value);
      }
      rowMarks.changed();
    }
  } catch (_) {}
}

/// What an earlier visit already learned: flags and sessions show at once, before a single probe
/// runs. The delay round carries the country and the exit address too, so this is read again after
/// one - the flags arrive with the numbers, not after them.
Future<void> loadCachedMarks() async {
  try {
    final f = await IrRowsBridge.flagsAll();
    final st = await IrRowsBridge.statsAll();
    for (final e in f.entries) {
      runCc[e.key] = e.value.toLowerCase();
    }
    if (st.isNotEmpty) runStats.addAll(st);
    rowMarks.changed();
  } catch (_) {}
}

/// Each row's last session, so the line is there before anything connects.
Future<void> loadStats() async {
  final ids = [for (final r in runServers.rows.take(400)) r.id];
  if (ids.isEmpty) return;
  try {
    final m = await IrRowsBridge.stats(ids);
    if (m.isNotEmpty) {
      runStats.addAll(m);
      rowMarks.changed();
    }
  } catch (_) {}
}

/// The rows the person marked.
Future<void> loadPins() async {
  try {
    runPins
      ..clear()
      ..addAll(await IrRowsBridge.pins());
    rowMarks.changed();
  } catch (_) {}
}

/// The countries the store does not have, three rows at a time. A country is one short-lived core,
/// so the old one-row-per-tick pass made the last row wait behind every other row on the list.
Future<void> flagPass({required Alive alive, bool force = false, int limit = 60}) async {
  if (_flagging) return;
  _flagging = true;
  try {
    var at = 0;
    final ids = passIds(limit);
    while (at < ids.length) {
      // A country is asked for with the tunnel up as well: the probe core has its own local port
      // and this app's sockets are outside the VPN by choice, so the flags do not stop coming just
      // because one is on.
      if (!alive()) return;
      final chunk = <String>[];
      while (chunk.length < 3 && at < ids.length) {
        final id = ids[at++];
        if (runCc.containsKey(id) || runPing[id] == -1) continue;
        if (!force && runAsked.contains(id)) continue;
        chunk.add(id);
      }
      if (chunk.isEmpty) continue;
      runAsked.addAll(chunk);
      final got = await Future.wait([for (final id in chunk) IrRowsBridge.flag(id)]);
      if (!alive()) return;
      final add = <String, String>{};
      for (var i = 0; i < chunk.length; i++) {
        final cc = got[i];
        if (cc.length == 2) add[chunk[i]] = cc.toLowerCase();
      }
      if (add.isNotEmpty) {
        runCc.addAll(add);
        rowMarks.changed();
      }
    }
  } catch (_) {
    // a page without a flag is still a page of servers
  } finally {
    _flagging = false;
  }
}

/// A real connect timed in C, a few rows at a time so the list fills as it goes.
Future<void> pingPass({required Alive alive, List<String>? only, int limit = 48}) async {
  if (!alive() || _pinging) return;
  _pinging = true;
  rowMarks.changed();
  final ids = only ?? passIds(limit);
  for (var i = 0; i < ids.length; i += 12) {
    if (!alive()) break;
    // three calls at once, on the three probe threads; each does a few rows
    final runs = <Future<Map<String, int>>>[];
    final parts = <List<String>>[];
    for (var k = 0; k < 3; k++) {
      final start = i + k * 4;
      if (start >= ids.length) break;
      final end = start + 4 > ids.length ? ids.length : start + 4;
      parts.add(ids.sublist(start, end));
      runs.add(IrRowsBridge.ping(parts.last));
    }
    runBusy.addAll(parts.expand((p) => p));
    rowMarks.changed();
    for (var j = 0; j < runs.length; j++) {
      try {
        runPing.addAll(await runs[j]);
      } catch (_) {
        // the row keeps its empty slot: nobody measured it, which is not the same as its dying
      }
      // the mark goes away as that group's number arrives, so the list fills row by row instead of
      // all at once at the end
      runBusy.removeAll(parts[j]);
      rowMarks.changed();
      if (!alive()) break;
    }
  }
  // The round carried the country and the exit address with it: read them out of the store.
  await loadCachedMarks();
  _pinging = false;
  rowMarks.changed();
}

Future<void> _pass = Future.value();
bool _running = false;

/// Whether the app's pass over the list is happening right now.
bool get serverPassRunning => _running;

/// The pass this run started, finished or not. A page that needs what it brings - the panel's text
/// for its About page - waits for it instead of reading a store it is about to fill.
Future<void> get serverPassDone => _pass;

/// Read what the phone has, ask the worker when the person's own choice says so, then measure the
/// countries and the delays: the whole pass in one place, run by the app at its first frame and by
/// the server page when it opens.
///
/// Before this it lived in the server page's first frame. The phone's copy opens on Home, so a
/// person who did not walk into that list on purpose had no rows, no flags, no numbers and none of
/// the panel's pages until they did - which is what "the About text never arrives" and "the flag
/// is sometimes not there" both were.
///
/// [now] is the person's own request ("Sync now"): it waits for a pass that is already running and
/// then asks the worker, because the pass that was running may not have asked at all.
Future<void> serverPass(AppSettings settings, {required Alive alive, bool now = false}) async {
  // A pass that is already running is joined, not doubled: the app's start and the page's entry are
  // the same work. "Sync now" is the one that keeps asking, because the pass it waited for may not
  // have asked the worker at all.
  while (_running) {
    await _pass;
    if (!now) return;
  }
  _running = true;
  _pass = _run(settings, alive, now).whenComplete(() => _running = false);
  return _pass;
}

Future<void> _run(AppSettings settings, Alive alive, bool now) async {
  // Reading the library costs no request; the exchange does.
  final cached = loadCachedMarks();
  await runServers.load();
  if (!alive()) return;
  await loadStats();
  if (runPicked.isEmpty) {
    try {
      runPicked = await IrRowsBridge.picked();
    } catch (_) {
      runPicked = '';
    }
  }
  if (runPicked.isEmpty && runServers.rows.isNotEmpty) {
    // a list nobody has chosen from yet dials its first row
    runPicked = runServers.rows.first.id;
    unawaited(IrRowsBridge.pick(runPicked).catchError((Object _) {}));
  }
  await cached;
  // The panel's commands over this list's own behaviour are read before anything is decided: they
  // arrive with the sync and say whether the app may measure on its own.
  await IrRowsBridge.adminFlags();
  // How often opening the list asks the worker is the person's choice in General settings; the
  // first time is the default, and a store with nothing in it is asked whatever it says - a fresh
  // install has nothing to look at until something arrives.
  final mode = settings.syncOnEntry;
  if (now || mode == 2 || (mode == 1 && !runSynced) || runServers.rows.isEmpty) {
    runSynced = true;
    await runServers.refresh();
    if (!alive()) return;
    await loadStats();
    await loadCachedMarks();
  }
  if (autoFlags(settings)) {
    unawaited(flagPass(alive: alive));
  }
  if (autoPing(settings) && runPing.isEmpty) {
    unawaited(pingPass(alive: alive));
  }
}
