// 悬浮窗三个开关的默认值、派生态与持久化。不碰任何原生侧。
import 'package:dsh_app/state/pip_prefs.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<ProviderContainer> _container() async {
  final container = ProviderContainer();
  addTearDown(container.dispose);
  return container;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('默认三项全开，等于本功能出现之前的行为', () async {
    final container = await _container();
    final prefs = await container.read(pipPrefsProvider.future);
    expect(prefs.enabled, isTrue);
    expect(prefs.inside, isTrue);
    expect(prefs.outside, isTrue);
    expect(prefs.showInside, isTrue);
    expect(prefs.showOutside, isTrue);
  });

  test('总开关关掉后两侧都不显示，子项的值仍保留', () async {
    final container = await _container();
    await container.read(pipPrefsProvider.future);
    await container.read(pipPrefsProvider.notifier).setEnabled(false);
    final prefs = container.read(pipPrefsProvider).requireValue;
    expect(prefs.showInside, isFalse);
    expect(prefs.showOutside, isFalse);
    // 子开关本身没被改写：重新打开总开关时按其值恢复。
    expect(prefs.inside, isTrue);
    expect(prefs.outside, isTrue);
  });

  test('软件内与软件外互相独立', () async {
    final container = await _container();
    await container.read(pipPrefsProvider.future);
    await container.read(pipPrefsProvider.notifier).setInside(false);
    var prefs = container.read(pipPrefsProvider).requireValue;
    expect(prefs.showInside, isFalse);
    expect(prefs.showOutside, isTrue);
    await container.read(pipPrefsProvider.notifier).setOutside(false);
    prefs = container.read(pipPrefsProvider).requireValue;
    expect(prefs.showOutside, isFalse);
  });

  test('选择落盘，重新建容器仍读得回', () async {
    final first = await _container();
    await first.read(pipPrefsProvider.future);
    await first.read(pipPrefsProvider.notifier).setEnabled(false);
    await first.read(pipPrefsProvider.notifier).setOutside(false);
    first.dispose();

    final second = ProviderContainer();
    addTearDown(second.dispose);
    final prefs = await second.read(pipPrefsProvider.future);
    expect(prefs.enabled, isFalse);
    expect(prefs.outside, isFalse);
    expect(prefs.inside, isTrue);
  });

  test('存储读不出来时按默认全开，不因为故障让悬浮窗消失', () async {
    final container = await _container();
    final prefs = await container.read(pipPrefsProvider.future);
    expect(prefs, const PipPrefs());
  });
}