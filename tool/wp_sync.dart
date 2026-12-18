// Syncs the gitignored php-api/ folder to the DriveLife WordPress staging
// server over SSH, uploading only the files that changed since the last
// upload.
//
// Run from the repo root (Git Bash on Windows, so `ssh drivelife-wp` works):
//
//   dart run tool/wp_sync.dart          opens the GUI in your browser
//   dart run tool/wp_sync.dart status   lists local changes (no server contact)
//   dart run tool/wp_sync.dart check    same, plus the server's modified dates
//   dart run tool/wp_sync.dart backup   downloads a copy of the server folders
//   dart run tool/wp_sync.dart push     backs up, then uploads changed files
//                                       (asks first; --yes skips, --dry-run
//                                       only lists)
//   dart run tool/wp_sync.dart doctor   tests each ssh on this computer
//
// HOW "CHANGED" IS DECIDED
//
// Every upload records a hash of each file it sent in .wp-sync/state.json
// (gitignored). A file is changed when its hash differs from that record,
// so it does not matter what edited it or whether its date moved. Until a
// folder's first upload, every file counts as new.
//
// SAFETY
//
// - Only the folders in [mappings] are ever read or written on the server.
// - Nothing on the server is ever deleted. A file deleted locally is listed
//   but left on the server.
// - Before any upload, the server copies of the files about to be
//   overwritten are downloaded to .wp-sync/backups/<time>-push/.
// - The server's dates are fetched only by `check` (the GUI's "Check server
//   dates" button), never as a side effect of opening the tool.
// - The first upload of a folder is refused until `backup` has saved a full
//   copy of the server folders.
//
// To restore a backup, extract it over the folder on the server, e.g.:
//   ssh drivelife-wp "tar -xzf - -C public_html/wp-content/themes/cc2022" \
//     < .wp-sync/backups/<time>-full/lib.tar.gz

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// One local folder and the server folder it is uploaded to.
class Mapping {
  const Mapping({
    required this.id,
    required this.label,
    required this.local,
    required this.remote,
    this.exclude = const [],
  });

  /// Short key used in state, backups and the GUI.
  final String id;
  final String label;

  /// Local folder, relative to the repo root, '/'-separated.
  final String local;

  /// Server folder, relative to the SSH user's home folder.
  final String remote;

  /// '/'-terminated path prefixes, relative to [local], never uploaded.
  final List<String> exclude;
}

const mappings = [
  Mapping(
    id: 'lib',
    label: 'Theme API (cc2022/lib)',
    local: 'php-api',
    remote: 'public_html/wp-content/themes/cc2022/lib',
    // tools/dataadmin-app has its own destination below; the rest of
    // tools/ is local-only.
    exclude: ['tools/'],
  ),
  Mapping(
    id: 'dataadmin',
    label: 'Data admin app',
    local: 'php-api/tools/dataadmin-app',
    remote: 'public_html/dataadmin/app',
  ),
];

const _ignoredNames = {'.DS_Store', 'Thumbs.db', 'desktop.ini'};
const _ignoredDirs = {'.git', '.idea', '.vscode', 'node_modules'};
const _stateDir = '.wp-sync';

class WpSyncException implements Exception {
  WpSyncException(this.message);
  final String message;
  @override
  String toString() => message;
}

class LocalFile {
  LocalFile(this.rel, this.hash, this.size, this.modified);
  final String rel;
  final String hash;
  final int size;
  final DateTime modified;
}

class RemoteFile {
  RemoteFile(this.mtime, this.size);

  /// Seconds since the epoch.
  final double mtime;
  final int size;
}

/// What a running operation is doing: feeds the GUI's progress bar and
/// the CLI's progress line, and lets the GUI cancel it.
class Progress {
  Progress(this.name, {this.onLog, this.onChange});

  final String name;
  final void Function(String line)? onLog;
  final void Function(Progress p)? onChange;
  final DateTime started = DateTime.now();
  DateTime lastActivity = DateTime.now();
  final List<String> log = [];
  String phase = 'Starting';
  int done = 0;

  /// Expected bytes for the current step, when known.
  int? total;
  bool running = true;
  DateTime? ended;
  bool cancelled = false;
  String? error;

  /// The ssh process of the current step, killed by [cancel].
  Process? process;

  void say(String line) {
    log.add(line);
    touch();
    onLog?.call(line);
  }

  void step(String phase, {int? total}) {
    this.phase = phase;
    this.total = total;
    done = 0;
    say('$phase ...');
  }

  void touch() => lastActivity = DateTime.now();

  void advance(int bytes) {
    done += bytes;
    touch();
    onChange?.call(this);
  }

  void cancel() {
    cancelled = true;
    process?.kill();
  }

  void checkCancelled() {
    if (cancelled) throw WpSyncException('Cancelled.');
  }

  Map<String, dynamic> toJson() {
    final now = ended ?? DateTime.now();
    return {
      'name': name,
      'phase': phase,
      'done': done,
      'total': total,
      'running': running,
      'cancelled': cancelled,
      'error': error,
      'elapsedMs': now.difference(started).inMilliseconds,
      'idleMs': DateTime.now().difference(lastActivity).inMilliseconds,
      'log': log,
    };
  }
}

class _RunResult {
  _RunResult({
    required this.code,
    required this.out,
    required this.err,
    required this.stalled,
    required this.pipeLeftOpen,
    required this.took,
  });
  final int code;
  final Uint8List out;
  final List<String> err;
  final bool stalled;
  final bool pipeLeftOpen;
  final Duration took;
}

/// One file's row in the status table.
class Row {
  Row(this.mapping, this.rel);
  final Mapping mapping;
  final String rel;

  /// added | modified | deleted | unchanged
  String change = 'unchanged';
  LocalFile? local;
  Map<String, dynamic>? record;
  RemoteFile? server;

  /// Whether the server listing for this row's folder is current.
  bool serverChecked = false;
  String? warning;

  bool get uploadable => change == 'added' || change == 'modified';

  Map<String, dynamic> toJson() => {
    'mapping': mapping.id,
    'rel': rel,
    'change': change,
    'uploadable': uploadable,
    'size': local?.size,
    'localModified': local?.modified.millisecondsSinceEpoch,
    'uploadedAt': record?['uploadedAt'],
    'serverModified': server == null ? null : (server!.mtime * 1000).round(),
    'serverSize': server?.size,
    'serverChecked': serverChecked,
    'warning': warning,
  };
}

class WpSync {
  WpSync({String? host, String? sshExe})
    : host = host ?? Platform.environment['WP_SYNC_HOST'] ?? 'drivelife-wp',
      sshExe = sshExe ?? Platform.environment['WP_SYNC_SSH'] ?? 'ssh' {
    if (!File('pubspec.yaml').existsSync() ||
        !Directory('php-api').existsSync()) {
      throw WpSyncException(
        'Run this from the repo root (the folder with pubspec.yaml and php-api/).',
      );
    }
    _loadState();
  }

  final String host;
  final String sshExe;

  /// The ssh program actually started, resolved once from PATH and logged,
  /// because Windows can have several (Git's and its own).
  String? _sshPath;

