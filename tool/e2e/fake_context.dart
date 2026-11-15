import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;

import 'package:lumide_api/lumide_api.dart';
import 'package:path/path.dart' as p;

/// Lumide without Lumide: a [LumideContext] that runs real processes and
/// answers the plugin's dialogs from a script, for end-to-end runs against
/// the real Shorebird CLI. Everything the plugin shows is recorded.
class FakeContext implements LumideContext {
  FakeContext({required this.workspace_, required this.storage, this.flutter})
      : shell = FakeShell(),
        window = FakeWindow();

  /// The workspace folder.
  final String workspace_;
  final String storage;

  /// The Flutter SDK root `sdks` resolves and runs.
  final String? flutter;

  @override
  final FakeShell shell;
  @override
  final FakeWindow window;
  @override
  late final FakeWorkspace workspace = FakeWorkspace(workspace_, storage);
  @override
  final FakeLanguages languages = FakeLanguages();
  @override
  final FakeStatusBar statusBar = FakeStatusBar();
  @override
  final FakeCommands commands = FakeCommands();
  @override
  final FakeEditor editor = FakeEditor();
  @override
  final FakeLaunch launch = FakeLaunch();
  @override
  late final FakeSdks sdks = FakeSdks(flutter);
  @override
  final FakeProjects projects = FakeProjects();

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('FakeContext.${invocation.memberName}');
}

class FakeShell implements LumideShell {
  final _processes = <int, io.Process>{};
  final _stdout = <void Function(int, String)>[];
  final _stderr = <void Function(int, String)>[];
  final _exit = <void Function(int, int)>[];

  /// Every command run or spawned, for the log.
  final commands = <String>[];

  @override
  Future<ProcessResult> run(
    String command,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String>? environment,
    String? stdin,
  }) async {
    commands.add('$command ${arguments.join(' ')}');
    final process = await io.Process.start(
      command,
      arguments,
      workingDirectory: workingDirectory,
      environment: environment,
    );
    if (stdin != null) {
      process.stdin.write(stdin);
    }
    await process.stdin.close();
    final out = process.stdout.transform(utf8.decoder).join();
    final err = process.stderr.transform(utf8.decoder).join();
    return ProcessResult(
      exitCode: await process.exitCode,
      stdout: await out,
      stderr: await err,
    );
  }

  @override
  Future<int> spawn(
    String command,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String>? environment,
  }) async {
    commands.add('spawn $command ${arguments.join(' ')}');
    final process = await io.Process.start(
      command,
      arguments,
      workingDirectory: workingDirectory,
      environment: environment,
    );
    final pid = process.pid;
    _processes[pid] = process;
    final out = process.stdout.transform(utf8.decoder).listen((data) {
      for (final listener in [..._stdout]) {
        listener(pid, data);
      }
    }).asFuture<void>();
    final err = process.stderr.transform(utf8.decoder).listen((data) {
      for (final listener in [..._stderr]) {
        listener(pid, data);
      }
    }).asFuture<void>();
    unawaited(() async {
      final code = await process.exitCode;
      await Future.wait([out, err]);
      _processes.remove(pid);
      for (final listener in [..._exit]) {
        listener(pid, code);
      }
    }());
    return pid;
  }

  @override
  Future<void> writeStdin(int pid, String text) async =>
      _processes[pid]?.stdin.write(text);

  @override
  Future<bool> kill(int pid, {LumideProcessSignal? signal}) async =>
      _processes[pid]?.kill() ?? false;

  @override
  LumideDisposable onStdout(void Function(int pid, String data) callback) {
    _stdout.add(callback);
    return LumideDisposable(() => _stdout.remove(callback));
  }

  @override
  LumideDisposable onStderr(void Function(int pid, String data) callback) {
    _stderr.add(callback);
    return LumideDisposable(() => _stderr.remove(callback));
  }

  @override
  LumideDisposable onExit(void Function(int pid, int exitCode) callback) {
    _exit.add(callback);
    return LumideDisposable(() => _exit.remove(callback));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('FakeShell.${invocation.memberName}');
}

/// A message, dialog or pick the plugin showed.
typedef Shown = ({String kind, String text});

