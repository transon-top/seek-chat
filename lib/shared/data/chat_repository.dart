import 'dart:convert';
import 'dart:math' as math;

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../models/json.dart';
import '../models/types.dart';
import 'database.dart';

/// ZH
/// 会话、消息、分支与附件的持久化（`data-model.md`）。
///
/// 流式回复只在内存中合并，仅在状态迁移时落盘；本类在流式期间不写库。
///
/// EN
/// Persistence for sessions, messages, branches, and attachments (`data-model.md`).
///
/// Streaming replies merge in memory and persist only on status transitions, never mid-stream.
class ChatRepository {
  ChatRepository(this._db, {String Function()? newId, int Function()? clock})
      : _newId = newId ?? (() => const Uuid().v4()),
        _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  final AppDatabase _db;
  final String Function() _newId;
  final int Function() _clock;

  // ZH
  // ---------------------------------------------------------------- 会话
  //
  // EN
  // ---------------------------------------------------------------- Sessions

  /// ZH
  /// [includeEmpty] 为 true 时包含尚无消息的会话，供导出使用：
  /// 官方归档可含空会话，导出遗漏会让往返丢失（`history.md` §3）。
  ///
  /// EN
  /// When [includeEmpty] is true, include sessions without messages for export.
  /// Official archives may hold empty sessions; omitting them breaks round-trips (`history.md` §3).
  Future<List<SessionSummary>> listSessions({bool includeEmpty = false}) async =>
      _toSummaries(await _sessionsQuery(includeEmpty: includeEmpty).get());

  /// ZH
  /// 会话列表的响应式来源；drift 在会话增删改后推送新列表。
  ///
  /// EN
  /// Reactive source for the session list; drift pushes a new list after session changes.
  Stream<List<SessionSummary>> watchSessions() =>
      _sessionsQuery().watch().map(_toSummaries);

  /// ZH
  /// 历史列表只含已有消息的会话；新建的草稿会话（尚未发出消息）不展示
  /// （chat-demo 同款）。消息写入后 drift 会重新推送同一查询。
  ///
  /// EN
  /// History lists only sessions with messages. Draft sessions with no message stay hidden.
  /// This matches chat-demo. After a message is written, drift re-pushes the same query.
  Selectable<SessionRow> _sessionsQuery({bool includeEmpty = false}) {
    final query = _db.select(_db.sessions);
    if (!includeEmpty) {
      query.where(
        (t) => existsQuery(
          _db.selectOnly(_db.messages)
            ..addColumns([_db.messages.id])
            ..where(_db.messages.sessionId.equalsExp(t.id)),
        ),
      );
    }
    query.orderBy([(t) => OrderingTerm.desc(t.updatedAt)]);
    return query;
  }

  Future<Session?> getSession(String id) async {
    final row = await (_db.select(_db.sessions)..where((t) => t.id.equals(id)))
        .getSingleOrNull();
    return row == null ? null : _toSession(row);
  }

  Future<Session> createSession() async {
    final now = _clock();
    final id = _newId();
    await _db.into(_db.sessions).insert(SessionsCompanion.insert(
          id: id,
          createdAt: now,
          updatedAt: now,
        ));
    return Session(id: id, title: '', createdAt: _date(now), updatedAt: _date(now));
  }

  /// ZH
  /// 重命名不算活动：会话在列表中的位置不变。
  ///
  /// EN
  /// Renaming is not activity: the session keeps its list position.
  Future<void> renameSession(String sessionId, String title) async {
    await (_db.update(_db.sessions)..where((t) => t.id.equals(sessionId)))
        .write(SessionsCompanion(title: Value(title)));
  }

  /// ZH
  /// 置顶不算活动：不修改 `updatedAt`，只改变分组归属。
  ///
  /// EN
  /// Pinning is not activity: `updatedAt` is untouched; only the grouping changes.
  Future<void> setSessionsPinned(Iterable<String> ids, bool pinned) async {
    final list = ids.toList();
    if (list.isEmpty) return;
    await (_db.update(_db.sessions)..where((t) => t.id.isIn(list)))
        .write(SessionsCompanion(pinned: Value(pinned)));
  }

