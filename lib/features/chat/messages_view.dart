import 'dart:async';
import 'dart:math';

import 'package:flutter/rendering.dart' show SliverMultiBoxAdaptorParentData;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../shared/markdown_theme.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../shared/error_text.dart';
import '../../shared/models/reply_rules.dart';
import '../../shared/models/types.dart';
import '../../shared/widgets/push_menu.dart';
import '../../shared/widgets/scroll_edge_fade.dart';
import 'attachments_view.dart';
import 'markdown_view.dart';
import 'reply_view.dart';
import 'skill_input.dart';
import 'speech/read_aloud_button.dart';
import 'speech/speech_controller.dart';

/// ZH
/// 消息区需要的语音状态切片：阶段、语音占用与正在朗读的消息。
///
/// EN
/// Speech state slice for the message area: phase, voice busy, and the message being read.
typedef SpeechView = ({
  SpeechPhase phase,
  bool voiceBusy,
  String? readingMessageId,
});

/// ZH
/// 消息区：用户气泡、助手正文、思考 / 工具时间线、来源与操作条
/// （ui.md §9 第 4 步、§5.3–§5.6）。
///
/// 列表水平内边距 16、消息间距 16，宽屏内容最大 760 并居中（§1.3、§4）。
/// 列表正序排列：内容不足一屏时提问从视口顶部开始，超过一屏后跟随底部，
/// 用户上滑离开底部则停止跟随（与 chat-demo 一致）。
///
/// EN
/// Message area: user bubbles, assistant body, thinking / tool timeline,
/// sources and action bar (ui.md §9 step 4, §5.3–§5.6).
///
/// List horizontal padding 16, message gap 16; max width 760, centered on wide
/// screens (§1.3, §4). Chronological: under one screen the question starts at the
/// top; over one it follows the bottom. If the user scrolls up from the bottom,
/// following stops (same as chat-demo).
class ChatMessageList extends StatefulWidget {
  const ChatMessageList({
    super.key,
    required this.messages,
    required this.versions,
    required this.busy,
    required this.speech,
    required this.onReadAloud,
    this.onEdit,
    this.onSelectVersion,
    this.onRegenerate,
    this.onContinue,
    this.onRetryUpload,
    this.skillNames = const {},
    this.autoCollapseThinking = false,
  });

  final List<Message> messages;
  final Map<String, MessageVersions> versions;
  final bool busy;
  final SpeechView speech;
  final void Function(AssistantMessage reply, String text) onReadAloud;
  final Future<bool> Function(UserMessage message, String text)? onEdit;
  final ValueChanged<String>? onSelectVersion;
  final ValueChanged<AssistantMessage>? onRegenerate;
  final ValueChanged<AssistantMessage>? onContinue;
  final ValueChanged<AssistantMessage>? onRetryUpload;

  /// ZH
  /// 已知技能名，用于用户气泡与编辑框的 token 高亮。
  ///
  /// EN
  /// Known skill names for token highlighting in user bubbles and the edit box.
  final Set<String> skillNames;

  /// ZH
  /// 开启后思考区默认折叠，只在思考流式输出时展开并自动跟随到底部。
  ///
  /// EN
  /// When on, thinking areas start collapsed and open only while a thinking block streams, following its bottom.
  final bool autoCollapseThinking;

  @override
  State<ChatMessageList> createState() => _ChatMessageListState();
}

class _ChatMessageListState extends State<ChatMessageList> {
  /// ZH
  /// 距底部小于该值时视为在底部，流式内容增长时继续跟随（chat-demo 同值）。
  ///
  /// EN
  /// At-bottom threshold; streaming growth keeps following within it (same value as chat-demo).
  static const double _stickyThreshold = 40;

  /// ZH
  /// 初始窗口：打开会话时只渲染可见路径末尾的最近 50 条。
  ///
  /// EN
  /// Initial window: on opening a Session, render only the last 50 messages of the visible path.
  static const int _initialWindow = 50;

  /// ZH
  /// 向上滚动接近已渲染范围起点时，每次补 40 条。
  ///
  /// EN
  /// Scrolling up near the start of the rendered range adds 40 more messages each time.
  static const int _windowBatch = 40;

  /// ZH
  /// 距顶部小于该值时触发补历史。
  ///
  /// EN
  /// Within this distance from the top triggers loading more history.
  static const double _loadMoreDistance = 200;

  /// ZH
  /// 补历史当帧临时放大的缓存，让锚点消息进入布局供测量。
  ///
  /// EN
  /// Enlarged cache in the load-more frame so the anchor message is laid out for measurement.
  static const double _measureCacheExtent = 1500;

  /// ZH
  /// 列表内边距。
  ///
  /// EN
  /// List padding.
  static const EdgeInsets _listPadding = EdgeInsets.fromLTRB(16, 4, 16, 8);

  GlobalKey _anchorKey = GlobalKey();
  String? _anchorKeyId;
  late final _WindowScrollController _controller = _WindowScrollController(
    correction: _correctForNewMessages,
  );
  bool _sticky = true;
  double _lastOffset = 0;
  bool _followScheduled = false;
  Map<String, int> _indexById = const {};
  List<Message>? _indexedMessages;

  /// ZH
  /// 渲染窗口起点（绝对下标）；窗口只扩不缩，重新打开会话时随 State 重建。
  ///
  /// EN
  /// Render window start (absolute index); the window only grows and is rebuilt with State on reopen.
  late int _windowStart;

  /// ZH
  /// 补历史时作为锚点的消息 id。
  ///
  /// EN
  /// Message id used as the anchor when loading more history.
  String? _anchorId;

  /// ZH
  /// 补历史前的滚动偏移与最大偏移，用于补正计算。
  ///
  /// EN
  /// Scroll offset and max extent before loading more, used for correction.
  double _pixelsBeforeExpand = 0;
  double _maxExtentBeforeExpand = 0;

  /// ZH
  /// 0 空闲；1 等第一轮布局后按最大偏移估算补正；2 等第二轮布局后按锚点补正。
  ///
  /// EN
  /// Phase 0 idle; 1 correct from max-extent delta after first layout; 2 correct after second layout.
  int _correctionPhase = 0;

  /// ZH
  /// 带 GlobalKey 的消息 id：补历史过程中锁住旧起点，平时跟随窗口起点。
  ///
  /// EN
  /// GlobalKey message id: locked to the old start during load more, otherwise follows the window start.
  String? get _keyedMessageId => _correctionPhase == 0
      ? (widget.messages.isEmpty ? null : widget.messages[_windowStart].id)
      : _anchorId;

  /// ZH
  /// 锚点换到另一条消息时换新 key，避免把旧消息的元素状态挪给新消息。
  ///
  /// EN
  /// Use a new key when the anchor moves, so element state is not moved to another message.
  GlobalKey? _anchorKeyFor(String? id) {
    if (id == null) return null;
    if (_anchorKeyId != id) {
      _anchorKeyId = id;
      _anchorKey = GlobalKey();
    }
    return _anchorKey;
  }

  @override
  void initState() {
    super.initState();
    _windowStart = max(0, widget.messages.length - _initialWindow);
    _controller.addListener(_onScroll);
    // ZH
    // 首次布局后落到最新消息（打开历史会话时从底部开始）。
    //
    // EN
    // Jump to the latest message after first layout (start at the bottom when opening a history Session).
    _scheduleFollow();
  }

  @override
  void didUpdateWidget(covariant ChatMessageList oldWidget) {
    super.didUpdateWidget(oldWidget);
    // ZH
    // 新请求（发送、编辑、重新生成、续写）一律重新跟随底部。
    //
    // EN
    // Any new request (send, edit, regenerate, continue) re-enables sticky bottom following.
    if (!oldWidget.busy && widget.busy) _sticky = true;
    _syncWindow(oldWidget.messages.length);
    _scheduleFollow();
  }

  /// ZH
  /// 版本切换或编辑导致消息数变化时重算窗口，保证消息仍在渲染范围内。
  ///
  /// EN
  /// Recompute the window when the message count changes, so messages stay rendered.
  void _syncWindow(int oldLength) {
    final length = widget.messages.length;
    if (length == oldLength) return;
    if (length < _windowStart + _initialWindow) {
      _windowStart = max(0, length - _initialWindow);
    }
  }