  /// Silence after which an ssh step is killed instead of waiting forever.
  static const stallLimit = Duration(seconds: 60);

  Future<String> _resolveSsh(Progress p) async {
    if (_sshPath != null) return _sshPath!;
    var path = sshExe;
    // Started from this tool, Git for Windows' ssh hangs once a command's
    // output passes a few KB (seen with `doctor`), while Windows' own
    // OpenSSH works and reads the same ~/.ssh/config. Prefer it unless
    // WP_SYNC_SSH says otherwise.
    const winSsh = r'C:\Windows\System32\OpenSSH\ssh.exe';
    if (Platform.isWindows &&
        Platform.environment['WP_SYNC_SSH'] == null &&
        File(winSsh).existsSync()) {
      path = winSsh;
    } else if (!sshExe.contains('/') && !sshExe.contains(r'\')) {
      try {
        final r = await Process.run(Platform.isWindows ? 'where' : 'which', [
          sshExe,
        ]);
        final first = const LineSplitter()
            .convert('${r.stdout}')
            .map((l) => l.trim())
            .firstWhere((l) => l.isNotEmpty, orElse: () => '');
        if (r.exitCode == 0 && first.isNotEmpty) path = first;
      } on Object {
        // Fall back to the bare name.
      }
    }
    p.say('  using ssh: $path');
    return _sshPath = path;
  }

  late Map<String, dynamic> _state;

  /// Server listings from the last `check`, per mapping id.
  final Map<String, Map<String, RemoteFile>> _checked = {};
  DateTime? _checkedAt;

  // ---------------------------------------------------------------- state

  File get _stateFile => File('$_stateDir/state.json');

  void _loadState() {
    final f = _stateFile;
    _state = f.existsSync()
        ? jsonDecode(f.readAsStringSync()) as Map<String, dynamic>
        : <String, dynamic>{'version': 1, 'mappings': <String, dynamic>{}};
  }

  void _saveState() {
    Directory(_stateDir).createSync(recursive: true);
    final tmp = File('${_stateFile.path}.tmp');
    tmp.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(_state));
    tmp.renameSync(_stateFile.path);
  }

  Map<String, dynamic> _records(Mapping m) {
    final all = _state['mappings'] as Map<String, dynamic>;
    final entry = all.putIfAbsent(
      m.id,
      () => <String, dynamic>{'files': <String, dynamic>{}},
    ) as Map<String, dynamic>;
    return entry['files'] as Map<String, dynamic>;
  }

  bool _baselined(Mapping m) => _records(m).isNotEmpty;

  String? get lastFullBackup => _state['lastFullBackup'] as String?;

  // ---------------------------------------------------------------- local

  bool _ignored(String rel, Mapping m) {
    final parts = rel.split('/');
    if (_ignoredNames.contains(parts.last)) return true;
    if (parts.any(_ignoredDirs.contains)) return true;
    return m.exclude.any(rel.startsWith);
  }

