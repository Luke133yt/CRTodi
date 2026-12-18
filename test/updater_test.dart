import 'package:crtodi/core/updater.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('version comparison handles dotted numbers and prefixes', () {
    expect(compareVersions('1.2.0', '1.1.9'), greaterThan(0));
    expect(compareVersions('v1.2.0', '1.2.0'), 0);
    expect(compareVersions('1.0.0+5', '1.0.0+1'), 0);
    expect(compareVersions('1.0.9', '1.0.10'), lessThan(0));
    expect(compareVersions('2.0', '1.9.9'), greaterThan(0));
  });

  test('pre-release versions sort before the final release', () {
    expect(compareVersions('1.2.0-beta.1', '1.2.0'), lessThan(0));
    expect(compareVersions('1.3.0', '1.2.0-rc1'), greaterThan(0));
  });
}