  /// ZH
  /// 按标题与消息正文搜索会话，返回会话摘要与命中消息片段。
  ///
  /// 用户正文存在 `messages.text`；assistant 正文只在 `blocks` JSON 里，
  /// SQL 先按原文粗筛，再解析文本块校验，排除思考块与工具块。
  /// 每个会话取第一条命中消息作片段；标题命中而正文未命中时退到最新消息。
  ///
  /// EN
  /// Search sessions by title and message text, returning session summaries and matching snippets.
  ///
  /// User text lives in `messages.text`; assistant text lives only in the `blocks` JSON.
  /// SQL coarse-filters raw text, then parses text blocks to exclude thinking and tool blocks.
  /// Each session's first hit is the snippet; title-only hits fall back to the newest message.
  Future<List<SessionSearchHit>> searchSessions(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    final pattern = _likePattern(trimmed);
    final sessionRows = await _db.customSelect(
      '''
      SELECT s.id AS id, s.title AS title, s.created_at AS created_at,
             s.updated_at AS updated_at, s.pinned AS pinned,
             (s.title LIKE ? ESCAPE '\\') AS title_hit
        FROM sessions s
       WHERE s.title LIKE ? ESCAPE '\\'
          OR EXISTS (
               SELECT 1 FROM messages m
                WHERE m.session_id = s.id
                  AND (m.text LIKE ? ESCAPE '\\'
                       OR m.blocks LIKE ? ESCAPE '\\')
             )
       ORDER BY s.updated_at DESC
      ''',
      variables: [
        Variable.withString(pattern),
        Variable.withString(pattern),
        Variable.withString(pattern),
        Variable.withString(pattern),
      ],
      readsFrom: {_db.sessions, _db.messages},
    ).get();
    if (sessionRows.isEmpty) return const [];

    final ids = [for (final row in sessionRows) row.read<String>('id')];
    final titleHits = {
      for (final row in sessionRows)
        if (row.read<int>('title_hit') != 0) row.read<String>('id'),
    };
    final snippets = await _matchingSnippets(ids, pattern, trimmed);
    await _fallbackSnippets(
      [for (final id in titleHits) if (!snippets.containsKey(id)) id],
      snippets,
    );

    return [
      for (final row in sessionRows)
        if (titleHits.contains(row.read<String>('id')) ||
            snippets.containsKey(row.read<String>('id')))
          SessionSearchHit(
            session: SessionSummary(
              id: row.read<String>('id'),
              title: row.read<String>('title'),
              createdAt: _date(row.read<int>('created_at')),
              updatedAt: _date(row.read<int>('updated_at')),
              pinned: row.read<int>('pinned') != 0,
            ),
            snippet: snippets[row.read<String>('id')] ?? '',
          ),
    ];
  }

  /// ZH
  /// 命中消息的片段：先认 `text`，再把 assistant 的文本块拼起来校验。
  ///
  /// EN
  /// Matching-message snippet: check `text` first, then joined assistant text blocks.
  Future<Map<String, String>> _matchingSnippets(
    List<String> sessionIds,
    String pattern,
    String query,
  ) async {
    final snippets = <String, String>{};
    for (final chunk in _chunks(sessionIds)) {
      final rows = await _db.customSelect(
        '''
        SELECT m.session_id AS session_id, m.text AS text, m.blocks AS blocks
          FROM messages m
         WHERE m.session_id IN (${_placeholders(chunk.length)})
           AND (m.text LIKE ? ESCAPE '\\' OR m.blocks LIKE ? ESCAPE '\\')
         ORDER BY m.created_at, m.id
        ''',
        variables: [
          for (final id in chunk) Variable.withString(id),
          Variable.withString(pattern),
          Variable.withString(pattern),
        ],
        readsFrom: {_db.messages},
      ).get();
      for (final row in rows) {
        final sessionId = row.read<String>('session_id');
        if (snippets.containsKey(sessionId)) continue;
        final text = row.read<String?>('text');
        if (text != null && _contains(text, query)) {
          snippets[sessionId] = _searchSnippet(text, query);
          continue;
        }
        final blocks = row.read<String?>('blocks');
        if (blocks == null) continue;
        final plain = _textBlockText(blocks);
        if (_contains(plain, query)) {
          snippets[sessionId] = _searchSnippet(plain, query);
        }
      }
    }
    return snippets;
  }

  /// ZH
  /// 标题命中但没有正文命中时，用该会话最新一条消息兜底。
  ///
  /// EN
  /// On a title-only hit with no body hit, fall back to the session's newest message.
  Future<void> _fallbackSnippets(
    List<String> sessionIds,
    Map<String, String> snippets,
  ) async {
    for (final chunk in _chunks(sessionIds)) {
      final rows = await _db.customSelect(
        '''
        SELECT m.session_id AS session_id, m.text AS text, m.blocks AS blocks
          FROM messages m
         WHERE m.session_id IN (${_placeholders(chunk.length)})
         ORDER BY m.created_at DESC, m.id DESC
        ''',
        variables: [for (final id in chunk) Variable.withString(id)],
        readsFrom: {_db.messages},
      ).get();
      for (final row in rows) {
        final sessionId = row.read<String>('session_id');
        if (snippets.containsKey(sessionId)) continue;
        final text = row.read<String?>('text');
        final blocks = row.read<String?>('blocks');
        final source = text ?? (blocks == null ? '' : _textBlockText(blocks));
        if (source.trim().isNotEmpty) {
          snippets[sessionId] = _searchSnippet(source, '');
        }
      }
    }
  }

  /// ZH
  /// SQLite 的变量上限因版本而异，按会话 id 分批查询。
  ///
  /// EN
  /// SQLite variable limits vary by version, so query session ids in batches.
  static const _searchBatch = 400;

  Iterable<List<String>> _chunks(List<String> ids) sync* {
    for (var start = 0; start < ids.length; start += _searchBatch) {
      yield ids.sublist(start, math.min(start + _searchBatch, ids.length));
    }
  }

  String _textBlockText(String blocks) => decodeReplyBlocks(blocks)
      .whereType<TextBlock>()
      .map((block) => block.text)
      .join('\n');

  String _placeholders(int count) => List.filled(count, '?').join(', ');

  bool _contains(String text, String query) =>
      text.toLowerCase().contains(query.toLowerCase());

