/// The `lib/main.dart` of an App with Shorebird: Flutter's counter, and a
/// card that shows the patch the app runs, checks for a new one and
/// downloads it.
///
/// [materialImport] is the import `flutter create` wrote, such as
/// `package:flutter/material.dart`, so the app builds with that Flutter.
String templateMain(String materialImport) =>
    _templateMain.replaceFirst('{{materialImport}}', materialImport);

/// The Material import of [main], `flutter create`'s `lib/main.dart`.
String materialImportOf(String main) =>
    RegExp(r"^import '(package:[a-z_]+/material(?:_ui)?\.dart)';",
            multiLine: true)
        .firstMatch(main)
        ?.group(1) ??
    'package:flutter/material.dart';

const _templateMain = r"""
import '{{materialImport}}';
import 'package:shorebird_code_push/shorebird_code_push.dart';

void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Flutter Demo',
      theme: ThemeData(
        // Change the color, then publish a patch with Shorebird: Patch to see
        // it reach the app without a store release.
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
      ),
      home: const MyHomePage(title: 'Flutter Demo Home Page'),
    );
  }
}

class MyHomePage extends StatefulWidget {
  const MyHomePage({super.key, required this.title});

  final String title;

  @override
  State<MyHomePage> createState() => _MyHomePageState();
}

class _MyHomePageState extends State<MyHomePage> {
  int _counter = 0;

  void _incrementCounter() {
    setState(() {
      _counter++;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        title: Text(widget.title),
      ),
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Text('You have pushed the button this many times:'),
            Text(
              '$_counter',
              style: Theme.of(context).textTheme.headlineMedium,
            ),
            const SizedBox(height: 32),
            const CodePushCard(),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _incrementCounter,
        tooltip: 'Increment',
        child: const Icon(Icons.add),
      ),
    );
  }
}

/// The patch the app runs, and a button to check for a new one.
///
/// Shorebird also checks by itself each time the app starts. A downloaded
/// patch runs from the next start: close the app fully and open it again.
class CodePushCard extends StatefulWidget {
  const CodePushCard({super.key});

  @override
  State<CodePushCard> createState() => _CodePushCardState();
}

class _CodePushCardState extends State<CodePushCard> {
  final _updater = ShorebirdUpdater();
  int? _patchNumber;
  bool _restartRequired = false;
  bool _busy = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _readPatches();
  }

  Future<void> _readPatches() async {
    if (!_updater.isAvailable) {
      return;
    }
    try {
      final current = await _updater.readCurrentPatch();
      final next = await _updater.readNextPatch();
      if (!mounted) {
        return;
      }
      setState(() {
        _patchNumber = current?.number;
        _restartRequired = next != null && next.number != current?.number;
      });
    } on ReadPatchException catch (error) {
      _show(error.message);
    }
  }

  Future<void> _checkForUpdate() async {
    setState(() {
      _busy = true;
      _message = 'Checking for a patch…';
    });
    try {
      final status = await _updater.checkForUpdate();
      switch (status) {
        case UpdateStatus.outdated:
          _show('Downloading the patch…');
          await _updater.update();
          _show(null);
        case UpdateStatus.upToDate:
          _show('No new patch.');
        case UpdateStatus.restartRequired:
          _show(null);
        case UpdateStatus.unavailable:
          _show('Shorebird is unavailable.');
      }
    } on UpdateException catch (error) {
      _show(error.message);
    }
    await _readPatches();
    if (mounted) {
      setState(() => _busy = false);
    }
  }

  void _show(String? message) {
    if (mounted) {
      setState(() => _message = message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (!_updater.isAvailable) {
      return Text(
        'Code push is off in this build. Builds made by Shorebird: Release '
        'or Preview get patches.',
        textAlign: TextAlign.center,
        style: theme.textTheme.bodySmall,
      );
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              switch (_patchNumber) {
                final number? => 'Running patch $number',
                null => 'Running the release, no patch',
              },
              style: theme.textTheme.titleMedium,
            ),
            if (_restartRequired)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text(
                  'A new patch is downloaded. Close the app and open it '
                  'again to run it.',
                  textAlign: TextAlign.center,
                ),
              ),
            if (_message case final message?)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(message, textAlign: TextAlign.center),
              ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _busy ? null : _checkForUpdate,
              child: const Text('Check for update'),
            ),
          ],
        ),
      ),
    );
  }
}
""";
