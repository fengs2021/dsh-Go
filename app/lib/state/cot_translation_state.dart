// Machine translation of expanded reasoning (DSH's optional
// `dsh-experimental-cot-translation-bundle`). The thinking view asks
// [cotTranslationProvider] whether the bundle is on, then drives one
// [ReasoningTranslation] per reasoning block.

import 'dart:async';
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import 'connection_state.dart';
import 'local_translation.dart';

/// The app's interface language, the target of `auto`.
String get reasoningUiLanguage => AppLocale.current.languageCode;

/// The provider name of the app's own fallback channel (no engine involved).
const localTranslationProvider = 'local';

/// What the app can do by itself: one fragment at a time through the free
/// endpoint the bundle's `bing` provider uses.
const localTranslationLimits = CotTranslationLimits(
  maxTextChars: 1800,
  provider: localTranslationProvider,
  targetLanguage: 'auto',
  availableProviders: [localTranslationProvider],
);

/// `cotTranslation/limits` of the active host, or [localTranslationLimits]
/// when the host has nothing usable — the bundle is off, has no provider that
/// can take requests, or the host predates it. Null only while nothing is
/// connected. Read only while a thinking block is open (auto-dispose), so a
/// bundle switched on later shows up on the next open.
final cotTranslationProvider = FutureProvider.autoDispose<CotTranslationLimits?>((ref) async {
  const endpoint = 'cotTranslation/limits';
  final client = ref.watch(activeConnectionProvider).value?.client;
  // 没有引擎侧通道时用 App 自带的本地翻译：它是这条链路的兜底，
  // 所以「引擎没提供」与「引擎明确失败」要分开——前者落到本地，后者照常抛出。
  final hasLocal = ref.watch(localTranslatorProvider) != null;
  CotTranslationLimits? fallback() => hasLocal ? localTranslationLimits : null;
  if (client == null) return fallback();
  if (!client.supportsEndpoint(endpoint)) return fallback();
  try {
    final limits = await client.cotTranslationLimits();
    if (limits.usable) return limits;
    return fallback();
  } on Object catch (error) {
    if (client.isOptionalEndpointAbsent(error, endpoint)) return fallback();
    // A disabled bundle has no Gateway lookup, not a failed translation.
    if (error is DshRemoteException &&
        error.code == 'gateway/lookup-not-found' &&
        (error.details.isEmpty || error.details['endpoint'] == endpoint)) {
      return fallback();
    }
    rethrow;
  }
}, retry: (_, _) => null);

/// The fallback request behind [reasoningTranslatorProvider]; null turns the
/// fallback off (tests, or a build that must not talk to the service).
final localTranslatorProvider = Provider<LocalTranslate?>((ref) => BingTranslator().translate);

/// Translates one fragment with [limits]' accepted provider and language.
typedef ReasoningTranslator = Future<String> Function(
  String text, {
  required CotTranslationLimits limits,
  String? sessionId,
});

/// The Host call behind [ReasoningTranslator] (a seam for tests). A [limits]
/// naming [localTranslationProvider] goes through the app's own channel
/// instead; everything else is the host's `cotTranslation/translate`.
final reasoningTranslatorProvider = Provider<ReasoningTranslator?>((ref) {
  final client = ref.watch(activeConnectionProvider).value?.client;
  final local = ref.watch(localTranslatorProvider);
  if (client == null && local == null) return null;
  return (text, {required limits, sessionId}) {
    final target = limits.targetFor(reasoningUiLanguage);
    if (limits.provider == localTranslationProvider) {
      final translate = local;
      if (translate == null) return Future<String>.error(StateError('the local translator is off'));
      return translate(text, target: target);
    }
    final host = client;
    if (host == null) return Future<String>.error(StateError('no host to translate with'));
    return host.translateReasoning(
      text,
      targetLanguage: target,
      provider: limits.provider,
      sessionId: sessionId,
    );
  };
});

/// Whether [text] is worth translating into [target]: reasoning already in
/// the target script is not.
bool reasoningNeedsTranslation(String text, String target) {
  final lang = target.toLowerCase().split(RegExp(r'[-_]')).first;
  // A Han character carries about as much as a Latin word: identifiers in
  // Chinese reasoning don't make it foreign, nor a quoted Chinese word in
  // English. This is only an offer heuristic: Han-only Japanese cannot be
  // distinguished from Chinese by script alone.
  final cjk = _reasoningHan.allMatches(text).length;
  final words = _reasoningLatinWords.allMatches(text).length;
  if (lang == 'ja' || lang == 'ko' || lang == 'ru') {
    final own = switch (lang) {
      'ja' => _reasoningKana,
      'ko' => _reasoningHangul,
      _ => _reasoningCyrillic,
    };
    if (_reasoningOtherLetters.allMatches(text).any((m) => !own.hasMatch(m.group(0)!))) return true;
    final native = own.allMatches(text).length;
    if (native == 0) return cjk > 0 || words > 0;
    return switch (lang) {
      'ja' => words > native + cjk,
      'ko' => cjk + words > native,
      _ => cjk > 0 || words > native,
    };
  }
  // Kana, Hangul, Cyrillic and other scripts belong to neither zh nor Latin UI.
  if (_reasoningOtherLetters.hasMatch(text)) return true;
  if (lang != 'zh') return cjk > words;
  if (words > cjk) return true;
  if (words < 2) return false;

  // In a mostly Chinese block, only English prose supplies an extra offer.
  var lines = _reasoningProseLines(text);
  if (text.contains(r'$$') || text.contains(r'\[')) {
    // Display formulas can span lines. Exclude code first so quoted delimiters
    // cannot turn the English paragraph between two examples into a formula.
    lines = LineSplitter.split(lines.join('\n').replaceAll(_reasoningDisplayMath, '\n'));
  }
  return lines.any(
    (line) =>
        _reasoningLatinPhrase.hasMatch(line) &&
        _reasoningLatinWords.allMatches(line).length > _reasoningHan.allMatches(line).length,
  );
}

