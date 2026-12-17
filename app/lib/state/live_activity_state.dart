// Keeps the live activity (lib/notify/live_activity.dart) fed: the global pet
// state in words, pushed to `dsh/notify` whenever it changes.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import '../notify/live_activity.dart';
import 'package:dsh_client/dsh_client.dart' show AssistantChatItem, ChatItem, ToolChatItem, ToolStatus;

import '../pip/pip_window.dart';
import 'pip_prefs.dart' show PipPrefs, pipPrefsProvider;
import 'chat_state.dart' show chatProvider;
import '../notify/live_art.dart';
import '../pets/pet_signals.dart';
import '../pets/pet_state.dart';
import 'android_features.dart';
import 'appearance_state.dart';
import 'locale_state.dart';
import 'notify_state.dart';

export '../notify/live_activity.dart';

/// Titles seen running or focused, so a finished conversation keeps its name.
final _liveTitlesProvider = Provider<Map<PetTarget, String>>((ref) => <PetTarget, String>{});

/// What the live activity shows now; null: nothing. Reads the pet's own
/// signals, so it sees exactly what the pet sees.
final liveActivityProvider = Provider<LiveActivity?>((ref) {
  ref.watch(appLanguageProvider);
  final signals = ref.watch(petSignalsProvider);
  final titles = ref.watch(_liveTitlesProvider);
  learnLiveTitles(titles, signals.runs, focus: signals.focus);
  final prefs = ref.watch(notifyPrefsProvider);
  return liveActivityOf(
    pet: ref.watch(petStateProvider),
    runs: signals.runs,
    pending: signals.pending,
    focus: signals.focus,
    titles: titles,
    showDone: prefs.done,
    showFailed: prefs.failed,
  );
});

/// What `dsh/notify` is told: off with notifications or the switch, else the
/// activity and the pet whose pictures it uses.
final livePushProvider = Provider<LivePush>((ref) {
  ref.watch(appLanguageProvider);
  final os = ref.watch(operatingSystemProvider);
  final enabled = ref.watch(notifyPrefsProvider.select((p) => p.enabled && p.live));
  final activity = enabled ? ref.watch(liveActivityProvider) : null;
  final hasActiveRuns = enabled
      ? (activity?.hasActiveRuns ?? ref.watch(petSignalsProvider.select((s) => s.runs.isNotEmpty)))
      : false;
  final target = activity?.target;
  final canStop = os == 'android'
      ? ref.watch(petStateProvider.select((s) => s.canStop && target != null && s.target == target))
      : null;
  final accentArgb = os == 'android' ? ref.watch(accentProvider).seed.toARGB32() : null;
  final locale = AppLocale.isEnglish ? 'en' : 'zh';
  return LivePush(
    enabled: enabled,
    packId: ref.watch(petStateProvider.select((s) => s.packId == noPetId ? null : s.packId)),
    activity: activity,
    focusChip: activity?.focusChip,
    requestId: activity?.requestId,
    approveLabel: activity?.approveLabel,
    declineLabel: activity?.declineLabel,
    hasActiveRuns: hasActiveRuns,
    canStop: canStop,
    accentArgb: accentArgb,
    badgeCount: activity?.badgeCount,
    locale: locale,
  );
});

/// What iOS draws besides the [LivePush]: the theme's accent (light, dark),
/// locale, and whether 停止 can work, which is when the floating pet's own stop
/// can ([PetState.canStop]) and the card is about the pet's conversation.
typedef IosLive = ({LivePush push, int tint, int tintDark, bool canStop, String locale});

final iosLiveProvider = Provider<IosLive>((ref) {
  ref.watch(appLanguageProvider);
  final push = ref.watch(livePushProvider);
  final accent = ref.watch(accentProvider);
  final target = push.activity?.target;
  final canStop = ref.watch(petStateProvider.select((s) => s.canStop && target != null && s.target == target));
  return (
    push: push,
    tint: accent.seed.toARGB32(),
    tintDark: accent.seedDark.toARGB32(),
    canStop: canStop,
    locale: AppLocale.isEnglish ? 'en' : 'zh',
  );
});