  /// ZH
  /// 补历史后修正滚动偏移：第一轮按最大偏移差值估算，第二轮按锚点实测。
  ///
  /// 在 `applyContentDimensions` 期间调用，视口会在同一帧内按新偏移重排，
  /// 不会把错误帧画到屏幕上。
  ///
  /// EN
  /// Correct scroll offset after loading more: first by max-extent delta, then by measured anchor.
  ///
  /// Called in `applyContentDimensions`; the viewport re-lays out with the new
  /// offset in that frame, so a wrong frame is never painted on screen.
  double? _correctForNewMessages(double maxScrollExtent, double pixels) {
    if (_correctionPhase == 1) {
      _correctionPhase = 2;
      final delta = maxScrollExtent - _maxExtentBeforeExpand;
      return delta.isFinite && delta > 0 ? delta : null;
    }
    if (_correctionPhase == 2) {
      _correctionPhase = 0;
      final layoutOffset = _anchorLayoutOffset();
      if (layoutOffset == null) return null;
      // ZH
      // 锚点回到补前位置所需的新偏移：内容偏移 + 补前偏移 - 当前偏移。
      //
      // EN
      // New offset to return the anchor to its pre-load position: layout offset + prior offset - pixels.
      final delta = layoutOffset + _pixelsBeforeExpand - pixels;
      return delta.abs() > 0.5 ? delta : null;
    }
    return null;
  }

  /// ZH
  /// 锚点条目在列表内容坐标系中的起点；未建成时返回 null。
  ///
  /// EN
  /// Start of the anchor item in list content coordinates; null when not laid out yet.
  double? _anchorLayoutOffset() {
    RenderObject? object = _anchorKey.currentContext?.findRenderObject();
    while (object != null &&
        object.parentData is! SliverMultiBoxAdaptorParentData) {
      object = object.parent;
    }
    return (object?.parentData as SliverMultiBoxAdaptorParentData?)
        ?.layoutOffset;
  }

  /// ZH
  /// 顶部补 40 条；补前记下滚动位置，补后按锚点补回。
  ///
  /// EN
  /// Prepend 40 messages; record the scroll position before and restore it via the anchor after.
  void _expandWindow() {
    if (_windowStart == 0 || _correctionPhase != 0) return;
    _anchorId = widget.messages[_windowStart].id;
    _pixelsBeforeExpand = _controller.position.pixels;
    _maxExtentBeforeExpand = _controller.position.maxScrollExtent;
    _correctionPhase = 1;
    setState(() {
      _windowStart = max(0, _windowStart - _windowBatch);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() => _correctionPhase = 0);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onScroll() {
    final position = _controller.position;
    final offset = position.pixels;
    // ZH
    // `maxScrollExtent` 已扣除视口高度；再减 viewportDimension 会让判断
    // 恒为真，用户一旦上滑也会被流式更新拉回底部。
    //
    // 方向判定优先：手势刚起时位移常小于阈值，先判贴底会一直跟随，
    // 每帧被拉回底部，列表看起来滑不动。回弹与下拉同样向后移动，
    // 只有严格位于范围内才取消跟随。
    //
    // EN
    // The `maxScrollExtent` value already excludes viewport height. Subtracting
    // viewportDimension makes the check always true, so streaming pulls users back
    // down after they scroll up.
    //
    // Direction wins: the first drag frames often move less than the threshold;
    // checking at-bottom first keeps following and pulls back every frame,
    // making the list look unscrollable. Overscroll bounce and pull-to-reveal
    // also move backwards, so only strictly in-range movement cancels following.
    final inRange =
        offset >= position.minScrollExtent &&
        offset < position.maxScrollExtent - 0.5;
    if (inRange && offset < _lastOffset - 0.5) {
      _setSticky(false);
    } else if (position.maxScrollExtent - offset < _stickyThreshold) {
      _setSticky(true);
    }
    _lastOffset = offset;
    if (offset <= _loadMoreDistance) _expandWindow();
  }

  /// ZH
  /// 跟随状态变化只影响悬浮按钮，延迟到帧末刷新，避开布局阶段的滚动通知。
  ///
  /// EN
  /// Following changes affect only the floating button; refresh at frame end to avoid scroll events.
  void _setSticky(bool sticky) {
    if (_sticky == sticky) return;
    _sticky = sticky;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  /// ZH
  /// 回到底部：瞬时定位，流式内容增长时继续跟随。
  ///
  /// EN
  /// Back to bottom: jump instantly, then keep following as streaming content grows.
  void _jumpToBottom() {
    if (!_controller.hasClients) return;
    _setSticky(true);
    _controller.jumpTo(_controller.position.maxScrollExtent);
  }

  /// ZH
  /// 布局后若仍在跟随状态就跳到最新内容。懒加载下列表的
  /// `maxScrollExtent` 可能仍是估算值，跳转后继续调度直到稳定。
  ///
  /// EN
  /// Jump to latest content after layout while still following. With lazy loading,
  /// `maxScrollExtent` may be an estimate; schedule again after jumping until stable.
  void _scheduleFollow() {
    if (_followScheduled) return;
    _followScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _followScheduled = false;
      if (!mounted || !_sticky || !_controller.hasClients) return;
      final target = _controller.position.maxScrollExtent;
      if (_controller.position.pixels != target) {
        _controller.jumpTo(target);
      }
      // ZH
      // 估算的最大偏移可能在本次跳转落地后才更新，仍在跟随时保留帧末复查。
      //
      // EN
      // The estimated max extent may grow after this jump lands; keep a
      // frame-end check while still following. It waits for the next frame
      // rather than requesting one.
      _scheduleFollow();
    });
  }

  /// ZH
  /// 消息 id → 绝对下标；消息变化（追加、编辑、切版本）时重建。
  ///
  /// EN
  /// Message id → absolute index; rebuilt when messages change (append, edit, version switch).
  int? _indexFor(Key key) {
    if (key is! ValueKey<String>) return null;
    final messages = widget.messages;
    if (!identical(messages, _indexedMessages)) {
      _indexedMessages = messages;
      if (messages.length != _indexById.length ||
          (messages.isNotEmpty && !_indexById.containsKey(messages.last.id))) {
        _indexById = {
          for (var index = 0; index < messages.length; index++)
            messages[index].id: index,
        };
      }
    }
    final absolute = _indexById[key.value];
    // ZH
    // 索引表可能滞后：对不上就当未知键处理，让框架按位置重建。
    //
    // EN
    // The index map may lag; treat a mismatch as unknown and let the framework rebuild by position.
    if (absolute == null || messages[absolute].id != key.value) return null;
    final index = absolute - _windowStart;
    return index < 0 ? null : index;
  }

  @override
  Widget build(BuildContext context) {
    final messages = widget.messages;
    final anchorKey = _anchorKeyFor(_keyedMessageId);
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    return Stack(
      children: [
        NotificationListener<ScrollMetricsNotification>(
          // ZH
          // 流式渲染会逐帧撑高内容；尺寸变化也要重新贴底，不能只靠消息更新。
          //
          // EN
          // Streaming grows content per frame; size changes must also re-stick to bottom, not just messages.
          onNotification: (_) {
            if (_sticky) _scheduleFollow();
            return false;
          },
          child: ScrollEdgeFade(
            controller: _controller,
            color: Theme.of(context).colorScheme.surface,
            child: ListView.builder(
              controller: _controller,
              scrollCacheExtent: _correctionPhase == 0
                  ? null
                  : const ScrollCacheExtent.pixels(_measureCacheExtent),
              padding: _listPadding,
              itemCount: messages.length - _windowStart,
              findChildIndexCallback: _indexFor,
              itemBuilder: (context, index) {
                final position = _windowStart + index;
                final message = messages[position];
                final view = _MessageView(
                  message: message,
                  versions: widget.versions[message.id],
                  isLast: position == messages.length - 1,
                  busy: widget.busy,
                  speech: widget.speech,
                  onReadAloud: widget.onReadAloud,
                  onEdit: widget.onEdit,
                  onSelectVersion: widget.onSelectVersion,
                  onRegenerate: widget.onRegenerate,
                  onContinue: widget.onContinue,
                  onRetryUpload: widget.onRetryUpload,
                  skillNames: widget.skillNames,
                  autoCollapseThinking: widget.autoCollapseThinking,
                );
                final item = Padding(
                  // ZH
                  // 顶部留白只加在第一条消息之前，其余消息间距 16。
                  //
                  // EN
                  // Top spacing only before the first message; other messages use 16 spacing.
                  padding: EdgeInsets.only(top: position == 0 ? 0 : 16),
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 760),
                      child: view,
                    ),
                  ),
                );
                return KeyedSubtree(
                  // ZH
                  // 消息 key 供前插历史时按 id 复用子项。
                  //
                  // EN
                  // Message key lets prepended history reuse children by id.
                  key: ValueKey(message.id),
                  // ZH
                  // 锚点包住整条消息，量到的是条目顶端而非正文顶端。
                  //
                  // EN
                  // The anchor wraps the whole message, measuring item top rather than body top.
                  child: anchorKey != null && message.id == _anchorKeyId
                      ? KeyedSubtree(key: anchorKey, child: item)
                      : item,
                );
              },
            ),
          ),
        ),
        Positioned(
          right: 16,
          bottom: 12,
          child: AnimatedSwitcher(
            duration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 150),
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: ScaleTransition(
                scale: Tween<double>(begin: 0.9, end: 1).animate(animation),
                child: child,
              ),
            ),
            child: _sticky
                ? const SizedBox.shrink()
                : _ScrollToBottomButton(onPressed: _jumpToBottom),
          ),
        ),
      ],
    );
  }
}