Iterable<String> _reasoningProseLines(String text) sync* {
  String? fence;
  for (final line in LineSplitter.split(text)) {
    final marker = _reasoningFence.firstMatch(line);
    if (marker != null) {
      final run = marker[1]!;
      if (fence == null) {
        fence = run;
      } else if (run.startsWith(fence) && line.substring(marker.end).trim().isEmpty) {
        fence = null;
      }
      continue;
    }
    if (fence != null) continue;
    yield line.replaceAll(_reasoningCodeSpan, ' ');
  }
}

final _reasoningHan = RegExp(r'\p{Script=Han}', unicode: true);
final _reasoningKana = RegExp(r'\p{Script=Hiragana}|\p{Script=Katakana}', unicode: true);
final _reasoningHangul = RegExp(r'\p{Script=Hangul}', unicode: true);
final _reasoningCyrillic = RegExp(r'\p{Script=Cyrillic}', unicode: true);
final _reasoningLatinWords = RegExp(r'\p{Script=Latin}+', unicode: true);
// A short word can start a phrase ('I see'); a row of one-letter variables cannot.
final _reasoningLatinPhrase = RegExp(r'\p{Script=Latin}[ \t]+\p{Script=Latin}{2}', unicode: true);
final _reasoningFence = RegExp(r'^ {0,3}(`{3,}|~{3,})');
final _reasoningCodeSpan = RegExp(r'(`+).*?\1');
final _reasoningDisplayMath = RegExp(r'(?<!\\)(?:\$\$.*?(?<!\\)\$\$|\\\[.*?(?<!\\)\\\])', dotAll: true);
// A lone Greek letter (θ, α) or a letterlike symbol (µ, ℝ) is notation, not a
// language; Greek words still are.
final _reasoningOtherLetters = RegExp(
  r'(?!\p{Script=Han}|\p{Script=Latin}|\p{Script=Greek}|\p{Script=Common})\p{L}|\p{Script=Greek}{2,}',
  unicode: true,
);

/// Sequential paragraph translation for one reasoning block, as the official
/// client does it: complete paragraphs (and request-sized pieces of long ones)
/// go out one at a time, the still-growing tail stays original, results are
/// cached by fragment text, and a failure keeps the original until [retry].
class ReasoningTranslation extends ChangeNotifier {
  ReasoningTranslation({required this.maxTextChars, required this.translate});

  final int maxTextChars;
  final Future<String> Function(String text) translate;

  final Map<String, String> _cache = {};
  List<ReasoningFragment> _fragments = const [];
  bool _pending = false;
  bool _failed = false;
  bool _disposed = false;

  /// The display text: translated where available, original elsewhere.
  String get text =>
      [for (final f in _fragments) '${f.complete ? _cache[f.text] ?? f.text : f.text}${f.suffix}'].join();

  bool get pending => _pending;
  bool get failed => _failed;

  /// Something has been translated already.
  bool get hasTranslation => _cache.isNotEmpty;

  /// Adopts the current reasoning and queues newly completed fragments.
  void update(String source, {required bool running}) {
    if (_disposed) return;
    _fragments = reasoningFragments(source, running: running, maxTextChars: maxTextChars);
    notifyListeners();
    unawaited(_run());
  }

  void retry() {
    if (_disposed) return;
    _failed = false;
    unawaited(_run());
  }

  ReasoningFragment? _next() {
    for (final f in _fragments) {
      if (f.complete && f.text.trim().isNotEmpty && !_cache.containsKey(f.text)) {
        return f;
      }
    }
    return null;
  }

  Future<void> _run() async {
    if (_pending || _failed || _disposed) return;
    var next = _next();
    if (next == null) return;
    _pending = true;
    notifyListeners();
    try {
      while (next != null) {
        final translated = await translate(next.text);
        if (_disposed) return;
        _cache[next.text] = translated;
        notifyListeners();
        next = _next();
      }
    } catch (_) {
      if (!_disposed) _failed = true;
    } finally {
      _pending = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
