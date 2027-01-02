import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/update.dart';

/// 已经发出去过的最高构建号。
///
/// Android 安装器只认 versionCode：新包的 code 比已安装的小，就当成降级安装
/// 直接拒掉。发版后记得把本版的构建号写进来。
const int highestShippedBuildNumber = 61;

RegExp _versionLine = RegExp(
  r'^version:\s*(\d+)\.(\d+)\.(\d+)\+(\d+)\s*$',
  multiLine: true,
);

({int major, int minor, int patch, int build})? parsePubspecVersion(
  String yaml,
) {
  final match = _versionLine.firstMatch(yaml);
  if (match == null) return null;
  return (
    major: int.parse(match.group(1)!),
    minor: int.parse(match.group(2)!),
    patch: int.parse(match.group(3)!),
    build: int.parse(match.group(4)!),
  );
}

void main() {
  test('解析 pubspec 的 version 行', () {
    final parsed = parsePubspecVersion('name: app\nversion: 1.19.7+39\n');
    expect(parsed, isNotNull);
    expect(parsed!.major, 1);
    expect(parsed.minor, 19);
    expect(parsed.patch, 7);
    expect(parsed.build, 39);
    expect(parsePubspecVersion('name: app\n'), isNull);
  });

  test('构建号必须高于已发布过的最大值，否则老用户会被判成降级安装', () {
    final version = parsePubspecVersion(
      File('pubspec.yaml').readAsStringSync(),
    );
    expect(version, isNotNull, reason: 'pubspec.yaml 里找不到 version 行');
    expect(
      version!.build,
      greaterThan(highestShippedBuildNumber),
      reason: '构建号不能低于已经发出去的 $highestShippedBuildNumber，'
          '否则那批用户会收到「应用未安装：无法降级」',
    );
    expect(
      Updater.displayVersion,
      '${version.major}.${version.minor}.${version.patch}',
      reason: 'Updater 的回退版本号必须和 pubspec.yaml 保持一致',
    );
    expect(
      Updater.buildNumber,
      '${version.build}',
      reason: 'Updater 的回退构建号必须和 pubspec.yaml 保持一致',
    );
  });
}
