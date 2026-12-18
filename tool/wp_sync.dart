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

  Future<Uint8List> _ssh(String command, {List<int>? input}) async {
    final p = await Process.start(sshExe, [
      '-o',
      'BatchMode=yes',
      host,
      command,
    ]);
    final out = p.stdout.fold<BytesBuilder>(
      BytesBuilder(copy: false),
      (b, d) => b..add(d),
    );
    final err = p.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .join();
    try {
      if (input != null) p.stdin.add(input);
      await p.stdin.close();
    } on Object {
      // The process ended early; its exit code and stderr say why.
    }
    final code = await p.exitCode;
    final bytes = (await out).takeBytes();
    final message = (await err).trim();
    if (code != 0) {
      throw WpSyncException(
        'ssh $host failed (exit $code)${message.isEmpty ? '' : ': $message'}',
      );
    }
    return bytes;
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
  Future<void> check(void Function(String) log) async {
    for (final m in mappings) {
      log('Reading server dates in ${m.remote} ...');
      final bytes = await _ssh(
        'if [ -d ${_q(m.remote)} ]; then cd ${_q(m.remote)} && $_listCmd; fi',
      );
      _checked[m.id] = _parseListing(bytes);
      log('  ${_checked[m.id]!.length} files on server');
    }
    _checkedAt = DateTime.now();
  }

  /// Downloads a full copy of every mapped server folder.
  Future<void> backupFull(void Function(String) log) async {
    final dir = Directory('$_stateDir/backups/${_stamp()}-full')
      ..createSync(recursive: true);
    for (final m in mappings) {
      final slash = m.remote.lastIndexOf('/');
      final parent = m.remote.substring(0, slash);
      final base = m.remote.substring(slash + 1);
      log('Backing up ${m.remote} ...');
      final bytes = await _ssh(
        'if [ -d ${_q(m.remote)} ]; then '
        'tar -czf - -C ${_q(parent)} ${_q(base)}; fi',
      );
      if (bytes.isEmpty) {
        log('  not on the server yet, nothing to back up');
        continue;
      }
      final f = File('${dir.path}/${m.id}.tar.gz')..writeAsBytesSync(bytes);
      log('  saved ${f.path} (${_kb(bytes.length)})');
    }
    _state['lastFullBackup'] = DateTime.now().toIso8601String();
    _state['lastFullBackupPath'] = dir.path;
    _saveState();
  }

  /// Backs up, then uploads, the given files. [selection] maps a mapping id
  /// to paths relative to that mapping's local folder.
  Future<int> push(
    Map<String, Set<String>> selection,
    void Function(String) log,
  ) async {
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
      log('Backing up ${files.length} server file(s) in ${m.remote} ...');
      final backup = await _ssh(
        'd=${_q(m.remote)}; [ -d "\$d" ] || exit 0; cd "\$d" || exit 1; '
        r'l=$(mktemp) || exit 1; '
        r'while IFS= read -r f; do [ -f "$f" ] && printf "%s\n" "$f"; done > "$l"; '
        r'if [ -s "$l" ]; then tar -czf - -T "$l"; s=$?; else s=0; fi; '
        r'rm -f "$l"; exit $s',
        input: utf8.encode('${files.join('\n')}\n'),
      );
      if (backup.isNotEmpty) {
        final dir = Directory('$_stateDir/backups/$stamp-push')
          ..createSync(recursive: true);
        final f = File('${dir.path}/${m.id}.tar.gz')..writeAsBytesSync(backup);
        log('  saved ${f.path}');
      } else {
        log('  none of them exist on the server yet');
      }

      // 2. Upload. -m stamps each file with the upload time on the server.
      final entries = <(String, Uint8List)>[];
      final hashes = <String, String>{};
      for (final rel in files) {
        final bytes = await File('${m.local}/$rel').readAsBytes();
        entries.add((rel, bytes));
        hashes[rel] = _hash(bytes);
      }
      log('Uploading ${files.length} file(s) to ${m.remote} ...');
      final listing = _parseListing(
        await _ssh(
          'mkdir -p ${_q(m.remote)} && cd ${_q(m.remote)} && '
          'tar -xzmf - && $_listCmd',
          input: gzip.encode(_tar(entries)),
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
        log('  uploaded $rel');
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

  static String _kb(int bytes) => '${(bytes / 1024).toStringAsFixed(1)} KB';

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
      await sync.check(_out);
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
      await sync.backupFull(_out);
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
      final n = await sync.push(sel, _out);
      _out('Done: $n file(s) uploaded.');
    default:
      _out('Unknown command "$cmd". Use: status | check | backup | push');
      return 64;
  }
  return 0;
}

// ------------------------------------------------------------------- GUI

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

  // Requests are handled one at a time, so two uploads can never overlap.
  await for (final req in server) {
    final quit = await _handle(req, sync, token);
    if (quit) break;
  }
  await server.close(force: true);
}

Future<bool> _handle(HttpRequest req, WpSync sync, String token) async {
  final res = req.response;
  var quit = false;
  final log = <String>[];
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
    if (!path.startsWith('/api/') || req.headers.value('x-token') != token) {
      res.statusCode = HttpStatus.forbidden;
      return false;
    }
    final body = req.method == 'POST'
        ? await utf8.decoder.bind(req).join()
        : '';
    switch ((req.method, path)) {
      case ('GET', '/api/status'):
        break;
      case ('POST', '/api/check'):
        await sync.check(log.add);
      case ('POST', '/api/backup'):
        await sync.backupFull(log.add);
      case ('POST', '/api/push'):
        final files =
            (jsonDecode(body) as Map<String, dynamic>)['files'] as List;
        final sel = <String, Set<String>>{};
        for (final f in files.cast<Map<String, dynamic>>()) {
          sel
              .putIfAbsent(f['mapping'] as String, () => {})
              .add(f['rel'] as String);
        }
        final n = await sync.push(sel, log.add);
        log.add('Done: $n file(s) uploaded.');
      case ('POST', '/api/quit'):
        quit = true;
        _json(res, {
          'log': ['Stopped. You can close this tab.'],
        });
        return true;
      default:
        res.statusCode = HttpStatus.notFound;
        _json(res, {'error': 'Not found'});
        return false;
    }
    _json(res, {'log': log, 'status': await sync.statusJson()});
  } on Object catch (e) {
    res.statusCode = e is WpSyncException ? 400 : 500;
    _json(res, {'error': e.toString(), 'log': log});
  } finally {
    await res.close();
  }
  return quit;
}