/// Watch it to keep the live activity fed (with the pet overlay's bridge, in
/// both 原生 and 网页 modes). Equal pushes are not sent twice.
final liveActivityBridgeProvider = Provider<void>((ref) {
  final os = ref.read(operatingSystemProvider);
  if (os == 'ios') {
    final sender = _IosLiveSender(ref);
    ref.listen<IosLive>(iosLiveProvider, (previous, next) {
      if (previous != next) sender.send(next);
    }, fireImmediately: true);
    return;
  }
  // Only OH owns an ordinary fallback here. Android keeps its original
  // native live-activity lifecycle and receives no extra disposal message.
  if (os == 'ohos') {
    final channel = ref.read(notifyChannelProvider);
    ref.onDispose(() => unawaited(channel.live(const LivePush(enabled: false))));
    // 画中画浮窗吃的是同一份实时活动：在跑时贴一枚胶囊，退到后台交给原生系统悬浮窗。
    const pip = PipWindow();
    // 三个开关（总/软件外/软件内）：变化时先告诉原生，再重算当前该显示什么。
    ref.listen<AsyncValue<PipPrefs>>(pipPrefsProvider, (previous, next) {
      final prefs = next.value ?? const PipPrefs();
      if (previous?.value == prefs) return;
      unawaited(pip.setPrefs(enabled: prefs.enabled, outside: prefs.outside, inside: prefs.inside));
      unawaited(_feedPip(pip, ref.read(livePushProvider), prefs));
    }, fireImmediately: true);
    ref.listen<LivePush>(livePushProvider, (previous, next) {
      if (previous == next) return;
      final prefs = ref.read(pipPrefsProvider).value ?? const PipPrefs();
      unawaited(_feedPip(pip, next, prefs));
    }, fireImmediately: true);
    ref.listen<_PipDetail?>(_pipDetailProvider, (previous, next) {
      if (previous == next) return;
      unawaited(pip.setDetail(
        detail: next?.detail ?? '',
        tool: next?.tool ?? '',
        toolsDone: next?.toolsDone ?? 0,
      ));
    }, fireImmediately: true);
  }
  ref.listen<LivePush>(livePushProvider, (previous, next) {
    if (previous == next) return;
    unawaited(ref.read(notifyChannelProvider).live(next));
  }, fireImmediately: true);
});

/// 浮窗展开态要的细节：最新一句回复 + 正在跑的工具 + 本轮已完成工具数。
///
/// 只看 [ChatItem]：目录依赖方向规定 ui/ 之外不能引 ui/，所以这里不引
/// ui/chat/run_info.dart 的活动条，改用同一份会话数据自己算——
/// 活动条那份 RunActivity 也是从这些 items 推出来的，值一致。
typedef _PipDetail = ({String detail, String tool, int toolsDone});

final _pipDetailProvider = Provider<_PipDetail?>((ref) {
  final focus = ref.watch(petSignalsProvider).focus;
  if (focus == null) return null;
  final items = ref.watch(chatProvider(focus.sessionId)).items;
  final detail = _latestReply(items);
  final tool = _runningTool(items);
  final toolsDone = _doneTools(items);
  if (detail.isEmpty && tool.isEmpty && toolsDone == 0) return null;
  return (detail: _clip(detail), tool: tool, toolsDone: toolsDone);
});

/// 本轮已经跑完的工具数（成功、失败都算跑完）。
int _doneTools(List<ChatItem> items) {
  var done = 0;
  for (final item in items) {
    if (item is ToolChatItem &&
        (item.status == ToolStatus.succeeded || item.status == ToolStatus.failed)) {
      done++;
    }
  }
  return done;
}

/// 会话里最后一条非空的助手回复（流式中的草稿也算）。
String _latestReply(List<ChatItem> items) {
  for (var i = items.length - 1; i >= 0; i--) {
    final item = items[i];
    if (item is AssistantChatItem) {
      final text = item.text.trim();
      if (text.isNotEmpty) return text;
    }
  }
  return '';
}

/// 正在跑（或参数还在流）的工具名；没有就空串。
String _runningTool(List<ChatItem> items) {
  for (var i = items.length - 1; i >= 0; i--) {
    final item = items[i];
    if (item is ToolChatItem &&
        (item.status == ToolStatus.running || item.status == ToolStatus.streaming)) {
      return item.name;
    }
  }
  return '';
}