/// ZH
/// 回到底部悬浮按钮：内容区右下角，用户离开底部时出现。
///
/// EN
/// Scroll-to-bottom button: bottom-right of the content area, shown when the user leaves the bottom.
class _ScrollToBottomButton extends StatelessWidget {
  const _ScrollToBottomButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = ShadTheme.of(context).colorScheme;
    return Tooltip(
      message: l10n.scrollToBottom,
      child: Container(
        decoration: BoxDecoration(
          color: colors.card,
          shape: BoxShape.circle,
          border: Border.all(color: colors.border),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.08),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: ShadIconButton.ghost(
          key: const Key('scroll-to-bottom'),
          onPressed: onPressed,
          icon: const Icon(LucideIcons.arrowDown),
          iconSize: 18,
          width: 40,
          height: 40,
          padding: EdgeInsets.zero,
          foregroundColor: colors.foreground,
          hoverForegroundColor: colors.foreground,
        ),
      ),
    );
  }
}

/// ZH
/// 顶部补历史后需要按插入高度修正偏移；默认控制器做不到，这里补一个钩子。
///
/// EN
/// Prepending history needs an offset fix by inserted height; add a hook the default controller lacks.
class _WindowScrollController extends ScrollController {
  _WindowScrollController({required this.correction});

  final _ScrollCorrection correction;

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _WindowScrollPosition(
    physics: physics,
    context: context,
    initialPixels: initialScrollOffset,
    keepScrollOffset: keepScrollOffset,
    oldPosition: oldPosition,
    debugLabel: debugLabel,
    correction: correction,
  );
}

/// ZH
/// 返回 null 表示不修正；返回数值会在同一帧内重排。
///
/// EN
/// Returning null means no correction; returning a value re-lays out in the same frame.
typedef _ScrollCorrection = double? Function(
  double maxScrollExtent,
  double pixels,
);

class _WindowScrollPosition extends ScrollPositionWithSingleContext {
  _WindowScrollPosition({
    required super.physics,
    required super.context,
    super.initialPixels,
    super.keepScrollOffset,
    super.oldPosition,
    super.debugLabel,
    required this.correction,
  });

  final _ScrollCorrection correction;

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    final delta = correction(maxScrollExtent, pixels);
    if (delta != null) {
      correctPixels(pixels + delta);
      return false;
    }
    return super.applyContentDimensions(minScrollExtent, maxScrollExtent);
  }
}

class _MessageView extends StatelessWidget {
  const _MessageView({
    required this.message,
    required this.versions,
    required this.isLast,
    required this.busy,
    required this.speech,
    required this.onReadAloud,
    required this.onEdit,
    required this.onSelectVersion,
    required this.onRegenerate,
    required this.onContinue,
    required this.onRetryUpload,
    required this.skillNames,
    required this.autoCollapseThinking,
  });

  final Message message;
  final MessageVersions? versions;
  final bool isLast;
  final bool busy;
  final SpeechView speech;
  final void Function(AssistantMessage reply, String text) onReadAloud;
  final Future<bool> Function(UserMessage message, String text)? onEdit;
  final ValueChanged<String>? onSelectVersion;
  final ValueChanged<AssistantMessage>? onRegenerate;
  final ValueChanged<AssistantMessage>? onContinue;
  final ValueChanged<AssistantMessage>? onRetryUpload;

  /// ZH
  /// 已知技能名，用于用户气泡与编辑框的 token 高亮。
  ///
  /// EN
  /// Known skill names for token highlighting in user bubbles and the edit box.
  final Set<String> skillNames;
  final bool autoCollapseThinking;

  @override
  Widget build(BuildContext context) {
    final message = this.message;
    if (message is UserMessage) {
      return _UserMessageView(
        message: message,
        versions: versions,
        onEdit: busy ? null : onEdit,
        onSelectVersion: busy ? null : onSelectVersion,
        skillNames: skillNames,
      );
    }
    if (message is! AssistantMessage) return const SizedBox.shrink();
    return _AssistantMessageView(
      reply: message,
      versions: versions,
      isLast: isLast,
      busy: busy,
      speech: speech,
      onReadAloud: onReadAloud,
      onSelectVersion: onSelectVersion,
      onRegenerate: onRegenerate,
      onContinue: onContinue,
      onRetryUpload: onRetryUpload,
      autoCollapseThinking: autoCollapseThinking,
    );
  }
}

/// ZH
/// 用户提问：右对齐灰色气泡、附件、编辑入口与版本切换（§5.5）。
///
/// EN
/// User question: right-aligned gray bubble, attachments, edit entry and version switcher (§5.5).
class _UserMessageView extends StatefulWidget {
  const _UserMessageView({
    required this.message,
    required this.versions,
    required this.onEdit,
    required this.onSelectVersion,
    required this.skillNames,
  });

  final UserMessage message;
  final MessageVersions? versions;
  final Future<bool> Function(UserMessage message, String text)? onEdit;
  final ValueChanged<String>? onSelectVersion;
  final Set<String> skillNames;

  @override
  State<_UserMessageView> createState() => _UserMessageViewState();
}

class _UserMessageViewState extends State<_UserMessageView> {
  late final SkillTokenController _draft = SkillTokenController(
    knownNames: widget.skillNames,
    text: widget.message.text,
  );
  bool _editing = false;

  @override
  void didUpdateWidget(_UserMessageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    _draft.updateKnownNames(widget.skillNames);
  }

  @override
  void dispose() {
    _draft.dispose();
    super.dispose();
  }

  void _startEditing() {
    _draft.updateKnownNames(widget.skillNames);
    _draft.text = widget.message.text;
    setState(() => _editing = true);
  }