  Future<Map<String, LocalFile>> scanLocal(Mapping m) async {
    final root = Directory(m.local);
    if (!root.existsSync()) return {};
    final result = <String, LocalFile>{};
    await for (final e in root.list(recursive: true, followLinks: false)) {
      if (e is! File) continue;
      var rel = e.path.substring(root.path.length).replaceAll(r'\', '/');
      while (rel.startsWith('/')) {
        rel = rel.substring(1);
      }
      if (_ignored(rel, m)) continue;
      final bytes = await e.readAsBytes();
      final stat = await e.stat();
      result[rel] = LocalFile(rel, _hash(bytes), bytes.length, stat.modified);
    }
    return result;
  }

  // ---------------------------------------------------------------- status

  Future<List<Row>> rows() async {
    final out = <Row>[];
    for (final m in mappings) {
      final local = await scanLocal(m);
      final records = _records(m);
      final server = _checked[m.id];
      final paths = {...local.keys, ...records.keys}.toList()..sort();
      for (final rel in paths) {
        final row = Row(m, rel)
          ..local = local[rel]
          ..record = records[rel] as Map<String, dynamic>?
          ..server = server?[rel]
          ..serverChecked = server != null;
        if (row.local == null) {
          row.change = 'deleted';
        } else if (row.record == null) {
          row.change = 'added';
        } else if (row.record!['hash'] != row.local!.hash) {
          row.change = 'modified';
        }
        if (server != null) row.warning = _warning(row);
        out.add(row);
      }
    }
    return out;
  }

  String? _warning(Row r) {
    final recordedMtime = (r.record?['remoteMtime'] as num?)?.toDouble();
    if (r.server == null) {
      return r.record != null ? 'Missing on server' : null;
    }
    if (r.record == null) {
      return 'Already on server, not uploaded by this tool yet: '
          'uploading replaces it';
    }
    if (recordedMtime != null && r.server!.mtime > recordedMtime + 1) {
      return 'Changed on server since your last upload';
    }
    return null;
  }

  /// Files on the server that have no local copy and no record, per the
  /// last `check`.
  List<Map<String, dynamic>> serverOnly(List<Row> rows) {
    final known = {for (final r in rows) '${r.mapping.id}|${r.rel}'};
    final out = <Map<String, dynamic>>[];
    for (final m in mappings) {
      final listing = _checked[m.id];
      if (listing == null) continue;
      for (final e in listing.entries) {
        if (known.contains('${m.id}|${e.key}')) continue;
        // Server files under an excluded prefix belong to another mapping
        // or are not ours to show.
        if (m.exclude.any(e.key.startsWith)) continue;
        out.add({
          'mapping': m.id,
          'rel': e.key,
          'serverModified': (e.value.mtime * 1000).round(),
          'serverSize': e.value.size,
        });
      }
    }
    out.sort(
      (a, b) => '${a['mapping']}|${a['rel']}'.compareTo(
        '${b['mapping']}|${b['rel']}',
      ),
    );
    return out;
  }

  Future<Map<String, dynamic>> statusJson() async {
    final r = await rows();
    return {
      'host': host,
      'mappings': [
        for (final m in mappings)
          {
            'id': m.id,
            'label': m.label,
            'local': m.local,
            'remote': m.remote,
            'baselined': _baselined(m),
          },
      ],
      'lastFullBackup': lastFullBackup,
      'checkedAt': _checkedAt?.millisecondsSinceEpoch,
      'rows': [for (final row in r) row.toJson()],
      'serverOnly': serverOnly(r),
    };
  }

  // ---------------------------------------------------------------- server

  /// Runs [command] on the server. [countOut] / [countIn] report the bytes
  /// received / sent to [p] as progress; [compress] turns on ssh's own
  /// compression (used for plain tar streams).
  Future<Uint8List> _ssh(
    String command, {
    required Progress p,
    List<int>? input,
    bool countOut = false,
    bool countIn = false,
    bool compress = false,
  }) async {
    p.checkCancelled();
    final exe = await _resolveSsh(p);
    // The command goes to the server on ssh's stdin, read by `bash -s`,
    // never on ssh's command line: on Windows a command line is re-parsed
    // by each program it passes through, and Git's ssh hung on ours. bash
    // reads a script from a pipe one byte at a time, so whatever follows
    // the script's single line is left for the command (tar, read) to read.
    if (command.contains('\n')) {
      throw ArgumentError('Remote commands must be one line: $command');
    }
    final script = utf8.encode('$command\n');
    final r = await _spawn(
      exe,
      [..._sshOptions, if (compress) '-C', host, 'bash -s'],
      input: input == null ? script : [...script, ...input],
      stallAfter: stallLimit,
      onStart: (proc) => p.process = proc,
      onOut: (n) => countOut ? p.advance(n) : p.touch(),
      onIn: (n) => countIn ? p.advance(n) : p.touch(),
      onErr: (line) => p.say('  ssh: $line'),
      cancelled: () => p.cancelled,
    );
    p.process = null;
    p.checkCancelled();
    if (r.stalled) {
      throw WpSyncException(
        'No response from ssh for ${stallLimit.inSeconds} s, so it was '
        'stopped. ssh used: $exe. Run `dart run tool/wp_sync.dart doctor` '
        'to see which ssh works, then set WP_SYNC_SSH to it.',
      );
    }
    if (r.pipeLeftOpen) {
      p.say('  (ssh exited but left its output open; carried on without it)');
    }
    if (r.code != 0) {
      throw WpSyncException(
        'ssh $host failed (exit ${r.code})'
        '${r.err.isEmpty ? '' : ': ${r.err.join(' / ')}'}',
      );
    }
    return r.out;
  }

  // A connection that dies mid-transfer is caught by the stall watchdog
  // in _spawn, so no ServerAlive options (one less difference from a
  // plain ssh call that is known to work).
  static const _sshOptions = ['-o', 'BatchMode=yes', '-o', 'ConnectTimeout=20'];

  /// Starts [exe] and collects its output, without ever waiting forever:
  /// the process is killed after [stallAfter] with no activity, and once it
  /// has exited its output is read for at most 3 more quiet seconds (on
  /// Windows a child of ssh can keep the pipe open after ssh itself ends).
  static Future<_RunResult> _spawn(
    String exe,
    List<String> args, {
    List<int>? input,
    required Duration stallAfter,
    void Function(Process)? onStart,
    void Function(int bytes)? onOut,
    void Function(int bytes)? onIn,
    void Function(String line)? onErr,
    bool Function()? cancelled,
  }) async {
    final started = DateTime.now();
    final proc = await Process.start(exe, args);
    onStart?.call(proc);
    var last = DateTime.now();
    var stalled = false;
    final watchdog = Timer.periodic(const Duration(seconds: 1), (_) {
      if (DateTime.now().difference(last) > stallAfter) {
        stalled = true;
        proc.kill();
      }
    });

    final out = BytesBuilder(copy: false);
    final outDone = Completer<void>();
    final outSub = proc.stdout.listen(
      (d) {
        out.add(d);
        last = DateTime.now();
        onOut?.call(d.length);
      },
      onDone: outDone.complete,
      onError: (Object _) => outDone.isCompleted ? null : outDone.complete(),
    );
    final err = <String>[];
    final errDone = Completer<void>();
    final errSub = proc.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen(
          (line) {
            last = DateTime.now();
            if (line.trim().isEmpty) return;
            err.add(line);
            onErr?.call(line);
          },
          onDone: errDone.complete,
          onError: (Object _) =>
              errDone.isCompleted ? null : errDone.complete(),
        );

    try {
      if (input != null) {
        const chunk = 64 * 1024;
        for (var i = 0; i < input.length; i += chunk) {
          if (cancelled?.call() ?? false) {
            proc.kill();
            break;
          }
          final end = min(i + chunk, input.length);
          proc.stdin.add(input.sublist(i, end));
          await proc.stdin.flush();
          last = DateTime.now();
          onIn?.call(end - i);
        }
      }
      await proc.stdin.close();
    } on Object {
      // The process ended early; its exit code and stderr say why.
    }

    final code = await proc.exitCode;
    watchdog.cancel();
    final exitedAt = DateTime.now();
    var pipeLeftOpen = false;
    final both = Future.wait([outDone.future, errDone.future]);
    while (!(outDone.isCompleted && errDone.isCompleted)) {
      await Future.any([
        both,
        Future<void>.delayed(const Duration(milliseconds: 200)),
      ]);
      if (outDone.isCompleted && errDone.isCompleted) break;
      final quietSince = last.isAfter(exitedAt) ? last : exitedAt;
      if (stalled ||
          (cancelled?.call() ?? false) ||
          DateTime.now().difference(quietSince) > const Duration(seconds: 3)) {
        pipeLeftOpen = !stalled && !(cancelled?.call() ?? false);
        await outSub.cancel();
        await errSub.cancel();
        break;
      }
    }
    return _RunResult(
      code: code,
      out: out.takeBytes(),
      err: err,
      stalled: stalled,
      pipeLeftOpen: pipeLeftOpen,
      took: DateTime.now().difference(started),
    );
  }

  /// Tries every ssh on this computer with a few small commands and reports
  /// which work, to find out why an operation hangs.
  Future<void> doctor(void Function(String) say) async {
    say('Host: $host');
    for (final v in ['HOME', 'USERPROFILE', 'WP_SYNC_SSH']) {
      say('$v=${Platform.environment[v] ?? '(not set)'}');
    }
    final candidates = <String>[];
    if (Platform.environment['WP_SYNC_SSH'] case final s?) candidates.add(s);
    try {
      final r = Platform.isWindows
          ? await Process.run('where', ['ssh'])
          : await Process.run('which', ['-a', 'ssh']);
      candidates.addAll(
        const LineSplitter()
            .convert('${r.stdout}')
            .map((l) => l.trim())
            .where((l) => l.isNotEmpty),
      );
    } on Object {
      // Nothing found on PATH.
    }
    const winSsh = r'C:\Windows\System32\OpenSSH\ssh.exe';
    if (Platform.isWindows && File(winSsh).existsSync()) {
      candidates.add(winSsh);
    }
    final seen = <String>{};
    for (final exe in candidates.where((c) => seen.add(c.toLowerCase()))) {
      say('\n$exe');
      final (parent, base) = _split(mappings.first.remote);
      final listing =
          'if [ -d ${_q(mappings.first.remote)} ]; then cd ${_q(parent)} && '
          "find ${_q(base)} -printf '%y %s %p\\n' | wc -l; fi";
      const old = [
        '-n',
        '-o',
        'BatchMode=yes',
        '-o',
        'ConnectTimeout=15',
        '-o',
        'ServerAliveInterval=15',
        '-o',
        'ServerAliveCountMax=4',
      ];
      const plain = ['-o', 'BatchMode=yes', '-o', 'ConnectTimeout=15'];
      List<int> viaStdin(String cmd, [List<int> rest = const []]) => [
        ...utf8.encode('$cmd\n'),
        ...rest,
      ];
      // (label, ssh args before the host, remote command argument, stdin,
      // expected output; null = any single number).
      final tests = <(String, List<String>, String, List<int>?, String?)>[
        ('simple, on cmd line     ', ['-n', ...plain], 'echo ok', null, 'ok'),
        (
          'quotes, on cmd line     ',
          ['-n', ...plain],
          "printf '%s|%s\\n' 'a b' \"c\"",
          null,
          'a b|c',
        ),
        ('sending 5 bytes         ', plain, 'wc -c', utf8.encode('hello'), '5'),
        ('listing, old way        ', old, listing, null, null),
        ('listing, old way, no -n ', old.sublist(1), listing, <int>[], null),
        ('listing, no keepalives  ', ['-n', ...plain], listing, null, null),
        ('listing, via bash -s    ', plain, 'bash -s', viaStdin(listing), null),
        (
          'script + data, bash -s  ',
          plain,
          'bash -s',
          viaStdin('wc -c', utf8.encode('hello')),
          '5',
        ),
        (
          '1 MB output, bash -s    ',
          plain,
          'bash -s',
          viaStdin('seq 1 200000 | tail -c 1000000'),
          null,
        ),
      ];
      for (final (name, opts, cmd, input, expect) in tests) {
        final r = await _spawn(
          exe,
          [...opts, host, cmd],
          input: input,
          stallAfter: const Duration(seconds: 20),
        );
        final text = utf8.decode(r.out, allowMalformed: true).trim();
        final ok =
            r.code == 0 &&
            (name.startsWith('1 MB')
                ? r.out.length == 1000000
                : expect == null
                ? int.tryParse(text) != null
                : text == expect);
        final shown = text.length > 20 ? '${r.out.length} bytes' : '"$text"';
        final verdict = r.stalled
            ? 'HUNG: killed after 20 s'
            : 'exit ${r.code} in ${r.took.inMilliseconds} ms, output $shown '
                  '${ok ? 'OK' : 'WRONG${expect == null ? '' : ' (expected "$expect")'}'}'
                  '${r.pipeLeftOpen ? ', LEFT ITS OUTPUT OPEN after exiting' : ''}';
        say('  $name $verdict');
        if (r.err.isNotEmpty) say('      stderr: ${r.err.take(3).join(' / ')}');
      }
    }
  }

  static String _q(String s) => "'${s.replaceAll("'", r"'\''")}'";

  static const _listCmd = r"find . -type f -printf '%P\t%T@\t%s\n'";

  Map<String, RemoteFile> _parseListing(List<int> bytes) {
    final out = <String, RemoteFile>{};
    for (final line in const LineSplitter().convert(
      utf8.decode(bytes, allowMalformed: true),
    )) {
      final parts = line.split('\t');
      if (parts.length != 3) continue;
      out[parts[0]] = RemoteFile(double.parse(parts[1]), int.parse(parts[2]));
    }
    return out;
  }

  /// Fetches the server's modified dates for every mapped folder.
  Future<void> check(Progress p) async {
    for (final m in mappings) {
      p.step('Reading server dates in ${m.remote}');
      final bytes = await _ssh(
        'if [ -d ${_q(m.remote)} ]; then cd ${_q(m.remote)} && $_listCmd; fi',
        p: p,
      );
      _checked[m.id] = _parseListing(bytes);
      p.say('  ${_checked[m.id]!.length} files on server');
    }
    _checkedAt = DateTime.now();
  }

  /// Downloads a full copy of every mapped server folder.
  Future<void> backupFull(Progress p) async {
    // Measure first, so the download can show a real progress bar.
    final sizes = <Mapping, int>{};
    for (final m in mappings) {
      final (parent, base) = _split(m.remote);
      p.step('Measuring ${m.remote}');
      final listing = await _ssh(
        'if [ -d ${_q(m.remote)} ]; then cd ${_q(parent)} && '
        "find ${_q(base)} -printf '%y %s %p\\n'; fi",
        p: p,
      );
      final text = utf8.decode(listing, allowMalformed: true);
      if (text.trim().isEmpty) {
        p.say('  not on the server yet, nothing to back up');
        continue;
      }
      final (count, tarSize) = _expectedTarSize(text);
      sizes[m] = tarSize;
      p.say('  $count entries, about ${_mb(tarSize)}');
    }
    // Created on the first save, so a cancelled backup leaves nothing.
    final dir = Directory('$_stateDir/backups/${_stamp()}-full');
    for (final MapEntry(key: m, value: size) in sizes.entries) {
      final (parent, base) = _split(m.remote);
      p.step('Downloading ${m.remote}', total: size);
      // Plain tar over a compressed ssh link: the bytes counted here are
      // the tar's own, so they line up with the measured size.
      final tar = await _ssh(
        'tar -cf - -C ${_q(parent)} ${_q(base)}',
        p: p,
        countOut: true,
        compress: true,
      );
      p.step('Saving ${m.id}.tar.gz');
      dir.createSync(recursive: true);
      final f = File('${dir.path}/${m.id}.tar.gz')
        ..writeAsBytesSync(gzip.encode(tar));
      p.say('  saved ${f.path} (${_mb(f.lengthSync())})');
    }
    _state['lastFullBackup'] = DateTime.now().toIso8601String();
    _state['lastFullBackupPath'] = dir.path;
    _saveState();
  }

  static (String, String) _split(String remote) {
    final slash = remote.lastIndexOf('/');
    return (remote.substring(0, slash), remote.substring(slash + 1));
  }

  /// Estimates the size of the GNU tar stream for a `find -printf
  /// '%y %s %p\n'` listing: (entry count, bytes).
  static (int, int) _expectedTarSize(String listing) {
    int pad(int n) => (n + 511) ~/ 512 * 512;
    var total = 0;
    var count = 0;
    for (final line in const LineSplitter().convert(listing)) {
      final a = line.indexOf(' ');
      final b = a < 0 ? -1 : line.indexOf(' ', a + 1);
      if (b < 0) continue;
      final type = line.substring(0, a);
      final size = int.tryParse(line.substring(a + 1, b)) ?? 0;
      final nameLen =
          utf8.encode(line.substring(b + 1)).length + (type == 'd' ? 1 : 0);
      if (nameLen >= 100) total += 512 + pad(nameLen + 1); // long-name block
      total += 512;
      if (type == 'f') total += pad(size);
      count++;
    }
    total += 1024;
    return (count, (total + 10239) ~/ 10240 * 10240);
  }

  /// Backs up, then uploads, the given files. [selection] maps a mapping id
  /// to paths relative to that mapping's local folder.
  Future<int> push(Map<String, Set<String>> selection, Progress p) async {
    var total = 0;
    final stamp = _stamp();
    for (final m in mappings) {
      final wanted = selection[m.id];
      if (wanted == null || wanted.isEmpty) continue;
      if (!_baselined(m) && lastFullBackup == null) {
        throw WpSyncException(
          'Back up the server first: ${m.remote} has never been uploaded '
          'to by this tool.',
        );
      }
      final local = await scanLocal(m);
      final unknown = wanted.where((r) => !local.containsKey(r)).toList();
      if (unknown.isNotEmpty) {
        throw WpSyncException('Not in ${m.local}: ${unknown.join(', ')}');
      }
      final files = wanted.toList()..sort();

      // 1. Save the server's copies of the files about to be replaced.
      p.step('Backing up ${files.length} server file(s) in ${m.remote}');
      final backup = await _ssh(
        'd=${_q(m.remote)}; [ -d "\$d" ] || exit 0; cd "\$d" || exit 1; '
        r'l=$(mktemp) || exit 1; '
        r'while IFS= read -r f; do [ -f "$f" ] && printf "%s\n" "$f"; done > "$l"; '
        r'if [ -s "$l" ]; then tar -czf - -T "$l"; s=$?; else s=0; fi; '
        r'rm -f "$l"; exit $s',
        p: p,
        input: utf8.encode('${files.join('\n')}\n'),
        countOut: true,
      );
      if (backup.isNotEmpty) {
        final dir = Directory('$_stateDir/backups/$stamp-push')
          ..createSync(recursive: true);
        final f = File('${dir.path}/${m.id}.tar.gz')..writeAsBytesSync(backup);
        p.say('  saved ${f.path}');
      } else {
        p.say('  none of them exist on the server yet');
      }

      // 2. Upload. -m stamps each file with the upload time on the server.
      final entries = <(String, Uint8List)>[];
      final hashes = <String, String>{};
      for (final rel in files) {
        final bytes = await File('${m.local}/$rel').readAsBytes();
        entries.add((rel, bytes));
        hashes[rel] = _hash(bytes);
      }
      final payload = gzip.encode(_tar(entries));
      p.step(
        'Uploading ${files.length} file(s) to ${m.remote}',
        total: payload.length,
      );
      final listing = _parseListing(
        await _ssh(
          'mkdir -p ${_q(m.remote)} && cd ${_q(m.remote)} && '
          'tar -xzmf - && $_listCmd',
          p: p,
          input: payload,
          countIn: true,
        ),
      );

      // 3. Record what was sent.
      final now = DateTime.now().toIso8601String();
      final records = _records(m);
      for (final rel in files) {
        records[rel] = {
          'hash': hashes[rel],
          'size': entries.firstWhere((e) => e.$1 == rel).$2.length,
          'uploadedAt': now,
          'remoteMtime': listing[rel]?.mtime,
        };
        p.say('  uploaded $rel');
      }
      _saveState();
      // The old listing is stale now; the user can check again.
      _checked.remove(m.id);
      total += files.length;
    }
    return total;
  }

  // ---------------------------------------------------------------- helpers

  static String _stamp() {
    final n = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${n.year}${two(n.month)}${two(n.day)}-'
        '${two(n.hour)}${two(n.minute)}${two(n.second)}';
  }

  static String _mb(int bytes) => bytes < 1048576
      ? '${(bytes / 1024).toStringAsFixed(0)} KB'
      : '${(bytes / 1048576).toStringAsFixed(1)} MB';

  /// 64-bit FNV-1a: enough to tell whether a file's bytes changed.
  static String _hash(List<int> bytes) {
    var h = 0xcbf29ce484222325;
    for (final b in bytes) {
      h ^= b;
      h *= 0x100000001b3;
    }
    return (h >>> 32).toRadixString(16).padLeft(8, '0') +
        (h & 0xffffffff).toRadixString(16).padLeft(8, '0');
  }

  /// A minimal ustar archive, so no local `tar` is needed (Windows has two
  /// that disagree about paths).
  static Uint8List _tar(List<(String, Uint8List)> entries) {
    final b = BytesBuilder(copy: false);
    final mtime = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    for (final (name, data) in entries) {
      b.add(_tarHeader(name, data.length, mtime));
      b.add(data);
      final pad = (512 - data.length % 512) % 512;
      if (pad > 0) b.add(Uint8List(pad));
    }
    b.add(Uint8List(1024));
    return b.takeBytes();
  }

  static Uint8List _tarHeader(String path, int size, int mtime) {
    final h = Uint8List(512);
    final full = utf8.encode(path);
    List<int> name = full;
    List<int> prefix = const [];
    if (full.length > 100) {
      var split = -1;
      for (var i = 0; i < full.length; i++) {
        if (full[i] == 0x2f && i <= 155 && full.length - i - 1 <= 100) {
          split = i;
          break;
        }
      }
      if (split < 0) throw WpSyncException('Path too long to upload: $path');
      prefix = full.sublist(0, split);
      name = full.sublist(split + 1);
    }
    void put(int off, List<int> v) => h.setRange(off, off + v.length, v);
    void octal(int off, int len, int v) => put(
      off,
      ascii.encode('${v.toRadixString(8).padLeft(len - 1, '0')}\x00'),
    );
    put(0, name);
    octal(100, 8, 420); // mode 0644
    octal(108, 8, 0);
    octal(116, 8, 0);
    octal(124, 12, size);
    octal(136, 12, mtime);
    h[156] = 0x30; // regular file
    put(257, ascii.encode('ustar\x00'));
    put(263, ascii.encode('00'));
    put(345, prefix);
    h.fillRange(148, 156, 0x20);
    final sum = h.fold<int>(0, (a, x) => a + x);
    put(148, ascii.encode('${sum.toRadixString(8).padLeft(6, '0')}\x00 '));
    return h;
  }
}

// ------------------------------------------------------------------- CLI

void _out(String s) => stdout.writeln(s);

/// Progress for the terminal: log lines as they come, plus a live
/// "x of y" line during downloads and uploads.
Progress _cliProgress() {
  var lastDraw = DateTime(0);
  var drawn = false;
  void clear() {
    if (drawn) stdout.write('\r\x1b[2K');
    drawn = false;
  }

  return Progress(
    'cli',
    onLog: (line) {
      clear();
      _out(line);
    },
    onChange: (p) {
      if (!stdout.hasTerminal) return;
      final now = DateTime.now();
      if (now.difference(lastDraw).inMilliseconds < 200) return;
      lastDraw = now;
      final mb = (p.done / 1048576).toStringAsFixed(1);
      final t = p.total;
      stdout.write(
        t == null
            ? '\r\x1b[2K  $mb MB'
            : '\r\x1b[2K  $mb of ~${(t / 1048576).toStringAsFixed(1)} MB '
                  '(${min(99, p.done * 100 ~/ t)}%)',
      );
      drawn = true;
    },
  );
}

String _fmt(DateTime? d) =>
    d == null ? '-' : d.toLocal().toString().substring(0, 19);

DateTime? _fromMs(Object? ms) =>
    ms is int ? DateTime.fromMillisecondsSinceEpoch(ms) : null;

void _printRows(List<Row> rows, {required bool withServer}) {
  final changed = rows.where((r) => r.change != 'unchanged').toList();
  if (changed.isEmpty) {
    _out('No local changes since the last upload.');
  }
  for (final r in changed) {
    final local = _fmt(r.local?.modified);
    final up = r.record?['uploadedAt'] as String?;
    final server = withServer && r.server != null
        ? _fmt(_fromMs((r.server!.mtime * 1000).round()))
        : (withServer ? 'not on server' : '');
    _out(
      '${r.change.padRight(9)} [${r.mapping.id}] ${r.rel}\n'
      '          local $local | uploaded ${up == null ? '-' : _fmt(DateTime.parse(up))}'
      '${withServer ? ' | server $server' : ''}'
      '${r.warning == null ? '' : '\n          ! ${r.warning}'}',
    );
  }
  if (withServer) {
    final warned = rows.where(
      (r) => r.change == 'unchanged' && r.warning != null,
    );
    for (final r in warned) {
      _out('unchanged [${r.mapping.id}] ${r.rel}\n          ! ${r.warning}');
    }
  }
}

Future<int> _cli(List<String> args) async {
  final sync = WpSync();
  final cmd = args.first;
  switch (cmd) {
    case 'status':
      _printRows(await sync.rows(), withServer: false);
    case 'check':
      await sync.check(_cliProgress());
      final rows = await sync.rows();
      _printRows(rows, withServer: true);
      final only = sync.serverOnly(rows);
      if (only.isNotEmpty) {
        _out('\nOn the server only (${only.length}):');
        for (final o in only) {
          _out(
            '  [${o['mapping']}] ${o['rel']}  ${_fmt(_fromMs(o['serverModified']))}',
          );
        }
      }
    case 'backup':
      await sync.backupFull(_cliProgress());
    case 'doctor':
      await sync.doctor(_out);
    case 'push':
      final rows = (await sync.rows()).where((r) => r.uploadable).toList();
      if (rows.isEmpty) {
        _out('Nothing to upload.');
        return 0;
      }
      _out('Will upload ${rows.length} file(s) to ${sync.host}:');
      for (final r in rows) {
        _out('  ${r.change.padRight(8)} [${r.mapping.id}] ${r.rel}');
      }
      if (args.contains('--dry-run')) return 0;
      if (!args.contains('--yes')) {
        stdout.write('Upload these? [y/N] ');
        final answer = stdin.readLineSync()?.trim().toLowerCase();
        if (answer != 'y' && answer != 'yes') {
          _out('Cancelled.');
          return 1;
        }
      }
      final sel = <String, Set<String>>{};
      for (final r in rows) {
        sel.putIfAbsent(r.mapping.id, () => {}).add(r.rel);
      }
      final n = await sync.push(sel, _cliProgress());
      _out('Done: $n file(s) uploaded.');
    default:
      _out(
        'Unknown command "$cmd". Use: status | check | backup | push | doctor',
      );
      return 64;
  }
  return 0;
}

// ------------------------------------------------------------------- GUI

/// The one operation the GUI allows at a time.
class _Gui {
  Progress? job;