  String _likePattern(String query) {
    final escaped = query
        .replaceAll('\\', '\\\\')
        .replaceAll('%', '\\%')
        .replaceAll('_', '\\_');
    return '%$escaped%';
  }

  /// ZH
  /// 片段窗口：命中位置前约 18 字、后约 60 字；截断侧补「…」。
  ///
  /// EN
  /// Snippet window: ~18 chars before and ~60 after the hit; truncated sides get "...".
  String _searchSnippet(String text, String query) {
    final collapsed = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (collapsed.isEmpty) return '';
    final index = collapsed.toLowerCase().indexOf(query.toLowerCase());
    final start = index > 18 ? index - 18 : 0;
    final end = index < 0
        ? math.min(collapsed.length, 60)
        : math.min(collapsed.length, index + query.length + 60);
    final prefix = start > 0 ? '…' : '';
    final suffix = end < collapsed.length ? '…' : '';
    return '$prefix${collapsed.substring(start, end)}$suffix';
  }

  /// ZH
  /// 删除会话及其全部消息，再清理本会话引用过、且不再被引用的附件行。
  /// 返回被移除的附件，供调用方在事务提交后删除本地文件。
  ///
  /// EN
  /// Delete a session and its messages, then clean its referenced attachment rows now unused.
  /// Returns removed attachments; delete local files after the transaction commits.
  Future<List<Attachment>> deleteSession(String sessionId) async {
    var orphans = const <Attachment>[];
    await _db.transaction(() async {
      // ZH
      // Q7：先取出本会话引用过的附件，删除范围不波及其他会话的孤儿行。
      //
      // EN
      // Q7: collect this session's referenced attachments first, so other orphans stay untouched.
      final candidateIds = await _attachmentIdsForSession(sessionId);
      await (_db.delete(_db.sessions)..where((t) => t.id.equals(sessionId)))
          .go();
      if (candidateIds.isEmpty) return;

      final rows = await (_db.select(_db.attachments)
            ..where((t) => t.id.isIn(candidateIds)))
          .get();
      final remainingLinks = await (_db.select(_db.messageAttachments)
            ..where((t) => t.attachmentId.isIn(candidateIds)))
          .get();
      final referenced = {
        for (final link in remainingLinks) link.attachmentId,
      };
      final orphanRows = [
        for (final row in rows)
          if (!referenced.contains(row.id)) row,
      ];
      if (orphanRows.isNotEmpty) {
        await (_db.delete(_db.attachments)
              ..where((t) => t.id.isIn(orphanRows.map((row) => row.id).toList())))
            .go();
      }
      orphans = [for (final row in orphanRows) _toAttachment(row)];
    });
    return orphans;
  }

  // ZH
  // ---------------------------------------------------------------- 消息
  //
  // EN
  // ---------------------------------------------------------------- Messages

  /// ZH
  /// 会话的全部消息，含所有分支，按模型规定的顺序排列。
  ///
  /// EN
  /// All messages in a session, across all branches, in model-defined order.
  Future<List<Message>> loadMessages(String sessionId) async {
    final rows = await (_db.select(_db.messages)
          ..where((t) => t.sessionId.equals(sessionId))
          ..orderBy([
            (t) => OrderingTerm.asc(t.createdAt),
            (t) => OrderingTerm.asc(t.id),
          ]))
        .get();
    return _enrich(rows);
  }

  /// ZH
  /// 打开会话时的读取：残留的 `pending`/`streaming` 回复在返回结果中按
  /// `stopped` 处理并收尾思考块，不写库。
  ///
  /// EN
  /// Read for opening a session: leftover `pending`/`streaming` replies display as `stopped`.
  /// Thinking blocks are settled in the result, and nothing is written to the database.
  Future<List<Message>> loadMessagesForDisplay(String sessionId) async {
    final session = await getSession(sessionId);
    final messages = await loadMessages(sessionId);
    if (session == null) return messages;
    return [
      for (final message in messages)
        _settleInterrupted(message, session.updatedAt),
    ];
  }

  /// ZH
  /// 选中分支：从 `rootMessageId` 沿每行 `selected_child_id` 走出的路径。
  ///
  /// EN
  /// Selected branch: the path from `rootMessageId` following each row's `selected_child_id`.
  Future<List<Message>> visiblePath(String sessionId) async =>
      (await loadConversation(sessionId)).messages;

  /// ZH
  /// 选中分支与每条消息的兄弟版本；聊天页一次读取即可渲染路径和切换器。
  ///
  /// [settleInterrupted] 为真时，残留的 `pending`/`streaming` 回复在返回结果
  /// 中按 `stopped` 显示（不写库），供打开会话时使用。
  ///
  /// EN
  /// Selected branch plus each message's sibling versions; one read renders path and switcher.
  ///
  /// When [settleInterrupted] is true, leftover `pending`/`streaming` replies display
  /// as `stopped` in the result (no database write); used when opening a session.
  Future<({List<Message> messages, Map<String, MessageVersions> versions})>
  loadConversation(
    String sessionId, {
    bool settleInterrupted = false,
  }) async {
    final ids = await _visibleIds(sessionId);
    final messages = settleInterrupted
        ? await loadMessagesForDisplay(sessionId)
        : await loadMessages(sessionId);
    final byId = {for (final message in messages) message.id: message};
    final groups = <String?, List<String>>{};
    for (final message in messages) {
      (groups[message.parentId] ??= []).add(message.id);
    }
    return (
      messages: [
        for (final id in ids)
          if (byId[id] != null) byId[id]!,
      ],
      versions: {
        for (final group in groups.values)
          for (var index = 0; index < group.length; index++)
            group[index]: MessageVersions(
              ids: List<String>.unmodifiable(group),
              index: index,
            ),
      },
    );
  }

