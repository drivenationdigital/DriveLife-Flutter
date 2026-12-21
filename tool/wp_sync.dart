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
    var errShown = 0;
    final r = await _spawn(
      exe,
      [..._sshOptions, if (compress) '-C', host, 'bash -s'],
      input: input == null ? script : [...script, ...input],
      stallAfter: stallLimit,
      onStart: (proc) => p.process = proc,
      onOut: (n) => countOut ? p.advance(n) : p.touch(),
      onIn: (n) => countIn ? p.advance(n) : p.touch(),
      onErr: (line) {
        // A failing tar reports every file; the log needs only a few.
        if (++errShown <= 8) {
          p.say('  ssh: $line');
        } else if (errShown == 9) {
          p.say('  ssh: ...');
        }
      },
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
      final denied = r.err.where((l) => l.contains('Permission denied'));
      if (denied.isNotEmpty) {
        // "File exists" is tar failing to replace a file in a folder it
        // cannot write: the same problem.
        final refused = r.err
            .where(
              (l) =>
                  l.contains('Permission denied') || l.contains('File exists'),
            )
            .length;
        throw WpSyncException(
          'The server refused to write $refused file(s) or folder(s), e.g. '
          '${denied.first.replaceFirst('tar: ', '')}. '
          'They are owned by a different user than the one `ssh $host` logs '
          'in as, usually because they were uploaded with the master user. '
          'Fix the ownership on the server (Cloudways: the application\'s '
          'Application Settings, reset file permissions), then upload again. '
          'Nothing was recorded as uploaded for this folder.',
        );
      }
      final shown = r.err.take(5).join(' / ');
      final more = r.err.length > 5 ? ' (+${r.err.length - 5} more)' : '';
      throw WpSyncException(
        'ssh $host failed (exit ${r.code})'
        '${r.err.isEmpty ? '' : ': $shown$more'}',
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
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>DriveLife WP sync</title>
<style>
  :root {
    color-scheme: light dark;
    --bg: #f6f7f9; --card: #ffffff; --text: #111827; --muted: #6b7280; --faint: #9ca3af;
    --line: #e5e7eb; --hover: #f3f4f6; --accent: #2563eb; --accent-soft: #dbeafe;
    --ok: #059669; --ok-soft: #d1fae5; --mod: #2563eb; --mod-soft: #dbeafe;
    --del: #6b7280; --del-soft: #f3f4f6; --warn: #b45309; --warn-soft: #fef3c7;
    --bad: #dc2626; --bad-soft: #fee2e2; --srv: #7c3aed; --srv-soft: #ede9fe;
    --shadow: 0 1px 2px rgba(16,24,40,.05), 0 1px 3px rgba(16,24,40,.08);
    --radius: 12px;
  }
  @media (prefers-color-scheme: dark) {
    :root {
      --bg: #0b0d12; --card: #141821; --text: #e5e7eb; --muted: #9ca3af; --faint: #6b7280;
      --line: #252b37; --hover: #1b2130; --accent: #3b82f6; --accent-soft: #1e293b;
      --ok: #34d399; --ok-soft: #06291f; --mod: #60a5fa; --mod-soft: #10213b;
      --del: #9ca3af; --del-soft: #1f2430; --warn: #fbbf24; --warn-soft: #2a1f05;
      --bad: #f87171; --bad-soft: #2c1010; --srv: #a78bfa; --srv-soft: #1f1736;
      --shadow: 0 1px 2px rgba(0,0,0,.4);
    }
  }
  * { box-sizing: border-box; }
  [hidden] { display: none !important; }
  body { margin: 0; background: var(--bg); color: var(--text); font: 14px/1.45 ui-sans-serif, system-ui, -apple-system, "Segoe UI", sans-serif; }
  .wrap { max-width: 1200px; margin: 0 auto; padding: 24px 24px 120px; }
  header { display: flex; align-items: flex-start; justify-content: space-between; gap: 16px; margin-bottom: 20px; }
  h1 { font-size: 20px; margin: 0; letter-spacing: -.01em; }
  .meta { color: var(--muted); margin-top: 4px; font-size: 13px; }
  .meta b { color: var(--text); font-weight: 600; }
  .pill { display: inline-flex; align-items: center; gap: 6px; padding: 4px 10px; border-radius: 999px; background: var(--card); border: 1px solid var(--line); font-size: 12px; color: var(--muted); white-space: nowrap; box-shadow: var(--shadow); }
  .dot { width: 8px; height: 8px; border-radius: 50%; background: var(--ok); }
  .cards { display: grid; grid-template-columns: repeat(5, 1fr); gap: 12px; margin-bottom: 16px; }
  .card { background: var(--card); border: 1px solid var(--line); border-radius: var(--radius); box-shadow: var(--shadow); }
  .stat { padding: 14px 16px; }
  .stat .n { font-size: 24px; font-weight: 650; letter-spacing: -.02em; }
  .stat .l { color: var(--muted); font-size: 12px; margin-top: 2px; }
  .stat.added .n { color: var(--ok); } .stat.modified .n { color: var(--mod); }
  .stat.deleted .n { color: var(--del); } .stat.warn .n { color: var(--warn); } .stat.sel .n { color: var(--accent); }
  .notice { display: flex; gap: 10px; padding: 12px 14px; border-radius: var(--radius); background: var(--warn-soft); color: var(--warn); border: 1px solid color-mix(in srgb, var(--warn) 35%, transparent); margin-bottom: 16px; }
  .toolbar { display: flex; flex-wrap: wrap; gap: 8px; align-items: center; padding: 10px; margin-bottom: 12px; }
  .toolbar .grow { flex: 1; }
  button { font: inherit; font-weight: 500; padding: 7px 12px; border-radius: 8px; border: 1px solid var(--line); background: var(--card); color: var(--text); cursor: pointer; display: inline-flex; align-items: center; gap: 6px; }
  button:hover:not(:disabled) { background: var(--hover); }
  button.primary { background: var(--accent); border-color: var(--accent); color: #fff; }
  button.primary:hover:not(:disabled) { filter: brightness(1.08); background: var(--accent); }
  button:disabled { opacity: .45; cursor: default; }
  button svg { width: 15px; height: 15px; }
  input[type=search] { font: inherit; padding: 7px 10px; border-radius: 8px; border: 1px solid var(--line); background: var(--bg); color: var(--text); min-width: 220px; }
  label.toggle { color: var(--muted); display: inline-flex; gap: 6px; align-items: center; font-size: 13px; cursor: pointer; user-select: none; }
  input[type=checkbox] { width: 15px; height: 15px; accent-color: var(--accent); margin: 0; cursor: pointer; }
  .job { padding: 14px 16px; margin-bottom: 12px; }
  .job.failed { border-color: var(--bad); }
  .jobtop { display: flex; align-items: center; gap: 12px; margin-bottom: 10px; }
  .jobtop .grow { flex: 1; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .track { height: 6px; background: var(--hover); border-radius: 999px; overflow: hidden; }
  .fill { height: 100%; width: 0; background: var(--accent); border-radius: 999px; transition: width .3s; }
  .fill.indet { width: 30%; animation: slide 1.2s infinite ease-in-out; }
  .fill.done { background: var(--ok); } .fill.failed { background: var(--bad); }
  @keyframes slide { from { margin-left: -30%; } to { margin-left: 100%; } }
  #jobIdle, #jobErr { margin-top: 8px; font-size: 13px; }
  #jobIdle { color: var(--warn); } #jobErr { color: var(--bad); }
  .tree { overflow: hidden; }
  .thead, .row { display: grid; grid-template-columns: minmax(0, 1fr) 110px 150px 150px 150px; align-items: center; gap: 12px; padding: 0 16px; }
  .thead { height: 38px; font-size: 11px; text-transform: uppercase; letter-spacing: .05em; color: var(--muted); font-weight: 600; border-bottom: 1px solid var(--line); background: color-mix(in srgb, var(--hover) 60%, transparent); }
  .row { min-height: 36px; border-bottom: 1px solid var(--line); }
  .row:last-child { border-bottom: 0; }
  .row:hover { background: var(--hover); }
  .row.root { background: color-mix(in srgb, var(--hover) 70%, transparent); min-height: 52px; }
  .row.root .name { grid-column: 1 / -1; }
  .name { display: flex; align-items: center; gap: 8px; min-width: 0; }
  .name .label { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .row.root .label, .row.dir .label { flex: none; max-width: 60%; }
  .row.root .sub { display: block; margin: 0; font-size: 11.5px; overflow: hidden; text-overflow: ellipsis; }
  .row.file .label { font-family: ui-monospace, "Cascadia Code", Consolas, monospace; font-size: 13px; }
  .row.dir .label, .row.root .label { font-weight: 600; cursor: pointer; }
  .sub { color: var(--muted); font-weight: 400; font-size: 12px; margin-left: 6px; }
  .chev { width: 16px; height: 16px; flex: none; color: var(--muted); cursor: pointer; transition: transform .15s; }
  .chev.open { transform: rotate(90deg); }
  .ico { width: 16px; height: 16px; flex: none; color: var(--faint); }
  .row.dir .ico, .row.root .ico { color: #f59e0b; }
  .spacer { width: 15px; flex: none; }
  .counts { display: inline-flex; gap: 4px; margin-left: 8px; }
  .badge { display: inline-flex; align-items: center; height: 20px; padding: 0 8px; border-radius: 999px; font-size: 11px; font-weight: 600; white-space: nowrap; }
  .b-added { color: var(--ok); background: var(--ok-soft); }
  .b-modified { color: var(--mod); background: var(--mod-soft); }
  .b-deleted { color: var(--del); background: var(--del-soft); }
  .b-unchanged { color: var(--faint); background: transparent; border: 1px solid var(--line); }
  .b-server { color: var(--srv); background: var(--srv-soft); }
  .b-warn { color: var(--warn); background: var(--warn-soft); }
  .date { color: var(--muted); font-size: 12.5px; white-space: nowrap; font-variant-numeric: tabular-nums; }
  .date.newer { color: var(--bad); font-weight: 600; }
  .warnline { grid-column: 1 / -1; padding: 0 0 8px; font-size: 12.5px; color: var(--warn); display: flex; gap: 6px; align-items: center; }
  .warnline.bad { color: var(--bad); }
  .empty { padding: 40px 16px; text-align: center; color: var(--muted); }
  .empty b { display: block; color: var(--text); font-size: 15px; margin-bottom: 4px; }
  details.log { margin-top: 16px; }
  details.log summary { cursor: pointer; padding: 12px 16px; font-weight: 600; list-style: none; display: flex; justify-content: space-between; }
  details.log summary::-webkit-details-marker { display: none; }
  pre#log { margin: 0; padding: 12px 16px; border-top: 1px solid var(--line); max-height: 300px; overflow: auto; white-space: pre-wrap; font: 12.5px/1.5 ui-monospace, Consolas, monospace; color: var(--muted); }
  .actionbar { position: fixed; left: 0; right: 0; bottom: 0; background: color-mix(in srgb, var(--card) 92%, transparent); backdrop-filter: blur(8px); border-top: 1px solid var(--line); }
  .actionbar .inner { max-width: 1200px; margin: 0 auto; padding: 12px 24px; display: flex; align-items: center; gap: 12px; }
  .actionbar .grow { flex: 1; color: var(--muted); font-size: 13px; }
  .actionbar .grow b { color: var(--text); }
  @media (max-width: 900px) {
    .cards { grid-template-columns: repeat(2, 1fr); }
    .thead, .row { grid-template-columns: minmax(0, 1fr) 100px 140px; }
    .thead > :nth-child(n+4), .row > .date:nth-of-type(n+3) { display: none; }
  }
</style>
</head>
<body>
<svg width="0" height="0" style="position:absolute">
  <symbol id="i-chev" viewBox="0 0 20 20"><path fill="currentColor" d="M7.3 4.3a1 1 0 0 1 1.4 0l5 5a1 1 0 0 1 0 1.4l-5 5a1 1 0 1 1-1.4-1.4L11.6 10 7.3 5.7a1 1 0 0 1 0-1.4z"/></symbol>
  <symbol id="i-dir" viewBox="0 0 20 20"><path fill="currentColor" d="M2 5.5A1.5 1.5 0 0 1 3.5 4h4l1.6 1.8h7.4A1.5 1.5 0 0 1 18 7.3v7.2a1.5 1.5 0 0 1-1.5 1.5h-13A1.5 1.5 0 0 1 2 14.5z"/></symbol>
  <symbol id="i-file" viewBox="0 0 20 20"><path fill="currentColor" d="M5 2.5A1.5 1.5 0 0 0 3.5 4v12A1.5 1.5 0 0 0 5 17.5h10a1.5 1.5 0 0 0 1.5-1.5V7.2L11.8 2.5zm6 .9L15.6 8H12a1 1 0 0 1-1-1z" opacity=".85"/></symbol>
  <symbol id="i-server" viewBox="0 0 20 20"><path fill="currentColor" d="M3 4.5A1.5 1.5 0 0 1 4.5 3h11A1.5 1.5 0 0 1 17 4.5v3A1.5 1.5 0 0 1 15.5 9h-11A1.5 1.5 0 0 1 3 7.5zm0 8A1.5 1.5 0 0 1 4.5 11h11a1.5 1.5 0 0 1 1.5 1.5v3a1.5 1.5 0 0 1-1.5 1.5h-11A1.5 1.5 0 0 1 3 15.5zM6 6a1 1 0 1 0 0-.01zm0 8a1 1 0 1 0 0-.01z"/></symbol>
  <symbol id="i-refresh" viewBox="0 0 20 20"><path fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" d="M16 10a6 6 0 1 1-1.8-4.3M16 3.5v3h-3"/></symbol>
  <symbol id="i-clock" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><circle cx="10" cy="10" r="7"/><path d="M10 6v4l2.5 2"/></g></symbol>
  <symbol id="i-down" viewBox="0 0 20 20"><path fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" d="M10 3v10m-4-4 4 4 4-4M4 16h12"/></symbol>
  <symbol id="i-up" viewBox="0 0 20 20"><path fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" d="M10 15V5M6 9l4-4 4 4M4 17h12"/></symbol>
  <symbol id="i-warn" viewBox="0 0 20 20"><path fill="currentColor" d="M8.3 3.2a2 2 0 0 1 3.4 0l6 10.4A2 2 0 0 1 16 16.6H4a2 2 0 0 1-1.7-3zM10 7a1 1 0 0 0-1 1v3a1 1 0 1 0 2 0V8a1 1 0 0 0-1-1zm0 6.5a1 1 0 1 0 0 2 1 1 0 0 0 0-2z"/></symbol>
</svg>
<div class="wrap">
  <header>
    <div>
      <h1>DriveLife WP sync</h1>
      <div class="meta" id="meta">Loading…</div>
    </div>
    <span class="pill" id="host"><span class="dot"></span><span></span></span>
  </header>

  <div class="cards">
    <div class="card stat modified"><div class="n" id="cModified">–</div><div class="l">Modified</div></div>
    <div class="card stat added"><div class="n" id="cAdded">–</div><div class="l">New</div></div>
    <div class="card stat deleted"><div class="n" id="cDeleted">–</div><div class="l">Deleted locally</div></div>
    <div class="card stat warn"><div class="n" id="cWarn">–</div><div class="l">Server warnings</div></div>
    <div class="card stat sel"><div class="n" id="cSel">0</div><div class="l">Selected to upload</div></div>
  </div>

  <div id="notice"></div>

  <div class="card job" id="job" hidden>
    <div class="jobtop">
      <div class="grow"><b id="jobName"></b> <span class="sub" id="jobPhase"></span></div>
      <span id="jobStats" class="date"></span>
      <button id="cancel">Cancel</button>
    </div>
    <div class="track"><div id="fill" class="fill"></div></div>
    <div id="jobIdle"></div>
    <div id="jobErr"></div>
  </div>

  <div class="card toolbar">
    <button id="refresh" title="Rescan php-api/ for changes (no server contact)"><svg><use href="#i-refresh"/></svg>Refresh</button>
    <button id="check" title="Read modified dates from the server"><svg><use href="#i-clock"/></svg>Check server dates</button>
    <button id="backup" title="Download a full copy of the server folders"><svg><use href="#i-down"/></svg>Back up server</button>
    <span class="grow"></span>
    <input type="search" id="q" placeholder="Filter files…">
    <label class="toggle"><input type="checkbox" id="showAll"> Show unchanged</label>
    <button id="expandAll" title="Expand all folders">Expand</button>
    <button id="collapseAll" title="Collapse all folders">Collapse</button>
  </div>

  <div class="card tree">
    <div class="thead"><div>Name</div><div>Status</div><div>Local modified</div><div>Last uploaded</div><div>Server modified</div></div>
    <div id="tree"></div>
  </div>

  <details class="card log" id="logBox">
    <summary><span>Activity log</span><span class="date" id="logHint"></span></summary>
    <pre id="log"></pre>
  </details>
  <p style="margin-top:16px"><button id="quit">Quit tool</button></p>
</div>

<div class="actionbar">
  <div class="inner">
    <div class="grow" id="selInfo">Nothing selected.</div>
    <button id="clearSel">Clear</button>
    <button id="push" class="primary"><svg><use href="#i-up"/></svg>Upload selected</button>
  </div>
</div>

<script>
const TOKEN = '__TOKEN__';
let status = null, busy = false, pollTimer = null, history = '';
const selected = new Set();
const toggled = new Map();          // dir path -> expanded (user's choice)
const $ = id => document.getElementById(id);
const esc = s => String(s).replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const key = r => r.mapping + '|' + r.rel;
const size = n => n < 1048576 ? (n / 1024).toFixed(0) + ' KB' : (n / 1048576).toFixed(1) + ' MB';
const secs = ms => { const s = Math.floor(ms / 1000); return Math.floor(s / 60) + ':' + String(s % 60).padStart(2, '0'); };
const icon = (id, cls) => '<svg class="' + cls + '"><use href="#' + id + '"/></svg>';
function when(ms) {
  if (ms == null) return '';
  const d = new Date(ms), now = new Date();
  const sameDay = d.toDateString() === now.toDateString();
  const t = d.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
  return sameDay ? 'Today ' + t : d.toLocaleDateString([], { day: 'numeric', month: 'short', year: d.getFullYear() === now.getFullYear() ? undefined : 'numeric' }) + ', ' + t;
}
const dateCell = (ms, empty, cls) => ms == null
  ? '<div class="date">' + (empty || '–') + '</div>'
  : '<div class="date ' + (cls || '') + '" title="' + esc(new Date(ms).toLocaleString()) + '">' + when(ms) + '</div>';

function showLog(extra) {
  const el = $('log');
  const atEnd = el.scrollTop + el.clientHeight >= el.scrollHeight - 4;
  el.textContent = history + (extra || '');
  if (atEnd) el.scrollTop = el.scrollHeight;
  $('logHint').textContent = el.textContent.trim() ? el.textContent.trim().split('\n').length + ' lines' : '';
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
  for (const id of ['refresh', 'check', 'backup']) $(id).disabled = b;
  updateSel();
}

async function startJob(path, body) {
  setBusy(true);
  $('logBox').open = true;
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
    catch (e) { return; }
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
}

function renderJob(job) {
  if (!job) return;
  $('job').hidden = false;
  const failed = job.error && !job.cancelled;
  $('job').className = 'card job' + (failed ? ' failed' : '');
  $('jobName').textContent = job.name;
  $('jobPhase').textContent = job.phase;
  const fill = $('fill');
  let stats = '';
  if (!job.running) {
    fill.className = 'fill ' + (job.error ? 'failed' : 'done');
    fill.style.width = '100%';
  } else if (job.total) {
    const pct = Math.min(99, Math.floor(job.done * 100 / job.total));
    fill.className = 'fill'; fill.style.width = pct + '%';
    stats = size(job.done) + ' of ~' + size(job.total) + ' · ' + pct + '%';
  } else {
    fill.className = 'fill indet'; fill.style.width = '';
    if (job.done) stats = size(job.done);
  }
  $('jobStats').textContent = (stats ? stats + ' · ' : '') + secs(job.elapsedMs);
  $('cancel').hidden = !job.running;
  $('jobIdle').textContent = job.running && job.idleMs > 20000
    ? 'Nothing received from the server for ' + Math.round(job.idleMs / 1000) + ' s. It stops by itself after 60 s, or you can Cancel.' : '';
  $('jobErr').textContent = failed ? job.error : '';
  if (job.running) showLog(job.log.join('\n') + '\n');
}

// ---- tree

function buildTree() {
  const q = $('q').value.trim().toLowerCase();
  const showAll = $('showAll').checked;
  const roots = [];
  const byId = {};
  for (const m of status.mappings) {
    const root = { kind: 'root', name: m.label, sub: m.local + '  →  ' + m.remote, path: m.id, dirs: new Map(), files: [] };
    roots.push(root); byId[m.id] = root;
  }
  const add = (r) => {
    if (q && !r.rel.toLowerCase().includes(q)) return;
    const parts = r.rel.split('/');
    let node = byId[r.mapping];
    for (let i = 0; i < parts.length - 1; i++) {
      const p = node.path + '/' + parts[i];
      if (!node.dirs.has(parts[i])) node.dirs.set(parts[i], { kind: 'dir', name: parts[i], path: p, dirs: new Map(), files: [] });
      node = node.dirs.get(parts[i]);
    }
    node.files.push({ ...r, name: parts[parts.length - 1] });
  };
  for (const r of status.rows) if (showAll || r.change !== 'unchanged' || r.warning) add(r);
  for (const o of status.serverOnly) add({ ...o, change: 'server', uploadable: false });
  const stats = (n) => {
    const s = { added: 0, modified: 0, deleted: 0, server: 0, warn: 0, total: 0, keys: [] };
    for (const f of n.files) {
      s.total++;
      if (s[f.change] != null && f.change !== 'total') s[f.change]++;
      if (f.warning) s.warn++;
      if (f.uploadable) s.keys.push(key(f));
    }
    for (const d of n.dirs.values()) {
      const c = stats(d);
      for (const k of ['added', 'modified', 'deleted', 'server', 'warn', 'total']) s[k] += c[k];
      s.keys.push(...c.keys);
    }
    n.stats = s;
    return s;
  };
  roots.forEach(stats);
  return roots;
}

function isOpen(n) {
  if (toggled.has(n.path)) return toggled.get(n.path);
  if (n.kind === 'root') return true;
  const s = n.stats;
  return $('q').value.trim() !== '' || s.added + s.modified + s.deleted + s.warn + s.server > 0;
}

function countBadges(s) {
  const b = [];
  if (s.modified) b.push('<span class="badge b-modified">' + s.modified + ' modified</span>');
  if (s.added) b.push('<span class="badge b-added">' + s.added + ' new</span>');
  if (s.deleted) b.push('<span class="badge b-deleted">' + s.deleted + ' deleted</span>');
  if (s.server) b.push('<span class="badge b-server">' + s.server + ' server only</span>');
  if (s.warn) b.push('<span class="badge b-warn">' + s.warn + ' warning' + (s.warn > 1 ? 's' : '') + '</span>');
  return b.length ? '<span class="counts">' + b.join('') + '</span>' : '';
}

function dirCheckbox(n) {
  if (!n.stats.keys.length) return '<span class="spacer"></span>';
  const on = n.stats.keys.filter(k => selected.has(k)).length;
  return '<input type="checkbox" data-dir="' + esc(n.path) + '"' + (on && on === n.stats.keys.length ? ' checked' : '') +
    (on && on < n.stats.keys.length ? ' data-ind="1"' : '') + ' title="Select all uploadable files in this folder">';
}

const LABEL = { added: 'New', modified: 'Modified', deleted: 'Deleted locally', unchanged: 'Unchanged', server: 'Server only' };

function renderNode(n, depth, out) {
  if (n.stats.total === 0 && n.kind !== 'root') return;
  const open = isOpen(n);
  const pad = 'padding-left:' + (depth * 20) + 'px';
  out.push('<div class="row ' + n.kind + '"><div class="name" style="' + pad + '">' +
    '<svg class="chev' + (open ? ' open' : '') + '" data-toggle="' + esc(n.path) + '"><use href="#i-chev"/></svg>' +
    dirCheckbox(n) + icon(n.kind === 'root' ? 'i-server' : 'i-dir', 'ico') +
    '<span class="label" data-toggle="' + esc(n.path) + '">' + esc(n.name) +
    (n.sub ? '<span class="sub">' + esc(n.sub) + '</span>' : '') + '</span>' + countBadges(n.stats) +
    '</div>' + (n.kind === 'root' ? '' : '<div></div><div></div><div></div><div></div>') + '</div>');
  if (!open) return;
  if (n.kind === 'root' && n.stats.total === 0) {
    out.push('<div class="row"><div class="name date" style="padding-left:' + ((depth + 1) * 20 + 24) + 'px">' +
      ($('q').value.trim() ? 'No matching files.' : 'No changes since the last upload.') + '</div></div>');
    return;
  }
  const dirs = [...n.dirs.values()].sort((a, b) => a.name.localeCompare(b.name));
  for (const d of dirs) renderNode(d, depth + 1, out);
  const files = n.files.sort((a, b) => a.name.localeCompare(b.name));
  for (const f of files) {
    const k = key(f);
    const bad = f.warning && /Changed on server|replaces it/.test(f.warning);
    out.push('<div class="row file"><div class="name" style="padding-left:' + ((depth + 1) * 20 + 24) + 'px">' +
      (f.uploadable ? '<input type="checkbox" data-k="' + esc(k) + '"' + (selected.has(k) ? ' checked' : '') + '>' : '<span class="spacer"></span>') +
      icon('i-file', 'ico') + '<span class="label" title="' + esc(f.rel) + '">' + esc(f.name) + '</span></div>' +
      '<div><span class="badge b-' + f.change + '">' + LABEL[f.change] + '</span></div>' +
      dateCell(f.localModified, f.change === 'server' ? 'no local copy' : '') +
      dateCell(f.uploadedAt ? Date.parse(f.uploadedAt) : null, f.change === 'server' ? '–' : 'never') +
      (f.change === 'server' || f.serverChecked
        ? dateCell(f.serverModified, 'not on server', bad ? 'newer' : '')
        : '<div class="date">' + (status.checkedAt ? 'not re-checked' : 'not checked') + '</div>') +
      (f.warning ? '<div class="warnline' + (bad ? ' bad' : '') + '" style="padding-left:' + ((depth + 1) * 20 + 47) + 'px">' + icon('i-warn', 'ico') + esc(f.warning) + '</div>' : '') +
      '</div>');
  }
}

function render() {
  const s = status;
  $('host').lastElementChild.textContent = s.host;
  $('meta').innerHTML = 'Last full backup: <b>' + (s.lastFullBackup ? esc(new Date(s.lastFullBackup).toLocaleString()) : 'none yet') + '</b>' +
    ' &nbsp;·&nbsp; Server dates: <b>' + (s.checkedAt ? 'checked ' + esc(when(s.checkedAt)) : 'not checked') + '</b>';

  const count = c => s.rows.filter(r => r.change === c).length;
  $('cModified').textContent = count('modified');
  $('cAdded').textContent = count('added');
  $('cDeleted').textContent = count('deleted');
  $('cWarn').textContent = s.checkedAt ? s.rows.filter(r => r.warning).length : '–';

  const fresh = s.mappings.filter(m => !m.baselined);
  $('notice').innerHTML = fresh.length ? '<div class="notice">' + icon('i-warn', 'ico') + '<div><b>' +
    fresh.map(m => esc(m.remote)).join(' and ') + '</b> ' + (fresh.length > 1 ? 'have' : 'has') +
    ' not been uploaded to by this tool yet, so every local file there shows as new. ' +
    (s.lastFullBackup ? 'A full backup exists, so you can upload.' : 'Click <b>Back up server</b> first; the first upload is blocked until then.') +
    '</div></div>' : '';

  const valid = new Set(s.rows.filter(r => r.uploadable).map(key));
  for (const k of [...selected]) if (!valid.has(k)) selected.delete(k);

  const out = [];
  for (const root of buildTree()) renderNode(root, 0, out);
  $('tree').innerHTML = out.join('');
  for (const cb of document.querySelectorAll('#tree input[data-ind]')) cb.indeterminate = true;
  updateSel();
}

function updateSel() {
  const n = selected.size;
  $('cSel').textContent = n;
  $('push').disabled = busy || n === 0;
  $('clearSel').disabled = n === 0;
  $('push').lastChild.textContent = n ? 'Upload ' + n + ' file' + (n > 1 ? 's' : '') : 'Upload selected';
  $('selInfo').innerHTML = n ? '<b>' + n + '</b> file' + (n > 1 ? 's' : '') + ' selected. The server copies are backed up before anything is replaced.'
    : 'Tick files or whole folders to upload. Only new and modified files can be selected.';
}

$('tree').addEventListener('click', (e) => {
  const t = e.target.closest('[data-toggle]');
  if (t && !e.target.matches('input')) {
    const path = t.dataset.toggle;
    const tree = buildTree();
    const find = (nodes) => { for (const n of nodes) { if (n.path === path) return n; const f = find([...n.dirs.values()]); if (f) return f; } };
    const node = find(tree);
    toggled.set(path, !(node ? isOpen(node) : true));
    render();
  }
});
$('tree').addEventListener('change', (e) => {
  const cb = e.target;
  if (cb.dataset.k) { cb.checked ? selected.add(cb.dataset.k) : selected.delete(cb.dataset.k); render(); }
  if (cb.dataset.dir) {
    const tree = buildTree();
    const find = (nodes) => { for (const n of nodes) { if (n.path === cb.dataset.dir) return n; const f = find([...n.dirs.values()]); if (f) return f; } };
    const node = find(tree);
    if (node) for (const k of node.stats.keys) cb.checked ? selected.add(k) : selected.delete(k);
    render();
  }
});
function setAll(open) {
  const walk = (n) => { if (n.kind !== 'root') toggled.set(n.path, open); n.dirs.forEach(walk); };
  buildTree().forEach(walk);
  render();
}
$('expandAll').onclick = () => setAll(true);
$('collapseAll').onclick = () => setAll(false);
$('showAll').onchange = render;
$('q').oninput = render;
$('clearSel').onclick = () => { selected.clear(); render(); };
$('refresh').onclick = () => api('GET', '/api/status');
$('check').onclick = () => startJob('/api/check');
$('backup').onclick = () => { if (confirm('Download a full copy of the server folders into .wp-sync/backups/?')) startJob('/api/backup'); };
$('cancel').onclick = () => api('POST', '/api/cancel');
$('push').onclick = () => {
  const files = status.rows.filter(r => selected.has(key(r)));
  const warned = files.filter(r => r.warning);
  let msg = 'Upload ' + files.length + ' file(s) to ' + status.host + '?\n\n' +
    files.slice(0, 25).map(r => '  ' + r.change + '  ' + r.mapping + '/' + r.rel).join('\n') +
    (files.length > 25 ? '\n  … and ' + (files.length - 25) + ' more' : '') +
    '\n\nThe server copies are downloaded to .wp-sync/backups/ first.';
  if (warned.length) msg += '\n\n⚠ ' + warned.length + ' of them have server warnings (see the tree).';
  else if (!status.checkedAt) msg += '\n\nServer dates were not checked, so changes made directly on the server would not be flagged.';
  if (!confirm(msg)) return;
  startJob('/api/push', { files: files.map(r => ({ mapping: r.mapping, rel: r.rel })) });
};
$('quit').onclick = async () => { await api('POST', '/api/quit'); document.body.innerHTML = '<div class="wrap"><h1>Stopped</h1><p class="meta">You can close this tab.</p></div>'; };

(async () => {
  const j = await api('GET', '/api/status');
  if (j && j.job && j.job.running) { setBusy(true); watch(j.job); }
})();
</script>
</body>
</html>
''';