void _json(HttpResponse res, Object value) {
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
}

const _page = r'''<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>DriveLife WP sync</title>
<style>
  :root { color-scheme: light dark; --muted:#6b7280; --line:#e5e7eb; --warn:#b45309; --bad:#b91c1c; --ok:#047857; }
  @media (prefers-color-scheme: dark) { :root { --line:#374151; --muted:#9ca3af; --warn:#f59e0b; --bad:#f87171; --ok:#34d399; } }
  body { font: 14px/1.45 system-ui, sans-serif; margin: 0; padding: 20px 24px 40px; }
  h1 { font-size: 18px; margin: 0 0 4px; }
  .sub { color: var(--muted); margin-bottom: 16px; }
  .bar { display: flex; gap: 8px; flex-wrap: wrap; align-items: center; margin-bottom: 12px; }
  button { font: inherit; padding: 6px 12px; border-radius: 6px; border: 1px solid var(--line); background: transparent; cursor: pointer; }
  button.primary { background: #2563eb; border-color: #2563eb; color: #fff; }
  button:disabled { opacity: .5; cursor: default; }
  label.opt { color: var(--muted); margin-left: 8px; }
  table { border-collapse: collapse; width: 100%; }
  th, td { text-align: left; padding: 6px 8px; border-bottom: 1px solid var(--line); vertical-align: top; }
  th { font-weight: 600; color: var(--muted); font-size: 12px; text-transform: uppercase; letter-spacing: .03em; }
  td.path { font-family: ui-monospace, Consolas, monospace; word-break: break-all; }
  td.date { white-space: nowrap; }
  .chg { font-size: 12px; padding: 1px 6px; border-radius: 4px; border: 1px solid var(--line); }
  .added { color: var(--ok); } .modified { color: #2563eb; } .deleted { color: var(--muted); }
  .warn { color: var(--warn); font-size: 12px; }
  .warn.bad { color: var(--bad); }
  .muted { color: var(--muted); }
  h2 { font-size: 15px; margin: 24px 0 8px; }
  pre#log { background: rgba(127,127,127,.1); padding: 10px; border-radius: 6px; max-height: 220px; overflow: auto; white-space: pre-wrap; }
  .notice { border: 1px solid var(--warn); color: var(--warn); padding: 8px 12px; border-radius: 6px; margin-bottom: 12px; }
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
  <span id="busy" class="muted"></span>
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
let status = null;
const selected = new Set();
const $ = id => document.getElementById(id);
const esc = s => String(s).replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const fmt = ms => ms == null ? '<span class="muted">–</span>' : new Date(ms).toLocaleString();
const key = r => r.mapping + '|' + r.rel;

function log(lines) {
  if (!lines || !lines.length) return;
  const el = $('log');
  el.textContent += lines.join('\n') + '\n';
  el.scrollTop = el.scrollHeight;
}

async function api(method, path, body) {
  setBusy(true);
  try {
    const r = await fetch(path, { method, headers: { 'x-token': TOKEN, 'content-type': 'application/json' },
      body: body ? JSON.stringify(body) : undefined });
    const j = await r.json();
    log(j.log);
    if (!r.ok) { log(['ERROR: ' + j.error]); alert(j.error); return null; }
    if (j.status) { status = j.status; render(); }
    return j;
  } catch (e) { log(['ERROR: ' + e]); alert(String(e)); return null; }
  finally { setBusy(false); }
}

function setBusy(b) {
  for (const id of ['refresh','check','backup','push']) $(id).disabled = b;
  $('busy').textContent = b ? 'Working…' : '';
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
  $('push').disabled = selected.size === 0;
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
$('check').onclick = () => api('POST', '/api/check');
$('backup').onclick = () => {
  if (confirm('Download a full copy of the server folders into .wp-sync/backups/?')) api('POST', '/api/backup');
};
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
  api('POST', '/api/push', { files: files.map(r => ({ mapping: r.mapping, rel: r.rel })) })
    .then(j => { if (j) selected.clear(); render(); });
};
$('quit').onclick = async () => { await api('POST', '/api/quit'); document.body.innerHTML = '<p>Stopped. You can close this tab.</p>'; };

api('GET', '/api/status');
</script>
</body>
</html>
''';