  Future<void> _submit() async {
    final onEdit = widget.onEdit;
    if (onEdit == null) return;
    final text = _draft.text;
    if (text.trim().isEmpty && widget.message.attachments.isEmpty) return;
    if (await onEdit(widget.message, text) && mounted) {
      setState(() => _editing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context)!;
    final colors = ShadTheme.of(context).colorScheme;
    final message = widget.message;
    final versions = widget.versions;
    return Semantics(
      label: strings.userMessage,
      container: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (message.attachments.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: MessageAttachments(attachments: message.attachments),
            ),
          if (_editing)
            _EditBox(
              draft: _draft,
              hint: strings.composerPlaceholder,
              enabled: widget.onEdit != null,
              hasAttachments: message.attachments.isNotEmpty,
              inputFormatters: [
                SkillTokenDeleteFormatter(knownNames: () => widget.skillNames),
              ],
              onCancel: () => setState(() => _editing = false),
              onSubmit: _submit,
            )
          else ...[
            if (message.text.isNotEmpty)
              Container(
                key: Key('user-bubble-${message.id}'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  // ZH
                  // 气泡色不参与 shadcn 语义色表，直接取 chat-demo bubble 令牌。
                  //
                  // EN
                  // Bubble color is outside the shadcn semantic palette; use the chat-demo bubble token directly.
                  color: Theme.of(context).colorScheme.surfaceContainer,
                  borderRadius: BorderRadius.circular(20),
                ),
                // ZH
                // 识别器放在 SelectionArea 内层：Android 的文本选择会抢横向拖拽。
                //
                // EN
                // Place the detector inside SelectionArea: Android text selection would steal horizontal drags.
                child: SelectionArea(
                  child: PushMenuSwipeDetector(
                    child: SkillHighlightedText(
                      text: message.text,
                      knownNames: widget.skillNames,
                      style: TextStyle(
                        fontSize: 16,
                        height: 1.6,
                        color: colors.foreground,
                      ),
                      tokenStyle: TextStyle(color: colors.primary),
                    ),
                  ),
                ),
              ),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (versions != null && versions.hasMultiple)
                  _VersionSwitcher(
                    versions: versions,
                    onSelect: widget.onSelectVersion,
                  ),
                if (message.text.isNotEmpty)
                  _CopyAction(
                    key: ValueKey('copy-message-${message.id}'),
                    tooltip: strings.copy,
                    text: message.text,
                    size: 16,
                  ),
                _IconAction(
                  key: ValueKey('edit-message-${message.id}'),
                  tooltip: strings.edit,
                  icon: LucideIcons.pencil,
                  size: 16,
                  onPressed: widget.onEdit == null ? null : _startEditing,
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _EditBox extends StatelessWidget {
  const _EditBox({
    required this.draft,
    required this.hint,
    required this.enabled,
    required this.hasAttachments,
    required this.onCancel,
    required this.onSubmit,
    this.inputFormatters,
  });

  final TextEditingController draft;
  final String hint;
  final bool enabled;
  final bool hasAttachments;
  final VoidCallback onCancel;
  final VoidCallback onSubmit;
  final List<TextInputFormatter>? inputFormatters;

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context)!;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          SkillTokenHighlight(
            controller: draft,
            child: ShadInput(
              key: const Key('edit-input'),
              controller: draft,
              autofocus: true,
              enabled: enabled,
              minLines: 1,
              maxLines: 6,
              inputFormatters: inputFormatters,
              placeholder: Text(hint),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              ShadButton.outline(
                key: const Key('edit-cancel'),
                onPressed: onCancel,
                child: Text(strings.cancel),
              ),
              const SizedBox(width: 8),
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: draft,
                builder: (context, value, _) {
                  final ready =
                      enabled &&
                      (value.text.trim().isNotEmpty || hasAttachments);
                  return ShadButton(
                    key: const Key('edit-send'),
                    onPressed: ready ? onSubmit : null,
                    child: Text(strings.send),
                  );
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// ZH
/// 兄弟版本切换：`当前 / 总数`，左右各切一条（§5.5）。
///
/// EN
/// Sibling version switcher: `current / total`, one step each side (§5.5).
class _VersionSwitcher extends StatelessWidget {
  const _VersionSwitcher({required this.versions, required this.onSelect});

  final MessageVersions versions;
  final ValueChanged<String>? onSelect;

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context)!;
    final colors = ShadTheme.of(context).colorScheme;
    final previous = versions.previousId;
    final next = versions.nextId;
    final current = versions.index + 1;
    final total = versions.ids.length;
    return Semantics(
      label: strings.messageVersions,
      container: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _IconAction(
            key: const Key('previous-version'),
            tooltip: strings.previousVersion,
            icon: LucideIcons.chevronLeft,
            size: 16,
            onPressed: onSelect != null && previous != null
                ? () => onSelect!(previous)
                : null,
          ),
          Semantics(
            label: strings.versionPosition(current, total),
            child: Text(
              '$current / $total',
              style: TextStyle(fontSize: 12, color: colors.mutedForeground),
            ),
          ),
          _IconAction(
            key: const Key('next-version'),
            tooltip: strings.nextVersion,
            icon: LucideIcons.chevronRight,
            size: 16,
            onPressed: onSelect != null && next != null
                ? () => onSelect!(next)
                : null,
          ),
        ],
      ),
    );
  }
}

/// ZH
/// 复制反馈阶段：空闲、写入中、写入成功。
///
/// EN
/// Copy feedback phases: idle, writing, and written.
enum _CopyPhase { idle, copying, copied }

/// ZH
/// 消息复制按钮：空闲显示复制图标，点击后转 loading，写入成功变成打勾，
/// 短暂停留后回到复制图标。写入失败回到复制图标，不显示打勾。
///
/// EN
/// Message copy button: shows the copy icon at idle, spins while writing, then
/// turns into a check on success and returns to copy after a short hold.
/// A failed write returns to copy without the check.
class _CopyAction extends StatefulWidget {
  const _CopyAction({
    super.key,
    required this.tooltip,
    required this.text,
    this.size = 18,
  });

  /// ZH
  /// 空闲与写入中的 tooltip；成功时改用「已复制」。
  ///
  /// EN
  /// Tooltip at idle and while writing; the success state uses "Copied" instead.
  final String tooltip;

  /// ZH
  /// 写入剪贴板的文本。
  ///
  /// EN
  /// Text written to the clipboard.
  final String text;

  final double size;

  @override
  State<_CopyAction> createState() => _CopyActionState();
}

class _CopyActionState extends State<_CopyAction>
    with SingleTickerProviderStateMixin {
  /// ZH
  /// 剪贴板写入几乎瞬时完成，保底展示 loading，让状态变化可感知。
  ///
  /// EN
  /// Clipboard writes finish almost instantly; hold loading long enough to be seen.
  static const Duration _minLoading = Duration(milliseconds: 150);

  /// ZH
  /// 打勾停留时长，之后回到复制图标。
  ///
  /// EN
  /// How long the check stays before returning to the copy icon.
  static const Duration _confirmation = Duration(milliseconds: 1600);

  /// ZH
  /// 图标切换的淡入缩放时长。
  ///
  /// EN
  /// Fade-and-scale duration for icon swaps.
  static const Duration _swap = Duration(milliseconds: 150);

  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 800),
  );

  _CopyPhase _phase = _CopyPhase.idle;
  Timer? _timer;
  bool _animate = true;
  bool _written = false;
  bool _minLoadingElapsed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _animate = !(MediaQuery.maybeOf(context)?.disableAnimations ?? false);
    _syncSpin();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _spin.dispose();
    super.dispose();
  }

  /// ZH
  /// 写入中旋转；减少动画时静止。
  ///
  /// EN
  /// Spin while writing; static under reduced motion.
  void _syncSpin() {
    final running = _animate && _phase == _CopyPhase.copying;
    if (running && !_spin.isAnimating) {
      _spin.repeat();
    } else if (!running && _spin.isAnimating) {
      _spin.stop();
      _spin.value = 0;
    }
  }

  void _handlePressed() {
    // ZH
    // 写入中忽略连点，避免并发写入与计时错乱。
    //
    // EN
    // Ignore taps while writing so writes and timers cannot overlap.
    if (_phase == _CopyPhase.copying) return;
    _timer?.cancel();
    _written = false;
    _minLoadingElapsed = false;
    setState(() => _phase = _CopyPhase.copying);
    _syncSpin();
    _timer = Timer(_minLoading, () {
      _minLoadingElapsed = true;
      _showCheckIfReady();
    });
    Clipboard.setData(ClipboardData(text: widget.text)).then(
      (_) {
        _written = true;
        _showCheckIfReady();
      },
      onError: (Object _) {
        if (!mounted) return;
        _timer?.cancel();
        setState(() => _phase = _CopyPhase.idle);
        _syncSpin();
      },
    );
  }

  void _showCheckIfReady() {
    if (!mounted || _phase != _CopyPhase.copying) return;
    if (!_written || !_minLoadingElapsed) return;
    _timer?.cancel();
    setState(() => _phase = _CopyPhase.copied);
    _syncSpin();
    _timer = Timer(_confirmation, () {
      if (!mounted) return;
      setState(() => _phase = _CopyPhase.idle);
    });
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context)!;
    final colors = ShadTheme.of(context).colorScheme;
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final copied = _phase == _CopyPhase.copied;
    final Widget icon = switch (_phase) {
      _CopyPhase.idle => Icon(
        LucideIcons.copy,
        key: const ValueKey('copy-icon'),
        size: widget.size,
      ),
      _CopyPhase.copying => RotationTransition(
        key: const ValueKey('copy-loading'),
        turns: _spin,
        child: Icon(LucideIcons.loaderCircle, size: widget.size),
      ),
      _CopyPhase.copied => Icon(
        LucideIcons.check,
        key: const ValueKey('copy-check'),
        size: widget.size,
        color: colors.primary,
      ),
    };
    return Tooltip(
      message: copied ? strings.copied : widget.tooltip,
      child: ShadIconButton.ghost(
        onPressed: _handlePressed,
        icon: AnimatedSwitcher(
          duration: reduceMotion ? Duration.zero : _swap,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.8, end: 1).animate(animation),
              child: child,
            ),
          ),
          child: icon,
        ),
        iconSize: widget.size,
        width: 44,
        height: 44,
        padding: EdgeInsets.zero,
        foregroundColor: copied ? colors.primary : colors.mutedForeground,
        hoverForegroundColor: copied ? colors.primary : colors.foreground,
      ),
    );
  }
}

