// 0.5.1 任务 01：分组数据经真实 BackupService 导出/恢复后保持稳定。
//
// 与 test/task_groups_test.dart 的 Conversation JSON 往返互补：这里走真实
// SessionStore 文件 + BackupService.exportBackup/restoreBackup，验证备份/恢复
// 不需要第二套分组格式，组 ID/名称/顺序/成员/空组/归属来源都不丢。

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:taskscheduler_flutter/src/model/plan.dart';
import 'package:taskscheduler_flutter/src/model/session.dart';
import 'package:taskscheduler_flutter/src/model/task_group.dart';
import 'package:taskscheduler_flutter/src/state/backup_service.dart';
import 'package:taskscheduler_flutter/src/state/session_store.dart';
import 'package:taskscheduler_flutter/src/state/settings_controller.dart';
import 'package:taskscheduler_flutter/src/state/settings_store.dart';

import 'support/test_support.dart';

Future<void> _seedGroupedConversation(SessionStore store) async {
  final version = PlanVersion(
    id: 'ver-grouped',
    conversationId: 'conv-grouped',
    revision: 2,
    createdAt: DateTime.utc(2026, 11, 9, 10),
    summary: '分组备份示例',
    tasks: <TaskRecord>[
      const TaskRecord(id: 'task-a', name: '准备', executionSignature: 'sig-a'),
      const TaskRecord(id: 'task-b', name: '实现', executionSignature: 'sig-b',
          dependsOn: <String>['task-a']),
      const TaskRecord(id: 'task-c', name: '未分组', executionSignature: 'sig-c'),
    ],
    groups: <TaskGroup>[
      const TaskGroup(id: 'grp-1', name: '准备阶段', taskIds: <String>['task-a']),
      const TaskGroup(id: 'grp-2', name: '实现阶段', order: 1,
          taskIds: <String>['task-b']),
      const TaskGroup(id: 'grp-empty', name: '空组', order: 2),
    ],
    groupAssignmentSources: const <String, String>{
      'task-a': 'user',
      'task-b': 'ai',
    },
  );
  final conversation = Conversation(
    id: 'conv-grouped',
    title: '分组备份示例',
    createdAt: DateTime.utc(2026, 11, 9, 10),
    updatedAt: DateTime.utc(2026, 11, 9, 10),
    versions: <PlanVersion>[version],
    currentVersionId: version.id,
  );
  await store.ensureLayout();
  await store.saveConversation(conversation);
  await store.saveIndex(<ConversationSummary>[ConversationSummary.of(conversation)]);
}