class FakeWindow implements LumideWindow {
  /// Picks an item, or null to cancel. Throws when the script has none.
  QuickPickItem? Function(List<QuickPickItem> items, String? placeholder)?
      onQuickPick;
  bool Function(String message)? onConfirm;
  String? Function(String? prompt, String? value)? onInput;

  final shown = <Shown>[];

  /// Where each quick pick was asked to open, in order.
  final pickPositions = <Map<String, int>?>[];
  final output = StringBuffer();
  final terminals = <String>[];
  final urls = <String>[];

  void _show(String kind, String text) {
    shown.add((kind: kind, text: text));
    io.stdout.writeln('  [$kind] ${text.replaceAll('\n', '\n          ')}');
  }

  @override
  Future<void> showMessage(
    String message, {
    MessageType type = MessageType.info,
    String? title,
  }) async =>
      _show('message ${type.name}', message);

  @override
  Future<QuickPickItem?> showQuickPick(
    List<QuickPickItem> items, {
    String? placeholder,
    bool matchOnDescription = true,
    bool matchOnDetail = true,
    Map<String, int>? position,
  }) async {
    final labels = items
        .where((item) => !item.isSeparator)
        .map((item) => [
              item.label,
              if (item.description case final description?) '($description)',
            ].join(' '))
        .join(' | ');
    _show('pick', '${placeholder ?? ''}: $labels');
    pickPositions.add(position);
    final answer = onQuickPick;
    if (answer == null) {
      throw StateError('Unscripted quick pick: $placeholder');
    }
    final picked = answer(items, placeholder);
    _show('picked', picked?.label ?? '(cancelled)');
    return picked;
  }

  @override
  Future<bool> showConfirmDialog(String message, {String? title}) async {
    _show('confirm', message);
    final answer = onConfirm;
    if (answer == null) {
      throw StateError('Unscripted confirm: $message');
    }
    final confirmed = answer(message);
    _show('answered', '$confirmed');
    return confirmed;
  }

  @override
  Future<String?> showInputBox({
    String? prompt,
    String? value,
    String? placeHolder,
    bool password = false,
    String? title,
  }) async {
    _show('input', '$prompt (default: $value)');
    final answer = onInput;
    if (answer == null) {
      throw StateError('Unscripted input: $prompt');
    }
    return answer(prompt, value);
  }

  @override
  Future<T> withProgress<T>({
    required String title,
    String? message,
    bool cancellable = false,
    required Future<T> Function(LumideProgress progress) task,
  }) async {
    _show('progress', title);
    final progress = FakeProgress();
    try {
      return await task(progress);
    } finally {
      await progress.done();
    }
  }

  @override
  Future<LumideOutputChannel> createOutputChannel(
    String name, {
    int? maxEntries,
  }) async =>
      FakeOutput(output);

  @override
  Future<LumideTerminal> createTerminal({
    String? name,
    String? shellPath,
    List<String>? shellArgs,
  }) async =>
      FakeTerminal(terminals);

  @override
  Future<bool> openUrl(String url) async {
    urls.add(url);
    _show('url', url);
    return true;
  }

  @override
  Future<void> showDeviceAuthDialog({
    required String userCode,
    required String verificationUri,
  }) async =>
      _show('device auth', '$verificationUri $userCode');

  @override
  LumideDisposable onDidChangeFocus(void Function(bool focused) callback) =>
      LumideDisposable(() {});

  @override
  Future<bool> isFocused() async => true;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('FakeWindow.${invocation.memberName}');
}

class FakeProgress implements LumideProgress {
  @override
  String get id => 'progress';

  final _cancel = <void Function()>[];
  var _cancelled = false;

  @override
  bool get isCancelled => _cancelled;

  void cancel() {
    _cancelled = true;
    for (final callback in [..._cancel]) {
      callback();
    }
  }

  @override
  Future<void> report({String? message, double? percentage}) async {}

  @override
  Future<void> done() async {}

  @override
  LumideDisposable onCancel(void Function() callback) {
    _cancel.add(callback);
    return LumideDisposable(() => _cancel.remove(callback));
  }
}

class FakeOutput implements LumideOutputChannel {
  FakeOutput(this._buffer);

  final StringBuffer _buffer;

  @override
  String get id => 'output';

  @override
  Future<void> append(String value) async => _buffer.write(value);

  @override
  Future<void> appendLine(String value) async => _buffer.writeln(value);

  @override
  Future<void> appendLog(LumideLogRecord record) async =>
      _buffer.writeln(record.message);