  /// ZH
  /// [parentId] 下的兄弟版本；parentId 为 null 时返回根版本。
  ///
  /// EN
  /// Sibling versions under [parentId]; a null parentId returns the root versions.
  Future<List<Message>> siblings(String sessionId, String? parentId) async {
    final rows = await (_db.select(_db.messages)
          ..where((t) =>
              t.sessionId.equals(sessionId) &
              t.parentId.equalsNullable(parentId))
          ..orderBy([
            (t) => OrderingTerm.asc(t.createdAt),
            (t) => OrderingTerm.asc(t.id),
          ]))
        .get();
    return _enrich(rows);
  }

  /// ZH
  /// 把提问追加到选中分支末尾并选中它。
  ///
  /// EN
  /// Append the question to the end of the selected branch and select it.
  Future<UserMessage> addUserMessage({
    required String sessionId,
    required String text,
    List<Attachment> attachments = const [],
  }) async {
    final id = _newId();
    String? parentId;
    late UserMessage message;

    await _db.transaction(() async {
      parentId = await _visibleLeafId(sessionId);
      final createdAt = await _nextTimestamp(
        sessionId,
        parentId,
        parentCreatedAt: parentId == null ? null : await _createdAt(parentId!),
      );

      await _db.into(_db.messages).insert(MessagesCompanion.insert(
            id: id,
            sessionId: sessionId,
            parentId: Value(parentId),
            role: 'user',
            createdAt: createdAt,
            textContent: Value(text),
          ));
      await _writeAttachments(id, attachments);

      if (parentId == null) {
        await (_db.update(_db.sessions)..where((t) => t.id.equals(sessionId)))
            .write(SessionsCompanion(rootMessageId: Value(id)));
      } else {
        await _selectChild(parentId!, id);
      }
      await _touchSession(sessionId, createdAt);

      message = UserMessage(
        id: id,
        parentId: parentId,
        createdAt: _date(createdAt),
        text: text,
        attachments: attachments,
      );
    });

    return message;
  }

  /// ZH
  /// 在 [userMessageId] 下创建 `pending` 回复并选中。
  ///
  /// 重新生成是同一操作：旧回复及其子树保持不变。
  ///
  /// EN
  /// Create and select a `pending` reply under [userMessageId].
  ///
  /// Regeneration is the same operation: the old reply and its subtree stay unchanged.
  Future<AssistantMessage> createReply({
    required String sessionId,
    required String userMessageId,
    required ChatModel model,
    required bool thinking,
    required bool search,
    String? latestReminder,
    String? skillSnapshot,
    bool prefix = true,
  }) async {
    final id = _newId();
    late AssistantMessage message;

    await _db.transaction(() async {
      final createdAt = await _nextTimestamp(
        sessionId,
        userMessageId,
        parentCreatedAt: await _createdAt(userMessageId),
      );

      await _db.into(_db.messages).insert(MessagesCompanion.insert(
            id: id,
            sessionId: sessionId,
            parentId: Value(userMessageId),
            role: 'assistant',
            createdAt: createdAt,
            model: Value(model.wire),
            thinking: Value(thinking),
            search: Value(search),
            latestReminder: Value(latestReminder),
            skillSnapshot: Value(skillSnapshot),
            prefix: Value(prefix),
            status: const Value('pending'),
            blocks: const Value('[]'),
          ));
      await _selectChild(userMessageId, id);
      await _touchSession(sessionId, createdAt);

      message = AssistantMessage(
        id: id,
        parentId: userMessageId,
        createdAt: _date(createdAt),
        status: ReplyStatus.pending,
        blocks: const [],
        model: model,
        thinking: thinking,
        search: search,
        latestReminder: latestReminder,
        skillSnapshot: skillSnapshot,
        prefix: prefix,
      );
    });

    return message;
  }

  /// ZH
  /// 在终态迁移（`done`、`stopped`、`error`）写入回复状态。可空列直接替换，
  /// 不与旧值合并。
  ///
  /// EN
  /// Write reply status on terminal transitions (`done`, `stopped`, `error`).
  /// Nullable columns are replaced, not merged with old values.
  Future<void> updateReply({
    required String messageId,
    required ReplyStatus status,
    required List<ReplyBlock> blocks,
    StopReason? stopReason,
    StopDetails? stopDetails,
    Usage? usage,
    ReplyError? error,
    bool? prefix,
  }) async {
    await (_db.update(_db.messages)..where((t) => t.id.equals(messageId)))
        .write(MessagesCompanion(
      blocks: Value(encodeReplyBlocks(blocks)),
      status: Value(status.name),
      stopReason: Value(stopReason?.wire),
      stopDetails: Value(
        stopDetails == null ? null : jsonEncode(encodeStopDetails(stopDetails)),
      ),
      usage: Value(usage == null ? null : jsonEncode(encodeUsage(usage))),
      error: Value(error == null ? null : encodeReplyError(error)),
      prefix: prefix == null ? const Value.absent() : Value(prefix),
    ));
  }