  void start(String name, Future<void> Function(Progress) body) {
    if (job?.running ?? false) {
      throw WpSyncException('"${job!.name}" is still running.');
    }
    final p = Progress(name, onLog: _out);
    job = p;
    unawaited(_run(p, body));
  }

  static Future<void> _run(
    Progress p,
    Future<void> Function(Progress) body,
  ) async {
    try {
      await body(p);
      p.phase = 'Finished';
    } on Object catch (e) {
      p.error = e.toString();
      p.phase = p.cancelled ? 'Cancelled' : 'Failed';
      p.say(p.cancelled ? 'Cancelled.' : 'ERROR: $e');
    } finally {
      p.ended = DateTime.now();
      p.running = false;
    }
  }
}

Future<void> _gui() async {
  final sync = WpSync();
  final rnd = Random.secure();
  final token = List.generate(
    16,
    (_) => rnd.nextInt(256),
  ).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final url = 'http://127.0.0.1:${server.port}/?t=$token';
  _out('WP sync is running at $url');
  _out('Press Ctrl+C here (or "Quit" in the page) to stop.');
  if (Platform.environment['WP_SYNC_NO_BROWSER'] == null) {
    if (Platform.isWindows) {
      await Process.run('cmd', ['/c', 'start', '', url]);
    } else if (Platform.isMacOS) {
      await Process.run('open', [url]);
    } else {
      await Process.run('xdg-open', [url]);
    }
  }

  // Requests are served concurrently so the page can poll progress while
  // an operation runs; _Gui.start allows only one operation at a time.
  final gui = _Gui();
  final quit = Completer<void>();
  server.listen((req) async {
    if (await _handle(req, sync, token, gui) && !quit.isCompleted) {
      quit.complete();
    }
  });
  await quit.future;
  await server.close(force: true);
}

Future<bool> _handle(
  HttpRequest req,
  WpSync sync,
  String token,
  _Gui gui,
) async {
  final res = req.response;
  var quit = false;
  try {
    final path = req.uri.path;
    if (req.method == 'GET' && path == '/') {
      if (req.uri.queryParameters['t'] != token) {
        res.statusCode = HttpStatus.forbidden;
        res.write('Open the link printed in the terminal.');
        return false;
      }
      res.headers.contentType = ContentType.html;
      res.write(_page.replaceAll('__TOKEN__', token));
      return false;
    }
    if (path == '/favicon.ico') {
      res.statusCode = HttpStatus.noContent;
      return false;
    }
    if (!path.startsWith('/api/') || req.headers.value('x-token') != token) {
      res.statusCode = HttpStatus.forbidden;
      return false;
    }
    final body = req.method == 'POST'
        ? await utf8.decoder.bind(req).join()
        : '';
    switch ((req.method, path)) {
      case ('GET', '/api/status'):
        _json(res, {
          'status': await sync.statusJson(),
          'job': gui.job?.toJson(),
        });
        return false;
      case ('GET', '/api/job'):
        break;
      case ('POST', '/api/check'):
        gui.start('Check server dates', sync.check);
      case ('POST', '/api/backup'):
        gui.start('Back up server folders', sync.backupFull);
      case ('POST', '/api/push'):
        final files =
            (jsonDecode(body) as Map<String, dynamic>)['files'] as List;
        final sel = <String, Set<String>>{};
        for (final f in files.cast<Map<String, dynamic>>()) {
          sel
              .putIfAbsent(f['mapping'] as String, () => {})
              .add(f['rel'] as String);
        }
        gui.start('Upload', (p) async {
          final n = await sync.push(sel, p);
          p.say('Done: $n file(s) uploaded.');
        });
      case ('POST', '/api/cancel'):
        gui.job?.cancel();
      case ('POST', '/api/quit'):
        gui.job?.cancel();
        quit = true;
      default:
        res.statusCode = HttpStatus.notFound;
        _json(res, {'error': 'Not found'});
        return false;
    }
    _json(res, {'job': gui.job?.toJson()});
  } on Object catch (e) {
    res.statusCode = e is WpSyncException ? 400 : 500;
    _json(res, {'error': e.toString()});
  } finally {
    await res.close();
  }
  return quit;
}

void _json(HttpResponse res, Object? value) {
  res.headers.contentType = ContentType.json;
  res.write(jsonEncode(value));
}

Future<void> main(List<String> args) async {
  try {
    if (args.isEmpty || args.first == 'gui') {
      await _gui();
    } else {
      exitCode = await _cli(args);
    }
  } on WpSyncException catch (e) {
    stderr.writeln(e.message);
    exitCode = 1;
  }
  // A killed ssh's children can keep its pipes, and so this process, alive.
  await stdout.flush();
  exit(exitCode);
}

const _page = r'''<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>DriveLife WP sync</title>
<style>
  :root { color-scheme: light dark; --muted:#6b7280; --line:#e5e7eb; --warn:#b45309; --bad:#b91c1c; --ok:#047857; --accent:#2563eb; }
  @media (prefers-color-scheme: dark) { :root { --line:#374151; --muted:#9ca3af; --warn:#f59e0b; --bad:#f87171; --ok:#34d399; --accent:#3b82f6; } }
  body { font: 14px/1.45 system-ui, sans-serif; margin: 0; padding: 20px 24px 40px; }
  h1 { font-size: 18px; margin: 0 0 4px; }
  .sub { color: var(--muted); margin-bottom: 16px; }
  .bar { display: flex; gap: 8px; flex-wrap: wrap; align-items: center; margin-bottom: 12px; }
  button { font: inherit; padding: 6px 12px; border-radius: 6px; border: 1px solid var(--line); background: transparent; color: inherit; cursor: pointer; }
  button.primary { background: var(--accent); border-color: var(--accent); color: #fff; }
  button:disabled { opacity: .45; cursor: default; }
  label.opt { color: var(--muted); margin-left: 8px; }
  table { border-collapse: collapse; width: 100%; }
  th, td { text-align: left; padding: 6px 8px; border-bottom: 1px solid var(--line); vertical-align: top; }
  th { font-weight: 600; color: var(--muted); font-size: 12px; text-transform: uppercase; letter-spacing: .03em; }
  td.path { font-family: ui-monospace, Consolas, monospace; word-break: break-all; }
  td.date { white-space: nowrap; }
  .chg { font-size: 12px; padding: 1px 6px; border-radius: 4px; border: 1px solid var(--line); }
  .added { color: var(--ok); } .modified { color: var(--accent); } .deleted { color: var(--muted); }
  .warn { color: var(--warn); font-size: 12px; }
  .warn.bad { color: var(--bad); }
  .muted { color: var(--muted); }
  h2 { font-size: 15px; margin: 24px 0 8px; }
  pre#log { background: rgba(127,127,127,.1); padding: 10px; border-radius: 6px; max-height: 260px; overflow: auto; white-space: pre-wrap; }
  .notice { border: 1px solid var(--warn); color: var(--warn); padding: 8px 12px; border-radius: 6px; margin-bottom: 12px; }
  .job { border: 1px solid var(--line); border-radius: 8px; padding: 12px 14px; margin-bottom: 14px; }
  .job.failed { border-color: var(--bad); }
  .jobtop { display: flex; align-items: center; gap: 12px; margin-bottom: 8px; }
  .jobtop .grow { flex: 1; }
  .track { height: 8px; background: rgba(127,127,127,.22); border-radius: 4px; overflow: hidden; }
  .fill { height: 100%; width: 0; background: var(--accent); transition: width .3s; }
  .fill.indet { width: 30%; animation: slide 1.2s infinite linear; }
  .fill.done { background: var(--ok); }
  .fill.failed { background: var(--bad); }
  @keyframes slide { from { margin-left: -30%; } to { margin-left: 100%; } }
  #jobIdle { margin-top: 6px; }
</style>
</head>
<body>
<h1>DriveLife WP sync</h1>
<div class="sub" id="sub">Loading…</div>
<div id="notice"></div>
<div class="bar">
  <button id="refresh">Refresh local changes</button>
  <button id="check">Check server dates</button>
  <button id="backup">Back up server folders</button>
  <button id="push" class="primary">Upload selected</button>
  <label class="opt"><input type="checkbox" id="showAll"> show unchanged files</label>
</div>
<div id="job" class="job" hidden>
  <div class="jobtop">
    <div class="grow"><b id="jobName"></b> · <span id="jobPhase"></span></div>
    <span id="jobStats" class="muted"></span>
    <button id="cancel">Cancel</button>
  </div>
  <div class="track"><div id="fill" class="fill"></div></div>
  <div id="jobIdle" class="warn"></div>
</div>
<table>
  <thead><tr>
    <th><input type="checkbox" id="selAll" title="Select all uploadable"></th>
    <th>Folder</th><th>File</th><th>Change</th><th>Local modified</th><th>Last uploaded</th><th>Server modified</th>
  </tr></thead>
  <tbody id="rows"></tbody>
</table>
<div id="serverOnly"></div>
<h2>Log</h2>
<pre id="log"></pre>
<p><button id="quit">Quit</button></p>
<script>
const TOKEN = '__TOKEN__';
let status = null, busy = false, pollTimer = null, history = '';
const selected = new Set();
const $ = id => document.getElementById(id);
const esc = s => String(s).replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const fmt = ms => ms == null ? '<span class="muted">–</span>' : new Date(ms).toLocaleString();
const key = r => r.mapping + '|' + r.rel;
const size = n => n < 1048576 ? (n / 1024).toFixed(0) + ' KB' : (n / 1048576).toFixed(1) + ' MB';
const secs = ms => { const s = Math.floor(ms / 1000); return Math.floor(s / 60) + ':' + String(s % 60).padStart(2, '0'); };

function showLog(extra) {
  const el = $('log');
  const atEnd = el.scrollTop + el.clientHeight >= el.scrollHeight - 4;
  el.textContent = history + (extra || '');
  if (atEnd) el.scrollTop = el.scrollHeight;
}

async function api(method, path, body) {
  try {
    const r = await fetch(path, { method, headers: { 'x-token': TOKEN, 'content-type': 'application/json' },
      body: body ? JSON.stringify(body) : undefined });
    const j = await r.json();
    if (!r.ok) { history += 'ERROR: ' + j.error + '\n'; showLog(); alert(j.error); return null; }
    if (j.status) { status = j.status; render(); }
    return j;
  } catch (e) { history += 'ERROR: ' + e + '\n'; showLog(); alert(String(e)); return null; }
}

function setBusy(b) {
  busy = b;
  for (const id of ['refresh','check','backup']) $(id).disabled = b;
  updatePush();
}

async function startJob(path, body) {
  setBusy(true);
  const j = await api('POST', path, body);
  if (!j) { setBusy(false); return; }
  watch(j.job);
}

function watch(job) {
  renderJob(job);
  clearInterval(pollTimer);
  pollTimer = setInterval(async () => {
    let j;
    try { j = await (await fetch('/api/job', { headers: { 'x-token': TOKEN } })).json(); }
    catch (e) { return; }   // keep trying; the tool may be busy for a moment
    renderJob(j.job);
    if (!j.job.running) finish(j.job);
  }, 400);
}

async function finish(job) {
  clearInterval(pollTimer);
  history += job.log.join('\n') + '\n';
  showLog();
  if (job.name === 'Upload' && !job.error) selected.clear();
  await api('GET', '/api/status');
  setBusy(false);
  if (job.error && !job.cancelled) alert(job.name + ' failed:\n\n' + job.error);
}

function renderJob(job) {
  if (!job) return;
  $('job').hidden = false;
  $('job').className = 'job' + (job.error && !job.cancelled ? ' failed' : '');
  $('jobName').textContent = job.name;
  $('jobPhase').textContent = job.phase;
  const fill = $('fill');
  let stats = '';
  if (!job.running) {
    fill.className = 'fill ' + (job.error ? 'failed' : 'done');
    fill.style.width = '100%';
  } else if (job.total) {
    const pct = Math.min(99, Math.floor(job.done * 100 / job.total));
    fill.className = 'fill';
    fill.style.width = pct + '%';
    stats = size(job.done) + ' of ~' + size(job.total) + ' (' + pct + '%)';
  } else {
    fill.className = 'fill indet';
    fill.style.width = '';
    if (job.done) stats = size(job.done) + ' received';
  }
  $('jobStats').textContent = (stats ? stats + ' · ' : '') + secs(job.elapsedMs);
  $('cancel').hidden = !job.running;
  $('jobIdle').textContent = job.running && job.idleMs > 20000
    ? 'Nothing received from the server for ' + Math.round(job.idleMs / 1000) + ' s. It may still be working, or the connection may be stuck: you can Cancel and try again.'
    : '';
  if (job.running) showLog(job.log.join('\n') + '\n');
}

function render() {
  const s = status;
  const labels = Object.fromEntries(s.mappings.map(m => [m.id, m]));
  $('sub').innerHTML = 'Server: <b>' + esc(s.host) + '</b> · ' +
    s.mappings.map(m => esc(m.local) + ' → ' + esc(m.remote)).join(' · ') +
    '<br>Last full backup: ' + (s.lastFullBackup ? new Date(s.lastFullBackup).toLocaleString() : '<b>none yet</b>') +
    ' · Server dates: ' + (s.checkedAt ? 'checked ' + new Date(s.checkedAt).toLocaleString() : 'not checked (click "Check server dates")');

  const fresh = s.mappings.filter(m => !m.baselined);
  $('notice').innerHTML = fresh.length ? '<div class="notice">' +
    fresh.map(m => esc(m.remote)).join(' and ') + ' has never been uploaded to by this tool, so every local file shows as new. ' +
    (s.lastFullBackup ? 'A full backup exists, so the first upload is allowed.' : 'Click <b>Back up server folders</b> first; the first upload is blocked until then.') +
    '</div>' : '';

  const showAll = $('showAll').checked;
  const rows = s.rows.filter(r => showAll || r.change !== 'unchanged' || r.warning);
  const valid = new Set(s.rows.filter(r => r.uploadable).map(key));
  for (const k of [...selected]) if (!valid.has(k)) selected.delete(k);

  $('rows').innerHTML = rows.length ? rows.map(r => {
    const k = key(r);
    const bad = r.warning && /Changed on server|replaces it/.test(r.warning);
    return '<tr>' +
      '<td>' + (r.uploadable ? '<input type="checkbox" data-k="' + esc(k) + '"' + (selected.has(k) ? ' checked' : '') + '>' : '') + '</td>' +
      '<td>' + esc(labels[r.mapping].label) + '</td>' +
      '<td class="path">' + esc(r.rel) + (r.warning ? '<div class="warn' + (bad ? ' bad' : '') + '">⚠ ' + esc(r.warning) + '</div>' : '') +
        (r.change === 'deleted' ? '<div class="muted" style="font-size:12px">Deleted locally; left on the server.</div>' : '') + '</td>' +
      '<td><span class="chg ' + r.change + '">' + r.change + '</span></td>' +
      '<td class="date">' + fmt(r.localModified) + '</td>' +
      '<td class="date">' + (r.uploadedAt ? new Date(r.uploadedAt).toLocaleString() : '<span class="muted">never</span>') + '</td>' +
      '<td class="date">' + (r.serverChecked ? (r.serverModified ? fmt(r.serverModified) : '<span class="muted">not on server</span>') : '<span class="muted">' + (s.checkedAt ? 'not re-checked since upload' : 'not checked') + '</span>') + '</td>' +
      '</tr>';
  }).join('') : '<tr><td colspan="7" class="muted">No local changes since the last upload.</td></tr>';

  for (const cb of document.querySelectorAll('#rows input[data-k]')) {
    cb.onchange = () => { cb.checked ? selected.add(cb.dataset.k) : selected.delete(cb.dataset.k); updatePush(); };
  }

  $('serverOnly').innerHTML = s.serverOnly.length ? '<h2>On the server only (' + s.serverOnly.length + ')</h2>' +
    '<div class="muted" style="margin-bottom:6px">No local copy. Uploads never touch these.</div><table><tbody>' +
    s.serverOnly.map(o => '<tr><td>' + esc(labels[o.mapping].label) + '</td><td class="path">' + esc(o.rel) + '</td><td class="date">' + fmt(o.serverModified) + '</td></tr>').join('') +
    '</tbody></table>' : '';
  updatePush();
}

function updatePush() {
  $('push').textContent = 'Upload selected (' + selected.size + ')';
  $('push').disabled = busy || selected.size === 0;
  const all = status ? status.rows.filter(r => r.uploadable).length : 0;
  $('selAll').checked = all > 0 && selected.size === all;
}

$('selAll').onchange = () => {
  selected.clear();
  if ($('selAll').checked) for (const r of status.rows) if (r.uploadable) selected.add(key(r));
  render();
};
$('showAll').onchange = render;
$('refresh').onclick = () => api('GET', '/api/status');
$('check').onclick = () => startJob('/api/check');
$('backup').onclick = () => {
  if (confirm('Download a full copy of the server folders into .wp-sync/backups/?')) startJob('/api/backup');
};
$('cancel').onclick = () => api('POST', '/api/cancel');
$('push').onclick = () => {
  const files = status.rows.filter(r => selected.has(key(r)));
  const warned = files.filter(r => r.warning);
  let msg = 'Upload ' + files.length + ' file(s) to ' + status.host + '?\n\n' +
    files.slice(0, 25).map(r => '  ' + r.change + '  ' + r.mapping + '/' + r.rel).join('\n') +
    (files.length > 25 ? '\n  … and ' + (files.length - 25) + ' more' : '') +
    '\n\nThe server copies are downloaded to .wp-sync/backups/ first.';
  if (warned.length) msg += '\n\n⚠ ' + warned.length + ' of them have server warnings (see the table).';
  else if (!status.checkedAt) msg += '\n\nServer dates were not checked, so changes made directly on the server would not be flagged.';
  if (!confirm(msg)) return;
  startJob('/api/push', { files: files.map(r => ({ mapping: r.mapping, rel: r.rel })) });
};
$('quit').onclick = async () => { await api('POST', '/api/quit'); document.body.innerHTML = '<p>Stopped. You can close this tab.</p>'; };

(async () => {
  const j = await api('GET', '/api/status');
  if (j && j.job && j.job.running) { setBusy(true); watch(j.job); }   // page reloaded mid-operation
})();
</script>
</body>
</html>
''';