/// ZH
/// 操作条与切换器共用的图标按钮：视觉 36，点击区 44（§6.1）。
///
/// EN
/// Icon button shared by action bar and switcher: visual 36, hit area 44 (§6.1).
class _IconAction extends StatelessWidget {
  const _IconAction({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.size = 18,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: ShadIconButton.ghost(
        onPressed: onPressed,
        icon: Icon(icon),
        iconSize: size,
        width: 44,
        height: 44,
        padding: EdgeInsets.zero,
        foregroundColor: colors.mutedForeground,
        hoverForegroundColor: colors.foreground,
      ),
    );
  }
}

/// ZH
/// 助手回复：思考 / 工具时间线、正文、来源胶囊与操作条（§5.3–§5.6）。
///
/// EN
/// Assistant reply: thinking / tool timeline, body, source pill and action bar (§5.3–§5.6).
class _AssistantMessageView extends StatelessWidget {
  const _AssistantMessageView({
    required this.reply,
    required this.versions,
    required this.isLast,
    required this.busy,
    required this.speech,
    required this.onReadAloud,
    required this.onSelectVersion,
    required this.onRegenerate,
    required this.onContinue,
    required this.onRetryUpload,
    required this.autoCollapseThinking,
  });

  final AssistantMessage reply;
  final MessageVersions? versions;
  final bool isLast;
  final bool busy;
  final SpeechView speech;
  final void Function(AssistantMessage reply, String text) onReadAloud;
  final ValueChanged<String>? onSelectVersion;
  final ValueChanged<AssistantMessage>? onRegenerate;
  final ValueChanged<AssistantMessage>? onContinue;
  final ValueChanged<AssistantMessage>? onRetryUpload;
  final bool autoCollapseThinking;

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context)!;
    final view = buildReplyView(reply, streaming: reply.isInFlight);
    final refused = reply.stopReason == StopReason.refusal;
    final refusal = refusalText(strings, reply);
    final answerText = view.answer?.text.trim() ?? '';
    final canReadAloud = !reply.isInFlight && !refused && answerText.isNotEmpty;
    final copyText = refused ? (refusal ?? '') : answerText;
    final canCopy =
        copyText.isNotEmpty && reply.status != ReplyStatus.streaming;
    final continuing = canContinueReply(reply) && isLast;
    // ZH
    // 等待首包：还没有思考、工具行或正文时显示三点呼吸（同 chat-demo）。
    //
    // EN
    // Waiting for first chunk: show breathing dots when no thinking, tool row or body yet (as chat-demo).
    final waiting =
        reply.isInFlight &&
        !refused &&
        view.steps.isEmpty &&
        view.answer == null &&
        reply.thinking != true;
    return Semantics(
      label: strings.assistantReply,
      container: true,
      child: SizedBox(
        key: Key('assistant-body-${reply.id}'),
        width: double.infinity,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!refused && (view.steps.isNotEmpty || reply.thinking == true))
              _ThinkingArea(
                reply: reply,
                view: view,
                autoCollapse: autoCollapseThinking,
              ),
            if (!refused && view.answer != null)
              MarkdownView(
                text: view.answer!.markdown,
                streaming: reply.isInFlight,
                sources: view.sources,
                textStyle: markdownBodyStyle(context),
              ),
            if (reply.status == ReplyStatus.error)
              _ReplyError(
                reply: reply,
                busy: busy,
                onRetryUpload: onRetryUpload,
              ),
            if (refusal != null && reply.status != ReplyStatus.error)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: MarkdownView(
                  text: refusal,
                  textStyle: markdownBodyStyle(context),
                ),
              ),
            if (waiting) const _WaitingDots(),
            if (!refused && !reply.isInFlight && view.searchResults.isNotEmpty)
              _SourcePill(sources: view.searchResults),
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: _ActionBar(
                reply: reply,
                versions: versions,
                busy: busy,
                refused: refused,
                canCopy: canCopy,
                copyText: copyText,
                canReadAloud: canReadAloud,
                speech: speech,
                onReadAloud: () => onReadAloud(reply, answerText),
                onSelectVersion: onSelectVersion,
                onRegenerate: onRegenerate,
                onContinue: onContinue,
                continuing: continuing,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionBar extends StatelessWidget {
  const _ActionBar({
    required this.reply,
    required this.versions,
    required this.busy,
    required this.refused,
    required this.canCopy,
    required this.copyText,
    required this.canReadAloud,
    required this.speech,
    required this.onReadAloud,
    required this.onSelectVersion,
    required this.onRegenerate,
    required this.onContinue,
    required this.continuing,
  });

  final AssistantMessage reply;
  final MessageVersions? versions;
  final bool busy;
  final bool refused;
  final bool canCopy;
  final String copyText;
  final bool canReadAloud;
  final SpeechView speech;
  final VoidCallback onReadAloud;
  final ValueChanged<String>? onSelectVersion;
  final ValueChanged<AssistantMessage>? onRegenerate;
  final ValueChanged<AssistantMessage>? onContinue;
  final bool continuing;

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context)!;
    // ZH
    // 生成中不显示操作条；停止入口只在输入区（与 chat-demo 一致，§5.3）。
    //
    // EN
    // Hide the action bar while generating; stop lives only in the composer (same as chat-demo, §5.3).
    if (reply.isInFlight) return const SizedBox.shrink();
    return Semantics(
      label: strings.messageActions,
      container: true,
      // ZH
      // 图标操作靠左，继续生成靠右（同 chat-demo）；窄屏或放大字号时图标换行。
      //
      // EN
      // Icon actions left, Continue right (as chat-demo); icons wrap on narrow screens or large text.
      child: Row(
        children: [
          Expanded(
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (versions != null && versions!.hasMultiple)
                  _VersionSwitcher(
                    versions: versions!,
                    onSelect: onSelectVersion,
                  ),
                if (canCopy)
                  _CopyAction(
                    key: Key('copy-${reply.id}'),
                    tooltip: strings.copy,
                    text: copyText,
                  ),
                if (!refused) ...[
                  if (canReadAloud)
                    ReadAloudButton(
                      phase: speech.phase,
                      active: speech.readingMessageId == reply.id,
                      enabled: !speech.voiceBusy,
                      onPressed: onReadAloud,
                    ),
                  _IconAction(
                    key: Key('regenerate-${reply.id}'),
                    tooltip: strings.regenerate,
                    icon: LucideIcons.refreshCw,
                    onPressed: busy || onRegenerate == null
                        ? null
                        : () => onRegenerate!(reply),
                  ),
                ],
              ],
            ),
          ),
          if (continuing) ...[
            const SizedBox(width: 10),
            _ContinueButton(onPressed: busy ? null : () => onContinue!(reply)),
          ],
        ],
      ),
    );
  }
}

/// ZH
/// 「继续生成」描边按钮；停止提示与操作条共用（§5.3、§5.5）。
///
/// EN
/// Outlined Continue button; shared by stop notice and action bar (§5.3, §5.5).
class _ContinueButton extends StatelessWidget {
  const _ContinueButton({required this.onPressed});

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context)!;
    final colors = ShadTheme.of(context).colorScheme;
    // ZH
    // chat-demo outlined：透明底、前景随正文（深色白 / 浅色黑）、常规字重。
    //
    // EN
    // Match chat-demo outlined: no fill, body-colored text (white/dark, black/light), regular weight.
    return ShadButton.outline(
      key: const Key('continue-reply'),
      onPressed: onPressed,
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      foregroundColor: colors.foreground,
      hoverForegroundColor: colors.foreground,
      child: Text(
        strings.continueGeneration,
        style: const TextStyle(fontSize: 14, height: 22 / 14),
      ),
    );
  }
}

class _ReplyError extends StatelessWidget {
  const _ReplyError({
    required this.reply,
    required this.busy,
    required this.onRetryUpload,
  });