void main() {
  late Directory sourceDir;
  late SessionStore sourceStore;
  late SettingsStore sourceSettingsStore;
  late SettingsController sourceSettings;
  late BackupService sourceBackups;
  late String backupPath;

  setUp(() async {
    sourceDir = createTempDataDir('group_backup_src');
    sourceStore = SessionStore(sourceDir);
    sourceSettingsStore = SettingsStore(sourceDir);
    sourceSettings = SettingsController(
      store: sourceSettingsStore,
      bridge: FakeSettingsBridge(),
    );
    addTearDown(sourceSettings.dispose);
    await sourceSettings.load();
    sourceBackups = BackupService(
      store: sourceStore,
      root: sourceDir,
      settings: sourceSettings,
      settingsStore: sourceSettingsStore,
    );
    backupPath =
        '${sourceDir.path}${Platform.pathSeparator}group-backup.json';
  });

  tearDown(() {
    if (sourceDir.existsSync()) sourceDir.deleteSync(recursive: true);
  });

  test('备份 JSON 原样包含 groups/groupAssignmentSources', () async {
    await _seedGroupedConversation(sourceStore);
    final result = await sourceBackups.exportBackup(backupPath);
    expect(result.conversationCount, 1);

    final doc = jsonDecode(await File(backupPath).readAsString())
        as Map<String, dynamic>;
    final conversations = doc['conversations'] as List<dynamic>;
    final version =
        ((conversations.single as Map<String, dynamic>)['versions'] as List)
            .single as Map<String, dynamic>;
    final groups = version['groups'] as List<dynamic>;
    expect(groups, hasLength(3));
    expect((groups[0] as Map<String, dynamic>)['id'], 'grp-1');
    expect((groups[0] as Map<String, dynamic>)['taskIds'], <String>['task-a']);
    expect((groups[2] as Map<String, dynamic>)['taskIds'], isEmpty,
        reason: '空组合法，备份原样保留');
    expect((version['groupAssignmentSources'] as Map)['task-b'], 'ai');
  });

  test('导出→恢复后组 ID/名称/顺序/成员/空组/来源不变，任务不丢', () async {
    await _seedGroupedConversation(sourceStore);
    await sourceBackups.exportBackup(backupPath);

    // 恢复到独立目录，模拟换机/重装后的备份恢复。
    final restoreDir = createTempDataDir('group_backup_dst');
    addTearDown(() {
      if (restoreDir.existsSync()) restoreDir.deleteSync(recursive: true);
    });
    final restoreStore = SessionStore(restoreDir);
    final restoreSettingsStore = SettingsStore(restoreDir);
    final restoreSettings = SettingsController(
      store: restoreSettingsStore,
      bridge: FakeSettingsBridge(),
    );
    addTearDown(restoreSettings.dispose);
    await restoreSettings.load();
    final restoreBackups = BackupService(
      store: restoreStore,
      root: restoreDir,
      settings: restoreSettings,
      settingsStore: restoreSettingsStore,
    );

    final restored = await restoreBackups.restoreBackup(backupPath);
    expect(restored.ok, isTrue, reason: restored.error ?? '');
    expect(restored.restoredConversationCount, 1);

    final conversation = await restoreStore.loadConversation('conv-grouped');
    expect(conversation, isNotNull);
    final version = conversation!.currentVersion!;
    expect(version.tasks.map((t) => t.id),
        <String>['task-a', 'task-b', 'task-c']);
    expect(version.tasks[1].dependsOn, <String>['task-a']);
    expect(version.groups.map((g) => g.id),
        <String>['grp-1', 'grp-2', 'grp-empty']);
    expect(version.groups.map((g) => g.name),
        <String>['准备阶段', '实现阶段', '空组']);
    expect(version.groups.map((g) => g.order), <int>[0, 1, 2]);
    expect(version.groups[0].taskIds, <String>['task-a']);
    expect(version.groups[1].taskIds, <String>['task-b']);
    expect(version.groups[2].isEmpty, isTrue);
    expect(version.groupAssignmentSources['task-a'], 'user');
    expect(version.groupAssignmentSources['task-b'], 'ai');
  });

  test('旧备份（无 groups 键）恢复后读为空分组且任务完整', () async {
    await _seedGroupedConversation(sourceStore);
    await sourceBackups.exportBackup(backupPath);

    // 模拟 0.5.0 旧备份：从会话/版本里删掉分组键，再恢复。
    final doc = jsonDecode(await File(backupPath).readAsString())
        as Map<String, dynamic>;
    final conversations = doc['conversations'] as List<dynamic>;
    final conversation = conversations.single as Map<String, dynamic>;
    final version =
        (conversation['versions'] as List<dynamic>).single as Map<String, dynamic>;
    version.remove('groups');
    version.remove('groupAssignmentSources');
    final legacyPath =
        '${sourceDir.path}${Platform.pathSeparator}legacy-backup.json';
    await File(legacyPath).writeAsString(jsonEncode(doc));

    final restoreDir = createTempDataDir('group_backup_legacy');
    addTearDown(() {
      if (restoreDir.existsSync()) restoreDir.deleteSync(recursive: true);
    });
    final restoreStore = SessionStore(restoreDir);
    final restoreSettingsStore = SettingsStore(restoreDir);
    final restoreSettings = SettingsController(
      store: restoreSettingsStore,
      bridge: FakeSettingsBridge(),
    );
    addTearDown(restoreSettings.dispose);
    await restoreSettings.load();
    final restoreBackups = BackupService(
      store: restoreStore,
      root: restoreDir,
      settings: restoreSettings,
      settingsStore: restoreSettingsStore,
    );

    final restored = await restoreBackups.restoreBackup(legacyPath);
    expect(restored.ok, isTrue, reason: restored.error ?? '');
    final conversation2 = await restoreStore.loadConversation('conv-grouped');
    final version2 = conversation2!.currentVersion!;
    expect(version2.groups, isEmpty);
    expect(version2.groupAssignmentSources, isEmpty);
    expect(version2.tasks.map((t) => t.id),
        <String>['task-a', 'task-b', 'task-c']);
  });
}
