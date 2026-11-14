import 'package:lumide_shorebird/lumide_shorebird.dart';
import 'package:test/test.dart';

void main() {
  test('reads a success envelope and the CLI version', () {
    final result = ShorebirdResult.parse(
      'noise\n{"status":"success","data":{"releases":[]},'
      '"meta":{"version":"1.6.140","command":"releases list"}}\n',
      exitCode: 0,
    );

    expect(result, isA<ShorebirdSuccess>());
    expect((result as ShorebirdSuccess).data, {'releases': []});
    expect(result.cliVersion, '1.6.140');
  });

  test('reads an error, with the flags its hint offers', () {
    final result = ShorebirdResult.parse(
      '{"status":"error","error":{"code":"process_exit","message":"Not '
      'publishing: native code and assets changed since the release.",'
      '"hint":"To publish the patch without them, pass --allow-native-diffs '
      '--allow-asset-diffs."},"meta":{"version":"1.6.140"}}',
      exitCode: 70,
    );

    expect(result, isA<ShorebirdFailure>());
    final failure = result as ShorebirdFailure;
    expect(failure.code, 'process_exit');
    expect(failure.allowFlags, ['--allow-native-diffs', '--allow-asset-diffs']);
    expect(failure.fullMessage, contains('\n\nTo publish'));
  });

  test('without an envelope, says why from stderr', () {
    final result = ShorebirdResult.parse(
      '',
      exitCode: 127,
      stderr: '\x1B[31mzsh: command not found: shorebird\x1B[0m\n',
    );

    expect(
      (result as ShorebirdFailure).message,
      'zsh: command not found: shorebird',
    );
  });

  test('a command that exits 0 without an envelope succeeded, as init does',
      () {
    expect(
      ShorebirdResult.parse('', exitCode: 0, stderr: 'Initialized!'),
      isA<ShorebirdSuccess>(),
    );
  });

  test('compares CLI versions', () {
    expect(isAtLeast('1.6.140', '1.6.139'), isTrue);
    expect(isAtLeast('1.6.139', '1.6.139'), isTrue);
    expect(isAtLeast('1.6.98', '1.6.139'), isFalse);
    expect(isAtLeast('2.0.0', '1.6.139'), isTrue);
    expect(isAtLeast(null, '1.6.139'), isFalse);
  });
}
