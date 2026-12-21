import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

final String _root = Directory.current.absolute.path;

List<File> _dartFiles(Iterable<String> dirs) => [
  for (final dir in dirs)
    if (Directory(p.join(_root, dir)).existsSync())
      ...Directory(p.join(_root, dir))
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith('.dart')),
];

String _rel(File file) =>
    p.relative(file.path, from: _root).replaceAll(r'\', '/');

String _read(String rel) => File(p.join(_root, rel)).readAsStringSync();

final RegExp _importDirective = RegExp(
  r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''',
  multiLine: true,
);

String? _internalTarget(String from, String uri) {
  if (uri.startsWith('package:seek_chat/')) {
    return 'lib/${uri.substring('package:seek_chat/'.length)}';
  }
  if (uri.startsWith('dart:') || uri.startsWith('package:')) return null;
  return p.posix.normalize(p.posix.join(p.posix.dirname(from), uri));
}

String _layer(String target) {
  if (target == 'lib/main.dart') return 'main';
  final parts = target.split('/');
  if (parts.length < 3 || parts.first != 'lib') return 'other';
  return switch (parts[1]) {
    'app' => 'app',
    'features' => 'feature:${parts[2]}',
    'shared' => 'shared',
    'dev' => 'dev',
    'l10n' => 'l10n',
    _ => 'other',
  };
}

/// Legacy UI files allowed to keep importing `material_ui`. New UI uses shadcn_ui.
/// Remove an entry when its surface migrates; never add one for new UI.
const Set<String> _legacyMaterialUi = {
  'lib/app/app.dart',
  'lib/app/chat_home.dart',
  'lib/app/localization.dart',
  'lib/app/router.dart',
  'lib/app/startup_failure_page.dart',
  'lib/features/chat/attachment_panel.dart',
  'lib/features/chat/attachments_view.dart',
  'lib/features/chat/chat_header.dart',
  'lib/features/chat/chat_page.dart',
  'lib/features/chat/composer.dart',
  'lib/features/chat/markdown_view.dart',
  'lib/features/chat/messages_view.dart',
  'lib/features/chat/photo_strip.dart',
  'lib/features/chat/skill_menu.dart',
  'lib/features/chat/speech/read_aloud_button.dart',
  'lib/features/chat/speech/recording_overlay.dart',
  'lib/features/chat/speech/voice_button.dart',
  'lib/features/history/history_section.dart',
  'lib/features/sessions/session_drawer.dart',
  'lib/features/sessions/session_search_page.dart',
  'lib/features/sessions/session_skeleton.dart',
  'lib/features/settings/settings_account_page.dart',
  'lib/features/settings/settings_data_page.dart',
  'lib/features/settings/settings_font_size_page.dart',
  'lib/features/settings/settings_location_page.dart',
  'lib/features/settings/settings_page.dart',
  'lib/features/settings/settings_personalization_page.dart',
  'lib/features/settings/settings_skill_edit_page.dart',
  'lib/features/settings/settings_skills_page.dart',
  'lib/features/settings/settings_voice_sheet.dart',
  'lib/features/settings/settings_widgets.dart',
  'lib/l10n/generated/app_localizations.dart',
  'lib/shared/markdown_theme.dart',
  'lib/shared/prefs/font_scale_store.dart',
  'lib/shared/prefs/theme_store.dart',
  'lib/shared/theme.dart',
  'lib/shared/toast.dart',
  'lib/shared/widgets/app_dialogs.dart',
  'lib/shared/widgets/horizontal_fade_scroll.dart',
  'lib/shared/widgets/push_menu.dart',
  'lib/shared/widgets/scroll_edge_fade.dart',
};

void main() {
  group('layer boundaries', () {
    test('imports point only downward within the architecture', () {
      final violations = <String>[];
      for (final file in _dartFiles(['lib'])) {
        final from = _rel(file);
        final fromLayer = _layer(from);
        final source = file.readAsStringSync();
        for (final match in _importDirective.allMatches(source)) {
          final target = _internalTarget(from, match.group(1)!);
          if (target == null) continue;
          final toLayer = _layer(target);
          final allowed = switch (fromLayer) {
            'main' => toLayer == 'app',
            'shared' => toLayer == 'shared' || toLayer == 'l10n',
            'l10n' => toLayer == 'l10n',
            final layer when layer.startsWith('feature:') =>
              toLayer == 'shared' || toLayer == 'l10n' || toLayer == layer,
            'dev' =>
              toLayer == 'dev' ||
                  toLayer == 'shared' ||
                  toLayer == 'l10n' ||
                  toLayer.startsWith('feature:'),
            'app' => toLayer != 'main' && toLayer != 'other',
            _ => false,
          };
          if (!allowed) violations.add('$from -> $target');
        }
      }
      expect(
        violations,
        isEmpty,
        reason:
            'main -> app -> features -> shared; features cannot import app, '
            'dev or another feature, and shared cannot import upward.\n'
            '${violations.join('\n')}',
      );
    });

    test('production logging goes only through shared/logging.dart', () {
      final forbidden = <String>[];
      final directLog = RegExp(
        r'^\s*(?:print|debugPrint|developer\.log|stdout\.writeln|stderr\.writeln)\s*\(',
        multiLine: true,
      );
      final call = RegExp(
        r'''\bdebugLog\s*\(\s*(['"])(.*?)\1\s*(?:,\s*([A-Za-z_$][\w$]*)\s*)?\)''',
        dotAll: true,
      );
      for (final file in _dartFiles([
        'lib/app',
        'lib/features',
        'lib/shared',
      ])) {
        final rel = _rel(file);
        if (rel == 'lib/shared/logging.dart') continue;
        final source = file.readAsStringSync();
        if (directLog.hasMatch(source) ||
            _importDirective
                .allMatches(source)
                .any((m) => m.group(1) == 'dart:developer')) {
          forbidden.add('$rel: direct logging API');
        }
        final sites = RegExp(r'\bdebugLog\s*\(').allMatches(source).length;
        final calls = call.allMatches(source).toList();
        if (calls.length != sites) {
          forbidden.add('$rel: debugLog message must be a literal');
        }
        for (final match in calls) {
          if (match.group(2)!.contains(r'$')) {
            forbidden.add('$rel: debugLog message must not interpolate');
          }
          final detail = match.group(3);
          if (detail != null && detail != 'error') {
            forbidden.add('$rel: debugLog detail may only be the caught error');
          }
        }
      }
      expect(forbidden, isEmpty, reason: forbidden.join('\n'));
    });

    test('API key storage is isolated behind ApiKeyStore', () {
      final imports = <String>[];
      final literals = <String>[];
      for (final file in _dartFiles(['lib'])) {
        final rel = _rel(file);
        final source = file.readAsStringSync();
        if (_importDirective
            .allMatches(source)
            .any(
              (m) => m.group(1)!.startsWith('package:flutter_secure_storage/'),
            )) {
          imports.add(rel);
        }
        if (source.contains("'deepseek_api_key'")) literals.add(rel);
      }
      expect(imports, ['lib/shared/security/api_key_store.dart']);
      expect(literals, ['lib/shared/security/api_key_store.dart']);
    });
  });

  group('UI contracts', () {
    test('deprecated Flutter Material imports are absent', () {
      final offenders = <String>[];
      for (final file in _dartFiles([
        'lib',
        'test',
        'integration_test',
        'test_driver',
      ])) {
        final source = file.readAsStringSync();
        if (_importDirective
            .allMatches(source)
            .any((m) => m.group(1) == 'package:flutter/material.dart')) {
          offenders.add(_rel(file));
        }
      }
      expect(offenders, isEmpty, reason: offenders.join('\n'));
    });

    test('material_ui is limited to existing legacy surfaces', () {
      final actual = <String>{};
      for (final file in _dartFiles(['lib'])) {
        final source = file.readAsStringSync();
        if (_importDirective
            .allMatches(source)
            .any((m) => m.group(1) == 'package:material_ui/material_ui.dart')) {
          actual.add(_rel(file));
        }
      }
      expect(
        actual,
        _legacyMaterialUi,
        reason:
            'New UI uses shadcn_ui. Only existing surfaces may import material_ui; '
            'removing it from a migrated surface should also update the allowlist.',
      );
    });

    test('chat drawer uses PushMenu, never Scaffold.drawer', () {
      final scaffoldArgs = RegExp(r'\bScaffold\s*\(([\s\S]*?)\)\s*[,;]');
      final drawerWidget = RegExp(r'(?<![\w.])(?:Navigation)?Drawer\s*\(');
      final drawerNamedArg = RegExp(r'\b(?:end)?[dD]rawer\s*:');
      final offenders = <String>[];
      for (final file in _dartFiles([
        'lib/app',
        'lib/features/chat',
        'lib/features/sessions',
      ])) {
        final source = file.readAsStringSync();
        if (drawerWidget.hasMatch(source)) {
          offenders.add('${_rel(file)}: Drawer()');
        }
        if (scaffoldArgs
            .allMatches(source)
            .any((m) => drawerNamedArg.hasMatch(m.group(1)!))) {
          offenders.add('${_rel(file)}: Scaffold drawer argument');
        }
      }
      expect(offenders, isEmpty, reason: offenders.join('\n'));
    });
  });

  group('dependency and generated-file contracts', () {
    test(
      'shadcn_ui stays in the 0.60 line and Riverpod stays hand-written',
      () {
        final pubspec = _read('pubspec.yaml');
        final version = RegExp(
          r'^\s{2}shadcn_ui:\s*(.+?)\s*$',
          multiLine: true,
        ).firstMatch(pubspec)?.group(1);
        expect(
          version == '^0.60.0' || version == '>=0.60.0 <0.61.0',
          isTrue,
          reason: 'shadcn_ui must stay >=0.60.0 <0.61.0; found $version',
        );
        expect(
          RegExp(
            r'^\s{2}riverpod_(?:generator|annotation):',
            multiLine: true,
          ).hasMatch(pubspec),
          isFalse,
          reason: 'Riverpod providers are hand-written; do not add riverpod_generator.',
        );
      },
    );

    test('generated drift and l10n outputs stay tracked and unignored', () {
      for (final path in [
        'lib/shared/data/database.g.dart',
        'lib/l10n/generated/app_localizations.dart',
        'lib/l10n/generated/app_localizations_en.dart',
        'lib/l10n/generated/app_localizations_zh.dart',
      ]) {
        expect(File(p.join(_root, path)).existsSync(), isTrue, reason: path);
        final tracked = Process.runSync('git', [
          'ls-files',
          '--error-unmatch',
          '--',
          path,
        ], workingDirectory: _root);
        expect(
          tracked.exitCode,
          0,
          reason: '$path must be tracked:\n${tracked.stderr}',
        );
        final ignored = Process.runSync('git', [
          'check-ignore',
          '-q',
          '--',
          path,
        ], workingDirectory: _root);
        expect(ignored.exitCode, isNot(0), reason: '$path must not be ignored');
      }
    });

    test(
      'l10n header uses the material_ui delegate without deprecation noise',
      () {
        expect(
          RegExp(
            r'^header:\s*"?// ignore_for_file: deprecated_member_use"?\s*$',
            multiLine: true,
          ).hasMatch(_read('l10n.yaml')),
          isTrue,
        );
        expect(
          _read('lib/l10n/generated/app_localizations.dart'),
          startsWith('// ignore_for_file: deprecated_member_use\n'),
        );
      },
    );
  });
}