  @override
  Future<void> clear() async => _buffer.clear();

  @override
  Future<void> show({bool preserveFocus = false}) async {}

  @override
  Future<void> dispose() async {}
}

class FakeTerminal implements LumideTerminal {
  FakeTerminal(this._sent);

  final List<String> _sent;

  @override
  Future<void> sendText(String text, {bool addNewLine = true}) async {
    _sent.add(text);
    io.stdout.writeln('  [terminal] $text');
  }

  @override
  Future<void> show({bool preserveFocus = false}) async {}

  @override
  Future<void> dispose() async {}

  @override
  LumideDisposable onData(void Function(String data) callback) =>
      LumideDisposable(() {});
}

class FakeWorkspace implements LumideWorkspace {
  FakeWorkspace(this.root, this.storage);

  final String root;
  final String storage;
  final configuration = <String, Object?>{};
  final _fileListeners = <void Function(LumideFileChangeEvent)>[];
  final _saveListeners = <void Function(String)>[];

  /// Tells the plugin [paths], relative to the root, changed.
  void changed(List<String> paths, {LumideFileChangeType? type}) {
    final event = LumideFileChangeEvent(changes: [
      for (final path in paths)
        LumideFileChange(
          uri: Uri.file(p.join(root, path)).toString(),
          type: type ?? LumideFileChangeType.changed,
        ),
    ]);
    for (final listener in [..._fileListeners]) {
      listener(event);
    }
  }

  @override
  Future<Object?> getConfiguration(String section, {String? scope}) async =>
      configuration[section];

  @override
  Future<String?> getRootUri() async => Uri.directory(root).toString();

  @override
  Future<List<LumideWorkspaceFolder>> getWorkspaceFolders() async => [
        LumideWorkspaceFolder(
          uri: Uri.directory(root).toString(),
          name: p.basename(root),
        ),
      ];

  @override
  Future<LumideWorkspaceFolder?> getWorkspaceFolder(String uri) async =>
      LumideWorkspaceFolder.containing(await getWorkspaceFolders(), uri);

  @override
  Future<String> getPluginStorageDir() async => storage;

  @override
  Future<List<String>> findFiles(
    String glob, {
    int? maxResults,
    String? folder,
  }) async {
    final name = glob.split('/').last;
    final found = <String>[];
    await for (final entity
        in io.Directory(root).list(recursive: true, followLinks: false)) {
      if (entity is io.File && p.basename(entity.path) == name) {
        found.add(Uri.file(entity.path).toString());
      }
      if (maxResults != null && found.length >= maxResults) {
        break;
      }
    }
    return found;
  }

  @override
  LumideDisposable onDidChangeFiles(
    void Function(LumideFileChangeEvent event) callback,
  ) {
    _fileListeners.add(callback);
    return LumideDisposable(() => _fileListeners.remove(callback));
  }

  @override
  LumideDisposable onDidSaveTextDocument(void Function(String uri) callback) {
    _saveListeners.add(callback);
    return LumideDisposable(() => _saveListeners.remove(callback));
  }

  @override
  LumideDisposable onDidChangeConfiguration(
    void Function(Map<String, Object?> settings) callback,
  ) =>
      LumideDisposable(() {});

  @override
  LumideDisposable onDidChangeWorkspaceFolders(
    void Function(LumideWorkspaceFoldersChangeEvent event) callback,
  ) =>
      LumideDisposable(() {});

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('FakeWorkspace.${invocation.memberName}');
}

class FakeLanguages implements LumideLanguages {
  /// Diagnostics by collection, then file URI.
  final diagnostics = <String, Map<String, List<LumideDiagnostic>>>{};

  /// How many times the plugin sent diagnostics, to catch floods.
  var sends = 0;

  @override
  Future<void> setDiagnostics(
    String collection,
    String uri,
    List<LumideDiagnostic> list,
  ) async {
    sends++;
    diagnostics.putIfAbsent(collection, () => {})[uri] = list;
  }

  @override
  Future<void> clearDiagnostics(String collection, {String? uri}) async {
    if (uri == null) {
      diagnostics.remove(collection);
      return;
    }
    diagnostics[collection]?.remove(uri);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('FakeLanguages.${invocation.memberName}');
}

class FakeStatusBar implements LumideStatusBar {
  String? text;
  String? tooltip;
  var visible = false;
  var updates = 0;