  /// ZH
  /// 请求发出前写入本轮系统信息快照，时机为附件补齐之后。
  ///
  /// EN
  /// Persist this turn's system-info snapshot before the request, after attachments are complete.
  Future<void> setLatestReminder(String messageId, String latestReminder) async {
    await (_db.update(_db.messages)..where((t) => t.id.equals(messageId)))
        .write(MessagesCompanion(latestReminder: Value(latestReminder)));
  }

  /// ZH
  /// 请求发出前写入本轮技能快照；再次请求时替换为新快照。
  ///
  /// EN
  /// Persist this turn's Skill Snapshot before the request; later requests replace it.
  Future<void> setSkillSnapshot(String messageId, String? skillSnapshot) async {
    await (_db.update(_db.messages)..where((t) => t.id.equals(messageId)))
        .write(MessagesCompanion(skillSnapshot: Value(skillSnapshot)));
  }

  /// ZH
  /// 续写复用同一条 assistant 行及其请求快照。
  ///
  /// EN
  /// Continuation reuses the same assistant row and its request snapshot.
  Future<void> beginContinuation(String messageId) async {
    await _db.transaction(() async {
      final row = await _messageRow(messageId);
      if (row == null) return;
      await (_db.update(_db.messages)..where((t) => t.id.equals(messageId)))
          .write(const MessagesCompanion(
        status: Value('pending'),
        stopReason: Value<String?>(null),
        stopDetails: Value<String?>(null),
        error: Value<String?>(null),
      ));
      await _touchSession(row.sessionId, _clock());
    });
  }

  /// ZH
  /// 在原提问的父节点下新建 user 版本，复制其附件引用，并插入新的
  /// pending 回复。
  ///
  /// EN
  /// Create a new user version under the original question's parent and copy its
  /// attachment links. Insert a new pending reply under that version.
  Future<(UserMessage, AssistantMessage)> editUserMessage({
    required String sessionId,
    required String originalMessageId,
    required String text,
    required ChatModel model,
    required bool thinking,
    required bool search,
    String? latestReminder,
    String? skillSnapshot,
  }) async {
    late UserMessage user;
    late AssistantMessage reply;

    await _db.transaction(() async {
      final original = await _messageRow(originalMessageId);
      if (original == null) {
        throw StateError('message $originalMessageId not found');
      }
      final parentId = original.parentId;
      final createdAt = await _nextTimestamp(
        sessionId,
        parentId,
        parentCreatedAt: parentId == null ? null : await _createdAt(parentId),
      );

      final links = await (_db.select(_db.messageAttachments)
            ..where((t) => t.messageId.equals(originalMessageId))
            ..orderBy([(t) => OrderingTerm.asc(t.position)]))
          .get();
      final attachments = await _attachmentsByIds(
        links.map((link) => link.attachmentId).toList(),
      );

      final userId = _newId();
      await _db.into(_db.messages).insert(MessagesCompanion.insert(
            id: userId,
            sessionId: sessionId,
            parentId: Value(parentId),
            role: 'user',
            createdAt: createdAt,
            textContent: Value(text),
          ));
      for (final link in links) {
        await _db.into(_db.messageAttachments).insert(
              MessageAttachmentsCompanion.insert(
                messageId: userId,
                attachmentId: link.attachmentId,
                position: link.position,
              ),
            );
      }
      if (parentId == null) {
        await (_db.update(_db.sessions)..where((t) => t.id.equals(sessionId)))
            .write(SessionsCompanion(rootMessageId: Value(userId)));
      } else {
        await _selectChild(parentId, userId);
      }

      final replyId = _newId();
      final replyCreatedAt = createdAt + 1;
      await _db.into(_db.messages).insert(MessagesCompanion.insert(
            id: replyId,
            sessionId: sessionId,
            parentId: Value(userId),
            role: 'assistant',
            createdAt: replyCreatedAt,
            model: Value(model.wire),
            thinking: Value(thinking),
            search: Value(search),
            latestReminder: Value(latestReminder),
            skillSnapshot: Value(skillSnapshot),
            prefix: const Value(true),
            status: const Value('pending'),
            blocks: const Value('[]'),
          ));
      await _selectChild(userId, replyId);
      await _touchSession(sessionId, replyCreatedAt);

      user = UserMessage(
        id: userId,
        parentId: parentId,
        createdAt: _date(createdAt),
        text: text,
        attachments: attachments,
      );
      reply = AssistantMessage(
        id: replyId,
        parentId: userId,
        createdAt: _date(replyCreatedAt),
        status: ReplyStatus.pending,
        blocks: const [],
        model: model,
        thinking: thinking,
        search: search,
        latestReminder: latestReminder,
        skillSnapshot: skillSnapshot,
      );
    });

    return (user, reply);
  }

