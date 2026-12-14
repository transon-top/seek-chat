import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:seek_chat/shared/data/chat_repository.dart';
import 'package:seek_chat/shared/data/database.dart';
import 'package:seek_chat/shared/models/types.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

void main() {
  test(
    'schema 2 upgrades to 3, keeps old rows and adds skill_snapshot',
    () async {
      final dir = await Directory.systemTemp.createTemp('seek_chat_migration');
      addTearDown(() => dir.delete(recursive: true));
      final file = File(p.join(dir.path, 'migration.sqlite'));

      final raw = sqlite.sqlite3.open(file.path);
      raw.execute('''
      CREATE TABLE sessions (
        id TEXT NOT NULL,
        title TEXT NOT NULL DEFAULT '',
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        root_message_id TEXT NULL,
        pinned INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (id)
      )
    ''');
      raw.execute('''
      CREATE TABLE messages (
        id TEXT NOT NULL,
        session_id TEXT NOT NULL REFERENCES sessions (id) ON DELETE CASCADE,
        parent_id TEXT NULL,
        selected_child_id TEXT NULL,
        role TEXT NOT NULL CHECK (role IN ('user', 'assistant')),
        created_at INTEGER NOT NULL,
        text TEXT NULL,
        model TEXT NULL,
        thinking INTEGER NULL,
        search INTEGER NULL,
        latest_reminder TEXT NULL,
        prefix INTEGER NULL,
        status TEXT NULL
          CHECK (status IN ('pending', 'streaming', 'done', 'stopped', 'error')),
        stop_reason TEXT NULL,
        blocks TEXT NULL,
        stop_details TEXT NULL,
        usage TEXT NULL,
        error TEXT NULL,
        PRIMARY KEY (id),
        CHECK ((role = 'user' AND text IS NOT NULL) OR
               (role = 'assistant' AND status IS NOT NULL))
      )
    ''');
      raw.execute('''
      CREATE TABLE attachments (
        id TEXT NOT NULL,
        name TEXT NOT NULL,
        size INTEGER NOT NULL,
        is_image INTEGER NOT NULL DEFAULT 0,
        mime_type TEXT NOT NULL DEFAULT '',
        local_path TEXT NULL,
        server_id TEXT NULL,
        PRIMARY KEY (id)
      )
    ''');
      raw.execute('''
      CREATE TABLE message_attachments (
        message_id TEXT NOT NULL REFERENCES messages (id) ON DELETE CASCADE,
        attachment_id TEXT NOT NULL REFERENCES attachments (id),
        position INTEGER NOT NULL,
        PRIMARY KEY (message_id, attachment_id)
      )
    ''');
      raw.execute('''
      INSERT INTO sessions (id, title, created_at, updated_at, root_message_id)
      VALUES ('s1', 'Old', 1, 2, 'u1')
    ''');
      raw.execute('''
      INSERT INTO messages (id, session_id, role, created_at, text)
      VALUES ('u1', 's1', 'user', 1, '/translate hello')
    ''');
      raw.execute('''
      INSERT INTO messages (id, session_id, parent_id, role, created_at, status, blocks)
      VALUES ('a1', 's1', 'u1', 'assistant', 2, 'done', '[]')
    ''');
      raw.execute(
        "UPDATE messages SET selected_child_id = 'a1' WHERE id = 'u1'",
      );
      raw.execute('PRAGMA user_version = 2');
      raw.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      final repository = ChatRepository(db);

      final columns = await db
          .customSelect("PRAGMA table_info('messages')")
          .get();
      expect(
        columns.map((row) => row.read<String>('name')),
        contains('skill_snapshot'),
      );

      final oldPath = await repository.visiblePath('s1');
      expect(oldPath, hasLength(2));
      expect((oldPath.last as AssistantMessage).skillSnapshot, isNull);

      final reply = await repository.createReply(
        sessionId: 's1',
        userMessageId: 'u1',
        model: ChatModel.deepseekFlash,
        thinking: false,
        search: false,
      );
      const snapshot =
          '{"v":1,"skills":[{"name":"translate","instruction":"翻译成英文。"}]}';
      await repository.setSkillSnapshot(reply.id, snapshot);

      final updated = await repository.visiblePath('s1');
      expect((updated.last as AssistantMessage).skillSnapshot, snapshot);
    },
  );
}