  final AssistantMessage reply;
  final bool busy;
  final ValueChanged<AssistantMessage>? onRetryUpload;

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context)!;
    final color = ShadTheme.of(context).colorScheme.destructive;
    final error = reply.error == null
        ? apiErrorText(strings, ApiErrorCondition.other)
        : replyErrorText(strings, reply.error!);
    final canRetry =
        reply.error?.kind == ApiErrorKind.upload &&
        reply.error?.retryable == true &&
        onRetryUpload != null;
    // ZH
    // 对齐 chat-demo 的 notice：14/22 红字行，图标与首行顶端对齐。
    //
    // EN
    // Match chat-demo notice: 14/22 red text line, icon aligned to the first line top.
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 4, right: 6),
            child: Icon(LucideIcons.circleAlert, size: 14, color: color),
          ),
          Expanded(
            child: Text(
              error,
              style: TextStyle(fontSize: 14, height: 22 / 14, color: color),
            ),
          ),
          if (canRetry)
            ShadButton.link(
              onPressed: busy ? null : () => onRetryUpload!(reply),
              child: Text(strings.retry),
            ),
        ],
      ),
    );
  }
}

/// ZH
/// 等待首包：3 个 6 px 圆点，900 ms 循环、透明度 0.3→1、
/// 相邻相位错开 100 ms；减少动画时静止（同 chat-demo）。
///
/// EN
/// Waiting for first chunk: three 6 px dots, 900 ms cycle, opacity 0.3→1.
/// Adjacent phases are offset by 100 ms; static with reduced motion (as chat-demo).
class _WaitingDots extends StatefulWidget {
  const _WaitingDots();

  @override
  State<_WaitingDots> createState() => _WaitingDotsState();
}

class _WaitingDotsState extends State<_WaitingDots>
    with SingleTickerProviderStateMixin {
  static const _cycle = Duration(milliseconds: 900);

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _cycle,
  );
  bool _animate = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _animate = !(MediaQuery.maybeOf(context)?.disableAnimations ?? false);
    if (_animate && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!_animate && _controller.isAnimating) {
      _controller.stop();
      _controller.value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// ZH
  /// chat-demo 的关键帧：0%/100% 为 0.3，33%–66% 为 1。
  ///
  /// EN
  /// Match chat-demo keyframes: 0%/100% at 0.3, 33%–66% at 1.
  double _opacityAt(double phase) {
    if (phase < 0.33) return 0.3 + 0.7 * (phase / 0.33);
    if (phase < 0.66) return 1;
    return 1 - 0.7 * ((phase - 0.66) / 0.34);
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    return ExcludeSemantics(
      child: SizedBox(
        key: const Key('waiting-dots'),
        height: 34,
        child: Row(
          children: [
            for (var index = 0; index < 3; index++) ...[
              if (index > 0) const SizedBox(width: 6),
              AnimatedBuilder(
                animation: _controller,
                builder: (context, child) {
                  final phase = (_controller.value - index * 0.1 / 0.9) % 1;
                  return Opacity(
                    opacity: _animate ? _opacityAt(phase) : 1,
                    child: child,
                  );
                },
                child: Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: colors.mutedForeground,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// ZH
/// 开启「思考内容自动折叠」后，思考流式输出时内容区的最大高度。
///
/// EN
/// Max height of the thinking body while it streams with thinking auto-collapse on.
const thinkingStreamMaxHeight = 160.0;

/// ZH
/// 最后一个块仍是未收尾的思考块且回复进行中：思考正文正在流式输出。
///
/// EN
/// The trailing block is still an open thinking block in an in-flight reply: thinking text is streaming.
bool _isStreamingThinking(AssistantMessage reply) {
  if (!reply.isInFlight || reply.blocks.isEmpty) return false;
  final last = reply.blocks.last;
  return last is ThinkingBlock && last.endedAt == null;
}

/// ZH
/// 思考与工具步骤的时间线；开启深度思考时带可折叠标题（§5.4）。
/// 开启自动折叠后，只有思考流式期间自动展开，结束即收起，手动点击仍可切换。
///
/// EN
/// Timeline of thinking and tool steps; collapsible header when Deep Search is on (§5.4).
/// With auto-collapse on, it opens only while thinking streams and folds when thinking ends; tapping still toggles it.
class _ThinkingArea extends StatefulWidget {
  const _ThinkingArea({
    required this.reply,
    required this.view,
    required this.autoCollapse,
  });

  final AssistantMessage reply;
  final ReplyView view;
  final bool autoCollapse;

  @override
  State<_ThinkingArea> createState() => _ThinkingAreaState();
}

class _ThinkingAreaState extends State<_ThinkingArea> {
  static const double _followThreshold = 24;

  bool _open = true;
  bool _thinkingStreaming = false;
  bool _followThinking = true;
  bool _thinkingScrollScheduled = false;
  final ScrollController _thinkingScroll = ScrollController();
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _thinkingStreaming = _isStreamingThinking(widget.reply);
    _open = !widget.autoCollapse || _thinkingStreaming;
    _thinkingScroll.addListener(_onThinkingScroll);
    _syncTicker();
    if (_thinkingStreaming) _scheduleThinkingScroll();
  }

  @override
  void didUpdateWidget(_ThinkingArea oldWidget) {
    super.didUpdateWidget(oldWidget);
    final wasStreaming = _thinkingStreaming;
    _thinkingStreaming = _isStreamingThinking(widget.reply);
    if (widget.autoCollapse != oldWidget.autoCollapse) {
      _open = !widget.autoCollapse || _thinkingStreaming;
      _followThinking = true;
    } else if (widget.autoCollapse) {
      if (!wasStreaming && _thinkingStreaming) {
        _open = true;
        _followThinking = true;
      } else if (wasStreaming && !_thinkingStreaming) {
        _open = false;
      }
    }
    if (_thinkingStreaming && _open) _scheduleThinkingScroll();
    _syncTicker();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _thinkingScroll
      ..removeListener(_onThinkingScroll)
      ..dispose();
    super.dispose();
  }

  void _toggleOpen() {
    setState(() {
      _open = !_open;
      if (_open && _thinkingStreaming) _followThinking = true;
    });
    if (_open && _thinkingStreaming) _scheduleThinkingScroll();
  }

  /// ZH
  /// 用户上滑离开底部后暂停自动跟随，回到底部附近再恢复。
  ///
  /// EN
  /// Stop auto-following when the user scrolls up from the bottom; resume near the bottom.
  void _onThinkingScroll() {
    if (!_thinkingScroll.hasClients) return;
    final position = _thinkingScroll.position;
    _followThinking =
        position.maxScrollExtent - position.pixels < _followThreshold;
  }

  /// ZH
  /// 布局后把思考区滚到最新内容；Markdown 节流导致的后续增高由尺寸通知再次触发。
  ///
  /// EN
  /// Scroll the thinking body to its latest content after layout; later growth from Markdown throttling retriggers via metrics notifications.
  void _scheduleThinkingScroll() {
    if (_thinkingScrollScheduled) return;
    _thinkingScrollScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _thinkingScrollScheduled = false;
      if (!mounted ||
          !widget.autoCollapse ||
          !_thinkingStreaming ||
          !_open ||
          !_followThinking ||
          !_thinkingScroll.hasClients) {
        return;
      }
      final position = _thinkingScroll.position;
      final target = position.maxScrollExtent;
      if ((position.pixels - target).abs() > 0.5) {
        _thinkingScroll.jumpTo(target);
      }
    });
  }

  /// ZH
  /// 标题与思考用时每秒刷新；有正文后不再计时。
  ///
  /// EN
  /// Header and thinking time refresh every second; stop timing once the body appears.
  void _syncTicker() {
    final active = widget.reply.isInFlight && widget.view.answer == null;
    if (active && _ticker == null) {
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    } else if (!active) {
      _ticker?.cancel();
      _ticker = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = ShadTheme.of(context).colorScheme;
    final reply = widget.reply;
    final view = widget.view;
    final thinking =
        reply.thinking ?? view.steps.any((step) => step is ThinkingStep);
    final title = thinking ? _title(l10n) : null;
    if (view.steps.isEmpty && title == null) return const SizedBox.shrink();
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final steps = <Widget>[
      for (var index = 0; index < view.steps.length; index++)
        _StepItem(
          step: view.steps[index],
          sources: view.sources,
          searchResults: view.searchResults,
          streaming: reply.isInFlight,
          replyStatus: reply.status,
          isLast: index == view.steps.length - 1,
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title != null)
          Semantics(
            button: true,
            expanded: _open,
            label: title,
            child: GestureDetector(
              key: const Key('thinking-header'),
              behavior: HitTestBehavior.opaque,
              onTap: _toggleOpen,
              child: SizedBox(
                height: 36,
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 18 / 12.5,
                          color: colors.mutedForeground,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    AnimatedRotation(
                      turns: _open ? 0 : -0.5,
                      duration: reduceMotion
                          ? Duration.zero
                          : const Duration(milliseconds: 180),
                      child: Icon(
                        LucideIcons.chevronDown,
                        size: 14,
                        color: colors.mutedForeground,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        if (title == null || _open)
          if (widget.autoCollapse && _thinkingStreaming)
            ConstrainedBox(
              key: const Key('thinking-stream-viewport'),
              constraints: const BoxConstraints(
                maxHeight: thinkingStreamMaxHeight,
              ),
              child: NotificationListener<ScrollMetricsNotification>(
                onNotification: (_) {
                  if (_followThinking) _scheduleThinkingScroll();
                  return false;
                },
                // ZH
                // 固定视口会裁掉上下溢出的思考文字；内容超出视口时上下边缘始终用背景色渐隐收口。
                //
                // EN
                // The capped viewport clips overflowing thinking text; while it overflows, both edges fade into the background.
                child: ScrollEdgeFade(
                  key: const Key('thinking-stream-fade'),
                  controller: _thinkingScroll,
                  color: Theme.of(context).colorScheme.surface,
                  alwaysFadeBothSides: true,
                  child: SingleChildScrollView(
                    key: const Key('thinking-stream-scroll'),
                    controller: _thinkingScroll,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: steps,
                    ),
                  ),
                ),
              ),
            )
          else
            ...steps,
      ],
    );
  }

  String _title(AppLocalizations l10n) {
    final view = widget.view;
    final reply = widget.reply;
    if (view.answer != null) {
      final seconds = replyThinkingSeconds(reply);
      return seconds == null
          ? l10n.deepThinking
          : l10n.thoughtForSeconds(seconds);
    }
    if (!reply.isInFlight) return l10n.stopped;
    final last = view.steps.isEmpty ? null : view.steps.last;
    if (last is SearchStep && last.status == ToolStatus.wip) {
      return isImageSearchKind(last.kind)
          ? l10n.imageSearching
          : l10n.searching;
    }
    if ((last is OpenStep &&
            last.pages.any((page) => page.status == ToolStatus.wip)) ||
        (last is FindStep &&
            last.patterns.any((item) => item.status == ToolStatus.wip))) {
      return l10n.browsingWeb;
    }
    if (last is ReadLinkStep &&
        last.links.any((link) => link.status == ToolStatus.wip)) {
      return l10n.reading;
    }
    final seconds = _streamingSeconds();
    return seconds == null ? l10n.thinking : l10n.thinkingForSeconds(seconds);
  }

  /// ZH
  /// 流式期间思考块的累计用时；没有计时数据时返回 null。
  ///
  /// EN
  /// Accumulated thinking block time while streaming; null when no timing data.
  int? _streamingSeconds() {
    final now = DateTime.now().millisecondsSinceEpoch;
    var millis = 0;
    var timed = false;
    for (final block in widget.reply.blocks.whereType<ThinkingBlock>()) {
      final start = block.startedAt;
      if (start == null) continue;
      timed = true;
      millis += (block.endedAt ?? now) - start;
    }
    return timed ? max(1, (millis / 1000).round()) : null;
  }
}

class _StepItem extends StatelessWidget {
  const _StepItem({
    required this.step,
    required this.sources,
    required this.searchResults,
    required this.streaming,
    required this.replyStatus,
    required this.isLast,
  });

  final ReplyStep step;
  final List<Source> sources;
  final List<Source> searchResults;
  final bool streaming;
  final ReplyStatus replyStatus;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    final step = this.step;
    if (step is ThinkingStep) {
      final colors = ShadTheme.of(context).colorScheme;
      return Container(
        key: const Key('thinking-body'),
        margin: const EdgeInsets.only(top: 4, bottom: 4),
        padding: const EdgeInsets.only(left: 10),
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: colors.border, width: 2)),
        ),
        child: MarkdownView(
          text: step.blocks.map((block) => block.thinking).join(),
          streaming: streaming && isLast,
          dense: true,
          disableLinks: true,
          textStyle: markdownSmallStyle(context),
        ),
      );
    }
    if (step is PreambleStep) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: MarkdownView(
          text: step.markdown,
          streaming: streaming && isLast,
          sources: sources,
          dense: true,
          textStyle: markdownSmallStyle(context),
        ),
      );
    }
    if (step is SearchStep) {
      return _SearchRow(
        step: step,
        searchResults: searchResults,
        streaming: streaming,
        replyStatus: replyStatus,
      );
    }
    if (step is OpenStep) {
      return _OpenRow(step: step, searchResults: searchResults);
    }
    if (step is FindStep) {
      return _FindRow(step: step);
    }
    if (step is ReadLinkStep) {
      return _ReadLinkRow(step: step);
    }
    return const SizedBox.shrink();
  }
}

TextStyle _toolTextStyle(BuildContext context) => TextStyle(
  fontSize: 13,
  height: 18 / 13,
  color: ShadTheme.of(context).colorScheme.mutedForeground,
);

class _ToolRow extends StatelessWidget {
  const _ToolRow({required this.icon, required this.child, this.onTap});

  final IconData icon;
  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 16, color: colors.mutedForeground),
            const SizedBox(width: 6),
            Expanded(child: child),
          ],
        ),
      ),
    );
  }
}