  /// ZH
  /// 在兄弟版本中选中 [messageId]，不写 `updated_at`。
  ///
  /// EN
  /// Select [messageId] among sibling versions without writing `updated_at`.
  Future<void> selectVersion({
    required String sessionId,
    required String messageId,
  }) async {
    final row = await _messageRow(messageId);
    if (row == null) return;
    await _db.transaction(() async {
      final parentId = row.parentId;
      if (parentId == null) {
        await (_db.update(_db.sessions)..where((t) => t.id.equals(sessionId)))
            .write(SessionsCompanion(rootMessageId: Value(messageId)));
      } else {
        await _selectChild(parentId, messageId);
      }
    });
  }

  /// ZH
  /// 启动兜底：残留的 `pending`/`streaming` 回复置为 `stopped`。返回受影响
  /// 的行数。
  ///
  /// EN
  /// Startup fallback: mark leftover `pending`/`streaming` replies as `stopped`.
  /// Returns the number of affected rows.
  Future<int> resetInterruptedReplies() {
    return (_db.update(_db.messages)
          ..where((t) => t.status.isIn(['pending', 'streaming'])))
        .write(const MessagesCompanion(status: Value('stopped')));
  }

  // ZH
  // ------------------------------------------------------------- 导入导出
  //
  // EN
  // ------------------------------------------------------------- Import/Export

  /// ZH
  /// 删除全部会话、消息与附件；返回被移除的附件供调用方清理本地原件。
  ///
  /// EN
  /// Delete all sessions, messages, and attachments; return removed attachments for cleanup.
  Future<List<Attachment>> deleteAllHistory() async {
    var previous = const <Attachment>[];
    await _db.transaction(() async {
      final oldRows = await _db.select(_db.attachments).get();
      previous = [for (final row in oldRows) _toAttachment(row)];
      await _db.delete(_db.messageAttachments).go();
      await _db.delete(_db.messages).go();
      await _db.delete(_db.sessions).go();
      await _db.delete(_db.attachments).go();
    });
    return previous;
  }

  /// ZH
  /// 用归档内容整体替换全部会话、消息与附件（`history.md` §5）。
  ///
  /// 单事务完成：失败时旧数据保留。返回被移除的附件，供调用方在事务提交后
  /// 删除本地原件。
  ///
  /// EN
  /// Replace all sessions, messages, and attachments with archive contents (`history.md` §5).
  ///
  /// Runs in one transaction, so old data survives a failure. Returns removed attachments;
  /// the caller deletes local files after the transaction commits.
  Future<List<Attachment>> replaceAllHistory(
    List<SessionHistory> history,
  ) async {
    var previous = const <Attachment>[];
    await _db.transaction(() async {
      final oldRows = await _db.select(_db.attachments).get();
      previous = [for (final row in oldRows) _toAttachment(row)];

      await _db.delete(_db.messageAttachments).go();
      await _db.delete(_db.messages).go();
      await _db.delete(_db.sessions).go();
      await _db.delete(_db.attachments).go();

      final seen = <String>{};
      for (final tree in history) {
        final session = tree.session;
        await _db.into(_db.sessions).insert(SessionsCompanion.insert(
              id: session.id,
              title: Value(session.title),
              createdAt: session.createdAt.millisecondsSinceEpoch,
              updatedAt: session.updatedAt.millisecondsSinceEpoch,
              rootMessageId: Value(session.rootMessageId),
              pinned: Value(session.pinned),
            ));

        for (final message in tree.messages) {
          switch (message) {
            case UserMessage():
              await _db.into(_db.messages).insert(MessagesCompanion.insert(
                    id: message.id,
                    sessionId: session.id,
                    parentId: Value(message.parentId),
                    selectedChildId: Value(message.selectedChildId),
                    role: 'user',
                    createdAt: message.createdAt.millisecondsSinceEpoch,
                    textContent: Value(message.text),
                  ));
            case AssistantMessage():
              await _db.into(_db.messages).insert(MessagesCompanion.insert(
                    id: message.id,
                    sessionId: session.id,
                    parentId: Value(message.parentId),
                    selectedChildId: Value(message.selectedChildId),
                    role: 'assistant',
                    createdAt: message.createdAt.millisecondsSinceEpoch,
                    model: Value(message.model?.wire),
                    thinking: Value(message.thinking),
                    search: Value(message.search),
                    latestReminder: Value(message.latestReminder),
                    skillSnapshot: Value(message.skillSnapshot),
                    prefix: Value(message.prefix),
                    status: Value(message.status.name),
                    stopReason: Value(message.stopReason?.wire),
                    blocks: Value(encodeReplyBlocks(message.blocks)),
                    stopDetails: Value(
                      message.stopDetails == null
                          ? null
                          : jsonEncode(encodeStopDetails(message.stopDetails!)),
                    ),
                    usage: Value(
                      message.usage == null
                          ? null
                          : jsonEncode(encodeUsage(message.usage!)),
                    ),
                    error: Value(
                      message.error == null
                          ? null
                          : encodeReplyError(message.error!),
                    ),
                  ));
          }
        }
      }

      for (final tree in history) {
        for (final message in tree.messages.whereType<UserMessage>()) {
          for (var position = 0;
              position < message.attachments.length;
              position++) {
            final attachment = message.attachments[position];
            if (seen.add(attachment.id)) {
              await _db.into(_db.attachments).insert(
                    AttachmentsCompanion.insert(
                      id: attachment.id,
                      name: attachment.name,
                      size: attachment.size,
                      isImage: Value(attachment.isImage),
                      mimeType: Value(attachment.mimeType),
                      localPath: Value(attachment.localPath),
                      serverId: Value(attachment.serverId),
                    ),
                  );
            }
            await _db.into(_db.messageAttachments).insert(
                  MessageAttachmentsCompanion.insert(
                    messageId: message.id,
                    attachmentId: attachment.id,
                    position: position,
                  ),
                );
          }
        }
      }
    });
    return previous;
  }