  @override
  Future<void> createItem({
    required String id,
    required String text,
    String? tooltip,
    String? command,
    String? color,
    String? iconName,
    String? iconPath,
    String alignment = 'right',
    int priority = 0,
  }) async {
    updates++;
    this.text = text;
    this.tooltip = tooltip;
    visible = true;
  }

  @override
  Future<void> updateItem(
    String id, {
    String? text,
    String? tooltip,
    String? command,
    String? color,
    String? iconName,
    String? iconPath,
  }) async {
    updates++;
    this.text = text ?? this.text;
    this.tooltip = tooltip ?? this.tooltip;
  }

  @override
  Future<void> show(String id) async => visible = true;

  @override
  Future<void> hide(String id) async => visible = false;

  @override
  Future<void> disposeItem(String id) async => visible = false;
}

class FakeCommands implements LumideCommands {
  final callbacks = <String, Future<void> Function([Map<String, dynamic>?])>{};

  @override
  Future<void> registerCommand({
    required String id,
    required String title,
    String? category,
    required Future<void> Function([Map<String, dynamic>? args]) callback,
  }) async =>
      callbacks[id] = callback;

  @override
  Future<bool> executeCommand(String id, [Map<String, dynamic>? args]) async {
    io.stdout.writeln('  [command] $id');
    final callback = callbacks[id];
    if (callback == null) {
      return false;
    }
    await callback(args);
    return true;
  }
}

class FakeEditor implements LumideEditor {
  final opened = <String>[];

  @override
  LumideDisposable onDidChangeActiveDocument(
    void Function(String? uri) callback,
  ) =>
      LumideDisposable(() {});

  @override
  Future<void> openDocument(String uri) async => opened.add(uri);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('FakeEditor.${invocation.memberName}');
}

class FakeLaunch implements LumideLaunch {
  final _started = <void Function(LumideLaunchEvent)>[];

  void start(LumideLaunchEvent event) {
    for (final listener in [..._started]) {
      listener(event);
    }
  }

  @override
  LumideDisposable onDidStart(void Function(LumideLaunchEvent event) callback) {
    _started.add(callback);
    return LumideDisposable(() => _started.remove(callback));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('FakeLaunch.${invocation.memberName}');
}

class FakeSdks implements LumideSdks {
  FakeSdks(this.flutter);

  final String? flutter;

  String? get _version {
    final root = flutter;
    if (root == null) {
      return null;
    }
    final file = io.File(p.join(root, 'bin', 'cache', 'flutter.version.json'));
    if (!file.existsSync()) {
      return null;
    }
    return (jsonDecode(file.readAsStringSync()) as Map)['frameworkVersion']
        as String?;
  }

  @override
  Future<LumideSdkResolution?> resolve(LumideSdkResolveRequest request) async {
    final root = flutter;
    final version = _version;
    if (root == null || version == null) {
      return null;
    }
    return LumideSdkResolution(
      installation: LumideSdkInstallation(
        id: 'flutter-$version',
        providerId: 'flutter',
        kind: LumideSdkKind.flutter,
        version: version,
        rootPath: root,
        source: LumideSdkSource.externalManager,
      ),
      executable: p.join(root, 'bin', 'flutter'),
    );
  }

  @override
  Future<ProcessResult> run(
    LumideSdkResolveRequest request,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String>? environment,
  }) async {
    final root = flutter;
    if (root == null) {
      throw StateError('No Flutter SDK');
    }
    io.stdout.writeln('  [flutter] ${arguments.join(' ')}');
    final result = await io.Process.run(
      p.join(root, 'bin', 'flutter'),
      arguments,
      workingDirectory: workingDirectory,
      environment: environment,
    );
    return ProcessResult(
      exitCode: result.exitCode,
      stdout: '${result.stdout}',
      stderr: '${result.stderr}',
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('FakeSdks.${invocation.memberName}');
}

class FakeProjects implements LumideProjects {
  final handlers = <String,
      Future<LumideProjectCreation> Function(LumideProjectCreateRequest)>{};

  @override
  void onCreate(
    String templateId,
    Future<LumideProjectCreation> Function(LumideProjectCreateRequest request)
        create,
  ) =>
      handlers[templateId] = create;
}
