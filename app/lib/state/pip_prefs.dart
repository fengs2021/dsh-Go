// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT
// See THIRD_PARTY_NOTICES.md.

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 悬浮窗的三个开关：总开关、软件外（系统悬浮窗）、软件内（应用内浮层）。
///
/// 总开关关掉时，两种悬浮窗都不显示；软件内/软件外各自独立。
/// 只有鸿蒙实现了悬浮窗；其它平台这些开关不显示，值也不影响任何东西。
@immutable
class PipPrefs {
  const PipPrefs({this.enabled = true, this.outside = true, this.inside = true});

  /// 总开关。
  final bool enabled;

  /// 软件外：切到别的应用或桌面时，用系统悬浮窗（TYPE_FLOAT）继续显示。
  final bool outside;

  /// 软件内：在当前对话页上叠一层可拖动的小窗。
  final bool inside;

  bool get showInside => enabled && inside;

  bool get showOutside => enabled && outside;

  PipPrefs copyWith({bool? enabled, bool? outside, bool? inside}) => PipPrefs(
    enabled: enabled ?? this.enabled,
    outside: outside ?? this.outside,
    inside: inside ?? this.inside,
  );

  @override
  bool operator ==(Object other) =>
      other is PipPrefs && other.enabled == enabled && other.outside == outside && other.inside == inside;

  @override
  int get hashCode => Object.hash(enabled, outside, inside);
}

/// 三个开关的持久化。默认全开，等于本功能出现之前的行为。
class PipPrefsController extends AsyncNotifier<PipPrefs> {
  static const _enabledKey = 'pip_window_enabled';
  static const _outsideKey = 'pip_window_outside';
  static const _insideKey = 'pip_window_inside';

  @override
  Future<PipPrefs> build() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return PipPrefs(
        enabled: prefs.getBool(_enabledKey) ?? true,
        outside: prefs.getBool(_outsideKey) ?? true,
        inside: prefs.getBool(_insideKey) ?? true,
      );
    } catch (_) {
      // 读不出偏好就当默认全开：悬浮窗是辅助显示，不该因为存储故障而消失。
      return const PipPrefs();
    }
  }

  Future<void> setEnabled(bool value) => _set(_enabledKey, value, (p) => p.copyWith(enabled: value));

  Future<void> setOutside(bool value) => _set(_outsideKey, value, (p) => p.copyWith(outside: value));

  Future<void> setInside(bool value) => _set(_insideKey, value, (p) => p.copyWith(inside: value));

  Future<void> _set(String key, bool value, PipPrefs Function(PipPrefs) change) async {
    final current = state.value ?? const PipPrefs();
    state = AsyncData(change(current));
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(key, value);
    } catch (_) {
      // 写失败不回滚内存值：这次会话里用户的选择仍然生效。
    }
  }
}

final pipPrefsProvider = AsyncNotifierProvider<PipPrefsController, PipPrefs>(PipPrefsController.new);