  // ZH
  // ------------------------------------------------------------- 附件
  //
  // EN
  // ------------------------------------------------------------- Attachments

  /// ZH
  /// `server_id` 由引用同一附件的所有消息共享。
  ///
  /// EN
  /// `server_id` is shared by all messages referencing the same attachment.
  Future<void> setAttachmentServerId(String attachmentId, String? serverId) async {
    await (_db.update(_db.attachments)
          ..where((t) => t.id.equals(attachmentId)))
        .write(AttachmentsCompanion(serverId: Value(serverId)));
  }

  /// ZH
  /// 数据库登记的全部原件相对路径，供启动时清理没有数据库记录的文件。
  ///
  /// EN
  /// All original-file relative paths registered in the database, for startup orphan cleanup.
  Future<Set<String>> attachmentLocalPaths() async {
    final rows = await _db.select(_db.attachments).get();
    return {
      for (final row in rows)
        if (row.localPath != null && row.localPath!.isNotEmpty) row.localPath!,
    };
  }

  // ZH
  // ------------------------------------------------------------------ 私有
  //
  // EN
  // ------------------------------------------------------------------ Private

  Future<void> _writeAttachments(
    String messageId,
    List<Attachment> attachments,
  ) async {
    for (var position = 0; position < attachments.length; position++) {
      final attachment = attachments[position];
      await _db.into(_db.attachments).insert(
            AttachmentsCompanion.insert(
              id: attachment.id,
              name: attachment.name,
              size: attachment.size,
              isImage: Value(attachment.isImage),
              mimeType: Value(attachment.mimeType),
              localPath: Value(attachment.localPath),
              serverId: Value(attachment.serverId),
            ),
            mode: InsertMode.insertOrIgnore,
          );
      await _db.into(_db.messageAttachments).insert(
            MessageAttachmentsCompanion.insert(
              messageId: messageId,
              attachmentId: attachment.id,
              position: position,
            ),
          );
    }
  }

  Future<List<Attachment>> _attachmentsByIds(List<String> ids) async {
    if (ids.isEmpty) return const [];
    final rows = await (_db.select(_db.attachments)
          ..where((t) => t.id.isIn(ids)))
        .get();
    return [for (final row in rows) _toAttachment(row)];
  }

  Future<List<Message>> _enrich(List<MessageRow> rows) async {
    if (rows.isEmpty) return const [];
    final links = await (_db.select(_db.messageAttachments)
          ..where((t) => t.messageId.isIn(rows.map((row) => row.id).toList()))
          ..orderBy([(t) => OrderingTerm.asc(t.position)]))
        .get();
    final attachments = await _attachmentsByIds(
      links.map((link) => link.attachmentId).toSet().toList(),
    );
    final byId = {for (final attachment in attachments) attachment.id: attachment};
    final byMessage = <String, List<Attachment>>{};
    for (final link in links) {
      final attachment = byId[link.attachmentId];
      if (attachment == null) continue;
      (byMessage[link.messageId] ??= []).add(attachment);
    }
    return [
      for (final row in rows) _toMessage(row, byMessage[row.id] ?? const []),
    ];
  }

  Message _toMessage(MessageRow row, List<Attachment> attachments) {
    if (row.role == 'user') {
      return UserMessage(
        id: row.id,
        parentId: row.parentId,
        selectedChildId: row.selectedChildId,
        createdAt: _date(row.createdAt),
        text: row.textContent ?? '',
        attachments: attachments,
      );
    }
    return AssistantMessage(
      id: row.id,
      parentId: row.parentId,
      selectedChildId: row.selectedChildId,
      createdAt: _date(row.createdAt),
      model: ChatModel.fromWire(row.model),
      thinking: row.thinking,
      search: row.search,
      latestReminder: row.latestReminder,
      skillSnapshot: row.skillSnapshot,
      prefix: row.prefix ?? true,
      status: _replyStatus(row.status),
      blocks: decodeReplyBlocks(row.blocks),
      stopReason: StopReason.fromWire(row.stopReason),
      stopDetails: parseStopDetails(decodeJsonSource(row.stopDetails)),
      usage: parseUsage(decodeJsonSource(row.usage)),
      error: parseReplyError(row.error),
    );
  }

  List<SessionSummary> _toSummaries(List<SessionRow> rows) => [
        for (final row in rows)
          SessionSummary(
            id: row.id,
            title: row.title,
            createdAt: _date(row.createdAt),
            updatedAt: _date(row.updatedAt),
            pinned: row.pinned,
          ),
      ];