class _SearchRow extends StatefulWidget {
  const _SearchRow({
    required this.step,
    required this.searchResults,
    required this.streaming,
    required this.replyStatus,
  });

  final SearchStep step;
  final List<Source> searchResults;
  final bool streaming;
  final ReplyStatus replyStatus;

  @override
  State<_SearchRow> createState() => _SearchRowState();
}

class _SearchRowState extends State<_SearchRow> {
  Timer? _ticker;
  int _tick = 0;

  @override
  void initState() {
    super.initState();
    _syncTicker();
  }

  @override
  void didUpdateWidget(_SearchRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncTicker();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  /// ZH
  /// 进行中且有多条查询词时每 2 秒轮播一条。
  ///
  /// EN
  /// Rotate one query every 2 seconds while in progress with multiple queries.
  void _syncTicker() {
    final active =
        widget.step.status == ToolStatus.wip && widget.step.queries.length > 1;
    if (active && _ticker == null) {
      _ticker = Timer.periodic(const Duration(seconds: 2), (_) {
        if (mounted) setState(() => _tick++);
      });
    } else if (!active) {
      _ticker?.cancel();
      _ticker = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final step = widget.step;
    final failed = step.status == ToolStatus.failed;
    final interrupted =
        failed &&
        !widget.streaming &&
        widget.replyStatus == ReplyStatus.stopped;
    final clickable = step.status != ToolStatus.wip && step.results.isNotEmpty;
    final style = _toolTextStyle(context);
    final Widget text;
    if (step.status == ToolStatus.wip) {
      if (step.queries.isNotEmpty) {
        text = Text(
          l10n.searchingQuery(step.queries[_tick % step.queries.length]),
          style: style,
        );
      } else {
        text = Text(
          isImageSearchKind(step.kind)
              ? l10n.imageSearching
              : l10n.searchingDots,
          style: style,
        );
      }
    } else if (interrupted) {
      text = Text(l10n.searchStopped, style: style);
    } else if (failed) {
      text = Text(l10n.searchUnavailable, style: style);
    } else if (step.results.isEmpty) {
      text = Text(
        isDeepSearchKind(step.kind)
            ? l10n.noSuitableResults
            : l10n.noRelevantResults,
        style: style,
      );
    } else if (isDeepSearchKind(step.kind)) {
      text = Text(l10n.searchedPages(step.results.length), style: style);
    } else {
      text = Text(l10n.readPages(step.results.length), style: style);
    }

    return _ToolRow(
      icon: LucideIcons.globe,
      onTap: clickable
          ? () => _showSourcesSheet(context, widget.searchResults)
          : null,
      child: Row(
        children: [
          Expanded(child: text),
          if (step.status != ToolStatus.wip && step.results.isNotEmpty)
            _SiteIcons(sources: step.results, size: 16, overlap: 4),
        ],
      ),
    );
  }
}

class _OpenRow extends StatelessWidget {
  const _OpenRow({required this.step, required this.searchResults});

  final OpenStep step;
  final List<Source> searchResults;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = ShadTheme.of(context).colorScheme;
    final allFailed = step.pages.every(
      (page) => page.status == ToolStatus.failed,
    );
    final wip = step.pages.any((page) => page.status == ToolStatus.wip);
    return _ToolRow(
      icon: LucideIcons.globe,
      child: allFailed
          ? Text(l10n.browsePageFailed, style: _toolTextStyle(context))
          : Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  wip
                      ? l10n.browsingWeb
                      : l10n.browsingPages(step.pages.length),
                  style: _toolTextStyle(context),
                ),
                for (final page in step.pages.take(5))
                  _PageLink(page: page, failedTip: l10n.browseFailed),
                if (step.pages.length > 5)
                  GestureDetector(
                    onTap: () => _showSourcesSheet(context, searchResults),
                    child: Text(
                      l10n.viewAll,
                      style: TextStyle(color: colors.primary, fontSize: 13),
                    ),
                  ),
              ],
            ),
    );
  }
}