/// 压成一行并截断：悬浮窗很小，放过长的原文没意义。
String _clip(String text) {
  final flat = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (flat.length <= 240) return flat;
  return '${flat.substring(0, 240)}…';
}

/// 把实时活动翻译成浮窗要的三样东西：说什么、什么色的点、要不要自动升系统悬浮窗。
/// 在跑才升应用内胶囊；等你/出错误切琥珀并收起，交给通知去提醒。
Future<void> _feedPip(PipWindow pip, LivePush push, PipPrefs prefs) async {
  final activity = push.enabled ? push.activity : null;
  if (activity == null) {
    await pip.setContent(title: '');
    await pip.setFloatAuto(false);
    await pip.hide();
    return;
  }
  final glow = switch (activity.kind) {
    LiveKind.running => PipGlow.running,
    LiveKind.waiting => PipGlow.attention,
    LiveKind.failed => PipGlow.attention,
    LiveKind.done => PipGlow.normal,
  };
  await pip.setContent(title: activity.title, status: activity.text, glow: glow);
  // 软件外：总开关或软件外关掉时不再自动升窗，并立刻收掉已经升起的。
  final wantsOutside = prefs.showOutside &&
      (activity.kind == LiveKind.running || activity.kind == LiveKind.waiting);
  await pip.setFloatAuto(wantsOutside);
  if (!wantsOutside) await pip.hideFloat();
  // 软件内：只有在跑的时候贴胶囊，且要软件内开关打开。
  if (prefs.showInside && activity.kind == LiveKind.running) {
    await pip.show(compact: true);
  } else {
    await pip.hide();
  }
}

/// One push at a time, in order: the still for an older state, slow to draw,
/// can't land on a newer one. Each picture crosses the channel once.
class _IosLiveSender {
  _IosLiveSender(this.ref);

  final Ref ref;
  Future<void> _tail = Future.value();
  final _arts = <String, LiveArt>{};
  String? _sent;

  void send(IosLive live) => _tail = _tail.then((_) => _send(live)).catchError((Object _) {});

  Future<void> _send(IosLive live) async {
    if (!ref.mounted) return;
    final push = live.push;
    final activity = push.activity, packId = push.packId;
    final art = push.enabled && activity != null && packId != null ? await _art(packId, activity.mood) : null;
    if (!ref.mounted) return;
    final l10n = appL10n;
    await ref.read(notifyChannelProvider).liveWith(push, {
      'tint': live.tint,
      'tintDark': live.tintDark,
      'canStop': live.canStop,
      'locale': live.locale,
      'hasActiveRuns': push.hasActiveRuns ?? activity?.hasActiveRuns ?? false,
      'requestId': ?activity?.requestId,
      'approveLabel': ?activity?.approveLabel,
      'declineLabel': ?activity?.declineLabel,
      'badgeCount': ?activity?.badgeCount,
      'labels': {'stop': l10n.liveStop, 'stale': l10n.liveStale},
      // Null says so: native keeps extras a push leaves out, so the last pet's
      // picture would otherwise stay on a pet that has none.
      'artKey': art?.key,
      'artPixel': art?.pixelArt ?? false,
      if (art != null && art.key != _sent) 'art': art.png,
    });
    if (art != null) _sent = art.key;
  }

  Future<LiveArt?> _art(String packId, PetStateName mood) async {
    try {
      final pack = await ref.read(petPackProvider(packId).future);
      // The pack object, not its id: a pet brought again under the same id is new.
      final key = '${identityHashCode(pack)}/${mood.name}';
      if (_arts[key] case final art?) return art;
      final art = await liveArtOf(pack, mood, ref.read(petAssetBundleProvider));
      if (art == null) return null;
      if (_arts.length >= 16) _arts.remove(_arts.keys.first);
      return _arts[key] = art;
    } on Object {
      return null;
    }
  }
}

/// What the phone offers; re-read with `ref.invalidate` when the app comes back.
final liveSystemStatusProvider = FutureProvider<LiveSystemStatus>(
  (ref) => ref.watch(notifyChannelProvider).liveStatus(fresh: true),
);