  Session _toSession(SessionRow row) => Session(
        id: row.id,
        title: row.title,
        createdAt: _date(row.createdAt),
        updatedAt: _date(row.updatedAt),
        rootMessageId: row.rootMessageId,
        pinned: row.pinned,
      );

  Attachment _toAttachment(AttachmentRow row) => Attachment(
        id: row.id,
        name: row.name,
        size: row.size,
        isImage: row.isImage,
        mimeType: row.mimeType,
        localPath: row.localPath,
        serverId: row.serverId,
      );

  Future<MessageRow?> _messageRow(String id) async =>
      (_db.select(_db.messages)..where((t) => t.id.equals(id)))
          .getSingleOrNull();

  Future<int> _createdAt(String messageId) async {
    final row = await _messageRow(messageId);
    if (row == null) {
      throw StateError('message $messageId not found');
    }
    return row.createdAt;
  }

  /// ZH
  /// 保证 `ORDER BY created_at` 与父子顺序、版本顺序一致。
  ///
  /// EN
  /// Keep `ORDER BY created_at` consistent with parent-child and version order.
  Future<int> _nextTimestamp(
    String sessionId,
    String? parentId, {
    int? parentCreatedAt,
  }) async {
    var next = _clock();
    if (parentCreatedAt != null && next <= parentCreatedAt) {
      next = parentCreatedAt + 1;
    }
    final lastSibling = await (_db.select(_db.messages)
          ..where((t) =>
              t.sessionId.equals(sessionId) & t.parentId.equalsNullable(parentId))
          ..orderBy([(t) => OrderingTerm.desc(t.createdAt)])
          ..limit(1))
        .getSingleOrNull();
    if (lastSibling != null && next <= lastSibling.createdAt) {
      next = lastSibling.createdAt + 1;
    }
    return next;
  }

  Future<void> _selectChild(String parentId, String childId) async {
    await (_db.update(_db.messages)..where((t) => t.id.equals(parentId)))
        .write(MessagesCompanion(selectedChildId: Value(childId)));
  }

  Future<void> _touchSession(String sessionId, int updatedAt) async {
    await (_db.update(_db.sessions)..where((t) => t.id.equals(sessionId)))
        .write(SessionsCompanion(updatedAt: Value(updatedAt)));
  }

  Future<String?> _visibleLeafId(String sessionId) async {
    final ids = await _visibleIds(sessionId);
    return ids.isEmpty ? null : ids.last;
  }

  Future<List<String>> _visibleIds(String sessionId) async {
    final rows = await _db.customSelect(
      '''
      WITH RECURSIVE path(id, depth) AS (
        SELECT root_message_id, 0 FROM sessions
         WHERE id = ? AND root_message_id IS NOT NULL
        UNION ALL
        SELECT m.selected_child_id, p.depth + 1
          FROM messages m JOIN path p ON m.id = p.id
         WHERE m.selected_child_id IS NOT NULL
      )
      SELECT m.id AS id FROM path p JOIN messages m ON m.id = p.id
       ORDER BY p.depth
      ''',
      variables: [Variable.withString(sessionId)],
      readsFrom: {_db.sessions, _db.messages},
    ).get();
    return [for (final row in rows) row.read<String>('id')];
  }

  Future<List<String>> _attachmentIdsForSession(String sessionId) async {
    final rows = await _db.customSelect(
      '''
      SELECT DISTINCT ma.attachment_id AS id
        FROM message_attachments ma
        JOIN messages m ON m.id = ma.message_id
       WHERE m.session_id = ?
      ''',
      variables: [Variable.withString(sessionId)],
      readsFrom: {_db.messageAttachments, _db.messages},
    ).get();
    return [for (final row in rows) row.read<String>('id')];
  }

  /// ZH
  /// 打开会话时把残留的生成状态视为已停止，并给未结束的思考块补结束时间。
  ///
  /// EN
  /// On session open, treat leftover in-flight state as stopped and close open thinking blocks.
  Message _settleInterrupted(Message message, DateTime at) {
    if (message is! AssistantMessage || !message.isInFlight) {
      return message;
    }
    final endedAt = at.millisecondsSinceEpoch;
    return AssistantMessage(
      id: message.id,
      parentId: message.parentId,
      selectedChildId: message.selectedChildId,
      createdAt: message.createdAt,
      status: ReplyStatus.stopped,
      blocks: [
        for (final block in message.blocks)
          block is ThinkingBlock &&
                  block.startedAt != null &&
                  block.endedAt == null
              ? block.copyWith(endedAt: endedAt)
              : block,
      ],
      model: message.model,
      thinking: message.thinking,
      search: message.search,
      latestReminder: message.latestReminder,
      skillSnapshot: message.skillSnapshot,
      prefix: message.prefix,
      stopReason: message.stopReason,
      stopDetails: message.stopDetails,
      usage: message.usage,
      error: message.error,
    );
  }

  DateTime _date(int epochMillis) =>
      DateTime.fromMillisecondsSinceEpoch(epochMillis);

  ReplyStatus _replyStatus(String? wire) {
    for (final status in ReplyStatus.values) {
      if (status.name == wire) return status;
    }
    return ReplyStatus.error;
  }
}