class _FindRow extends StatelessWidget {
  const _FindRow({required this.step});

  final FindStep step;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final allFailed = step.patterns.every(
      (item) => item.status == ToolStatus.failed,
    );
    return _ToolRow(
      icon: LucideIcons.globe,
      child: allFailed
          ? Text(l10n.findFailed, style: _toolTextStyle(context))
          : Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(l10n.findKeywords, style: _toolTextStyle(context)),
                for (final item in step.patterns) _FindChip(item: item),
              ],
            ),
    );
  }
}

class _ReadLinkRow extends StatelessWidget {
  const _ReadLinkRow({required this.step});

  final ReadLinkStep step;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return _ToolRow(
      icon: LucideIcons.link,
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(l10n.reading, style: _toolTextStyle(context)),
          for (final link in step.links) _PageLink(page: link),
        ],
      ),
    );
  }
}

class _PageLink extends StatelessWidget {
  const _PageLink({required this.page, this.failedTip});

  final PageItem page;
  final String? failedTip;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = ShadTheme.of(context).colorScheme;
    if (page.status == ToolStatus.failed) {
      return Tooltip(
        message: failedTip ?? l10n.browseFailed,
        child: Text(
          page.title,
          style: TextStyle(fontSize: 13, color: colors.mutedForeground),
        ),
      );
    }
    return GestureDetector(
      onTap: () => openExternalLink(page.url, page.title),
      child: Text(
        page.title,
        style: TextStyle(fontSize: 13, color: colors.primary),
      ),
    );
  }
}

class _FindChip extends StatelessWidget {
  const _FindChip({required this.item});

  final FindItem item;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = ShadTheme.of(context).colorScheme;
    final failed = item.status == ToolStatus.failed;
    final chip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: colors.muted,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (item.status == ToolStatus.done)
            Icon(LucideIcons.check, size: 12, color: colors.mutedForeground)
          else if (failed)
            Icon(LucideIcons.x, size: 12, color: colors.mutedForeground),
          if (item.status != ToolStatus.wip) const SizedBox(width: 2),
          Text(
            item.pattern,
            style: TextStyle(fontSize: 12, color: colors.foreground),
          ),
        ],
      ),
    );
    if (!failed) return chip;
    return Tooltip(message: l10n.noMatchingContent, child: chip);
  }
}

/// ZH
/// 「N 个网页」胶囊：站点图标叠加 + 数量，点击打开来源抽屉（§5.6）。
///
/// EN
/// The 'N pages' pill: stacked site icons + count; tap opens the source drawer (§5.6).
class _SourcePill extends StatelessWidget {
  const _SourcePill({required this.sources});

  final List<Source> sources;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = ShadTheme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 2),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Semantics(
          button: true,
          label: '${l10n.pagesCount(sources.length)}, ${l10n.openSource}',
          child: GestureDetector(
            key: const Key('source-pill'),
            onTap: () => _showSourcesSheet(context, sources),
            child: Container(
              height: 36,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: colors.card,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: colors.border),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _SiteIcons(sources: sources, size: 20, overlap: 6),
                  const SizedBox(width: 8),
                  Text(
                    l10n.pagesCount(sources.length),
                    style: TextStyle(
                      fontSize: 13,
                      height: 18 / 13,
                      fontWeight: FontWeight.w500,
                      color: colors.foreground,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// ZH
/// 站点图标叠加；最多 4 个，缺图用 `link` 占位（§5.6）。
///
/// EN
/// Stacked site icons; up to 4, missing uses a `link` placeholder (§5.6).
class _SiteIcons extends StatelessWidget {
  const _SiteIcons({
    required this.sources,
    required this.size,
    required this.overlap,
  });

  final List<Source> sources;
  final double size;
  final double overlap;

  @override
  Widget build(BuildContext context) {
    final shown = sources.take(4).toList();
    if (shown.isEmpty) return const SizedBox.shrink();
    final step = size - overlap;
    return SizedBox(
      width: size + step * (shown.length - 1),
      height: size,
      child: Stack(
        children: [
          for (var index = 0; index < shown.length; index++)
            Positioned(
              left: step * index,
              child: _SiteIcon(
                url: shown[index].siteIcon,
                size: size,
                bordered: index > 0,
              ),
            ),
        ],
      ),
    );
  }
}

class _SiteIcon extends StatelessWidget {
  const _SiteIcon({
    required this.url,
    required this.size,
    this.bordered = false,
  });

  final String? url;
  final double size;
  final bool bordered;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final icon = Icon(
      LucideIcons.link,
      size: size * 0.6,
      color: colors.mutedForeground,
    );
    final uri = url == null ? null : webUri(url!);
    final image = ClipOval(
      child: SizedBox(
        width: size,
        height: size,
        child: uri == null
            ? ColoredBox(
                color: colors.muted,
                child: Center(child: icon),
              )
            : Image.network(
                uri.toString(),
                fit: BoxFit.cover,
                loadingBuilder: (context, child, progress) =>
                    progress == null ? child : ColoredBox(color: colors.muted),
                errorBuilder: (context, error, stackTrace) => ColoredBox(
                  color: colors.muted,
                  child: Center(child: icon),
                ),
              ),
      ),
    );
    if (!bordered) return image;
    return Container(
      padding: const EdgeInsets.all(1),
      decoration: BoxDecoration(color: colors.card, shape: BoxShape.circle),
      child: image,
    );
  }
}

Future<void> _showSourcesSheet(BuildContext context, List<Source> sources) {
  final l10n = AppLocalizations.of(context)!;
  return showShadSheet<void>(
    context: context,
    builder: (context) => ShadSheet(
      title: Text(l10n.searchResults),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.7,
        child: ListView.separated(
          padding: EdgeInsets.zero,
          itemCount: sources.length,
          itemBuilder: (context, index) => _SourceCard(source: sources[index]),
          separatorBuilder: (context, index) => const SizedBox(height: 8),
        ),
      ),
    ),
  );
}

/// ZH
/// 来源卡片：序号、站点、日期、标题、摘要与 URL（§8.3）。
///
/// EN
/// Source card: index, site, date, title, snippet and URL (§8.3).
class _SourceCard extends StatelessWidget {
  const _SourceCard({required this.source});

  final Source source;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = ShadTheme.of(context).colorScheme;
    final date = _displayDate(source.publishedAt);
    final metaStyle = TextStyle(
      fontSize: 12,
      height: 16 / 12,
      color: colors.mutedForeground,
    );
    return GestureDetector(
      key: Key('source-card-${source.index}'),
      onTap: () => openExternalLink(source.url, source.title),
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: colors.card,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: colors.border),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 18,
              height: 18,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: colors.muted,
                shape: BoxShape.circle,
              ),
              child: Text(
                '${source.index}',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: colors.mutedForeground,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      _SiteIcon(url: source.siteIcon, size: 16),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          [
                            source.siteName,
                            if (date.isNotEmpty) date,
                          ].where((part) => part.isNotEmpty).join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: metaStyle,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Semantics(
                    label: l10n.sourceNumber(source.index),
                    child: Text(
                      source.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        height: 19 / 13.5,
                        fontWeight: FontWeight.w500,
                        color: colors.foreground,
                      ),
                    ),
                  ),
                  if (source.snippet != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        source.snippet!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: metaStyle,
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      source.url,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10,
                        height: 14 / 10,
                        color: colors.mutedForeground,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _displayDate(String? value) {
  if (value == null || value.isEmpty) return '';
  final date = DateTime.tryParse(value);
  if (date == null) return value;
  String two(int number) => number.toString().padLeft(2, '0');
  return '${date.year}/${two(date.month)}/${two(date.day)}';
}
