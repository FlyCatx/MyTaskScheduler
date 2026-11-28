// 分块分析对话框（R3-L 用户入口）。
//
// 只展示协调器给出的真实预估/覆盖/进度，并明确边界：
//   * 费用未知（按实际请求次数与所用模型计费，不虚构金额）；
//   * 材料会分块发送给当前配置的模型（联网），本地分块与归并本身不联网；
//   * 部分块失败/材料未完整覆盖时不给正式计划，只给失败清单与阻塞原因。

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../state/analysis/chunked_coordinator.dart';
import '../../state/analysis/chunked_job.dart';
import '../../state/analysis/chunked_run_models.dart';
import '../../state/app_controller.dart';
import '../theme.dart';
import '../widgets/bezier_ui.dart';

class ChunkedAnalysisDialog extends StatefulWidget {
  const ChunkedAnalysisDialog({
    super.key,
    required this.controller,
    required this.estimate,
  });

  final AppController controller;
  final ChunkedEstimateView estimate;

  static Future<void> show(
    BuildContext context, {
    required AppController controller,
    required ChunkedEstimateView estimate,
  }) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ChunkedAnalysisDialog(
        controller: controller,
        estimate: estimate,
      ),
    );
  }

  @override
  State<ChunkedAnalysisDialog> createState() => _ChunkedAnalysisDialogState();
}

class _ChunkedAnalysisDialogState extends State<ChunkedAnalysisDialog> {
  bool _running = false;
  bool _previewActionBusy = false;
  JobProgress? _progress;
  ChunkedRunResult? _result;
  String? _error;

  Future<void> _start() async {
    setState(() {
      _running = true;
      _error = null;
      _result = null;
      _progress = null;
    });
    final result = await widget.controller.startChunkedAnalysis(
      onProgress: (progress) {
        if (!mounted) return;
        setState(() => _progress = progress);
      },
    );
    if (!mounted) return;
    setState(() {
      _running = false;
      _result = result;
      _error = result.ok ? null : result.message;
    });
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    // 与执行回顾/OCR 主弹窗一致：居中卡片按窗口计算上限，标题行 + 分隔线 +
    // 可滚动正文 + 分隔线 + 右对齐操作区；右上角关闭与底部关闭走同一规则。
    final width = math.min(620.0, math.max(420.0, media.size.width - 64));
    final height = math.min(680.0, math.max(360.0, media.size.height - 80));
    return Dialog(
      key: const Key('chunked-analysis-dialog'),
      backgroundColor: TsColors.surface,
      insetPadding: const EdgeInsets.all(24),
      shape: const BezierRoundedRectangleBorder(radius: 16),
      child: SizedBox(
        key: const Key('chunked-analysis-card'),
        width: width,
        height: height,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _titleRow(),
            Divider(height: 1, color: TsColors.border),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                child: _content(widget.estimate),
              ),
            ),
            Divider(height: 1, color: TsColors.border),
            _footer(),
          ],
        ),
      ),
    );
  }

  /// 标题行：左“分块分析”，右“关闭”。运行中关闭 / 取消同一规则：
  /// 关闭入口先取消本次分析，不直接丢弃正在进行的任务。
  Widget _titleRow() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 8, 8),
      child: Row(
        children: [
          Icon(Icons.call_split, size: 17, color: TsColors.accent),
          const SizedBox(width: 8),
          const Expanded(
            child: Text('分块分析', style: TextStyle(fontSize: 15)),
          ),
          TsCloseButton(
            key: const Key('chunked-close-icon'),
            tooltip: _running ? '取消本次分析' : '关闭',
            onPressed: _closeOrCancel,
          ),
        ],
      ),
    );
  }

  Widget _footer() {
    return TsDialogActions(
      actions: <TsDialogAction>[
        TsDialogAction(
          key: const Key('chunked-cancel'),
          label: _running ? '取消本次分析' : '关闭',
          role: TsDialogActionRole.secondary,
          onPressed: _closeOrCancel,
        ),
        if (!_running && _result == null)
          TsDialogAction(
            key: const Key('chunked-start'),
            label: '开始分块分析',
            role: TsDialogActionRole.primary,
            // 启动按钮与真实可执行性一致：已有分析在跑时不能再启动第二个作业。
            onPressed: _canStart ? _start : null,
          ),
        if (!_running && _previewView != null)
          TsDialogAction(
            key: const Key('chunked-preview-confirm'),
            // 只有材料完整、无阻塞、无关键待确认项且基线未变时才可点。
            label: _previewActionBusy ? '正在提交…' : '确认生成计划',
            role: TsDialogActionRole.primary,
            onPressed: (_previewView!.canCommit && !_previewActionBusy)
                ? _confirmPreview
                : null,
          ),
      ],
    );
  }

  /// 运行中：取消任务并保留弹窗（等待协调器回报结果）；否则关闭弹窗。
  ///
  /// 关闭预览不提交任何版本（预览只是草稿；正式版本只在确认后生成）。
  void _closeOrCancel() {
    if (_running) {
      widget.controller.cancelChunkedAnalysis();
      return;
    }
    if (widget.controller.chunkedPreviewAvailable) {
      widget.controller.discardChunkedPreview();
    }
    Navigator.of(context).pop();
  }

  ChunkedPreviewView? get _previewView => widget.controller.chunkedPreview;

  /// 与控制器真实可执行性一致：常规分析/分块分析进行中时不能再启动。
  bool get _canStart =>
      !widget.controller.isRunning && !widget.controller.chunkedAnalysisRunning;

  Future<void> _confirmPreview() async {
    setState(() {
      _previewActionBusy = true;
      _error = null;
    });
    final result = await widget.controller.confirmChunkedPreview();
    if (!mounted) return;
    setState(() {
      _previewActionBusy = false;
      _result = result;
      _error = result.ok ? null : result.message;
    });
  }

  Future<void> _toggleTaskExcluded(String candidateId, bool excluded) async {
    final result = widget.controller
        .setChunkedPreviewTaskExcluded(candidateId, excluded: excluded);
    if (!mounted) return;
    setState(() {
      _error = result.ok ? null : result.message;
    });
  }

  Widget _content(ChunkedEstimateView estimate) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _row('材料文档', '${estimate.documentCount} 份'),
        _row('本地材料', '${_formattedBytes(estimate.materialBytes)} / '
            '单请求上限 ${_formattedBytes(estimate.singleRequestUtf8Bytes)}'),
        _row('分块数', '${estimate.chunkCount} 块'),
        _row('预计模型请求',
            '${estimate.estimatedExtractionRequests} 次抽取'
            ' + 最多 ${estimate.estimatedMergeRequestsMax} 次归并'
            '（总上限 ${estimate.maxTotalRequests}）'),
        _row('并发上限', '同时最多 ${estimate.maxConcurrentRequests} 个请求'),
        _row('材料 token（估算）',
            '${estimate.estimatedMaterialTokens}（保守估算，不是计费依据）'),
        // 0.5.1 任务 09：材料为 0 时也说明“仍有其他有效输入”（时间表/计划上下文），
        // 并给一个真的能去添加材料的入口，而不是只把一个计数当作禁用理由。
        if (estimate.documentCount == 0) ...[
          const SizedBox(height: 8),
          Container(
            key: const Key('chunked-no-material-note'),
            padding: const EdgeInsets.all(10),
            decoration: bezierDecoration(color: TsColors.background, radius: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '本次没有可分析的文本材料：将只使用时间表与计划上下文继续分块分析。',
                  key: const Key('chunked-no-material-text'),
                  style: TextStyle(
                      fontSize: 12, height: 1.45, color: TsColors.textSecondary),
                ),
                const SizedBox(height: 4),
                TextButton(
                  key: const Key('chunked-add-material-entry'),
                  style: TsButtons.inline(fontSize: 11.5),
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('关闭后粘贴文字或添加文件'),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 8),
        if (estimate.pageCoverage.isNotEmpty) ...[
          Text('页面/片段覆盖',
              style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: TsColors.textFaint)),
          const SizedBox(height: 4),
          for (final line in estimate.pageCoverage)
            Text('· $line',
                style: TextStyle(
                    fontSize: 12, color: TsColors.textSecondary)),
        ],
        if (estimate.missingPages.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text('缺页（不能当作完整材料）：${estimate.missingPages.join('、')}',
              style: TextStyle(fontSize: 12, color: TsColors.blocked)),
        ],
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(10),
          decoration: bezierDecoration(color: TsColors.background, radius: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(estimate.costNotice,
                  style: TextStyle(
                      fontSize: 12, color: TsColors.textSecondary)),
              const SizedBox(height: 4),
              Text(
                // 只写用户作选择需要的事实：哪些内容会发出去、哪些在本机完成、
                // 什么情况下不会生成正式计划。不写内部流程术语。
                '分块后的材料会分别发送给当前配置的模型（联网）；分块与结果合并'
                '在本机完成。部分块失败或材料覆盖不完整时不会生成正式计划。',
                key: const Key('chunked-network-boundary'),
                style: TextStyle(fontSize: 12, color: TsColors.textSecondary),
              ),
            ],
          ),
        ),
        if (_progress != null) ...[
          const SizedBox(height: 12),
          LinearProgressIndicator(
            value: _progress!.chunksTotal == 0
                ? null
                : _progress!.chunksDone / _progress!.chunksTotal,
            minHeight: 6,
          ),
          const SizedBox(height: 6),
          Text(
            '${_progress!.phase.label} · 已完成 ${_progress!.chunksDone}'
            '/${_progress!.chunksTotal}，失败 ${_progress!.chunksFailed}，'
            '请求 ${_progress!.requestsUsed}',
            key: const Key('chunked-progress'),
            style: TextStyle(fontSize: 12, color: TsColors.textSecondary),
          ),
          if (_progress!.message != null && _progress!.message!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(_progress!.message!,
                  style: TextStyle(
                      fontSize: 11.5, color: TsColors.textFaint)),
            ),
        ],
        if (_result != null) ...[
          const SizedBox(height: 12),
          Text(_result!.message,
              style: TextStyle(
                  fontSize: 12.5,
                  height: 1.45,
                  color: _result!.ok ? TsColors.ready : TsColors.blocked)),
          if (_result!.factsCount > 0)
            Text(
              '事实账本：${_result!.factsCount} 条，待确认 ${_result!.pendingConfirmations} 条',
              style: TextStyle(fontSize: 12, color: TsColors.textSecondary),
            ),
          if (_result!.coverageLines.isNotEmpty)
            for (final line in _result!.coverageLines)
              Text('· $line',
                  style: TextStyle(
                      fontSize: 11.5, color: TsColors.textFaint)),
          if (_result!.blockers.isNotEmpty)
            for (final blocker in _result!.blockers)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text('阻塞：$blocker',
                    style: TextStyle(
                        fontSize: 12, color: TsColors.blocked)),
              ),
        ],
        if (_previewView != null) _previewSection(),
        if (_error != null && _result == null) ...[
          const SizedBox(height: 10),
          Text(_error!,
              key: const Key('chunked-error'),
              style: TextStyle(fontSize: 12.5, color: TsColors.blocked)),
        ],
      ],
    );
  }

  /// 预览区：候选任务/来源/待确认项与人工排除；单独重建后才允许提交。
  Widget _previewSection() {
    final view = _previewView!;
    final preview = view.preview;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 12),
        Text('待确认预览（尚未提交）',
            key: const Key('chunked-preview-title'),
            style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: TsColors.textFaint)),
        const SizedBox(height: 4),
        Text(
          '候选任务 ${preview.tasks.length} 个 · 待确认 ${preview.pending.length} 项'
          ' · 已排除 ${view.excludedCandidateIds.length} 个',
          style: TextStyle(fontSize: 12, color: TsColors.textSecondary),
        ),
        if (view.stale)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              '预览已失效：${view.staleReason}（请关闭后重新分析）',
              key: const Key('chunked-preview-stale'),
              style: TextStyle(fontSize: 12, color: TsColors.blocked),
            ),
          ),
        if (preview.partial || preview.blockers.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              '材料未完整处理，不能生成正式计划',
              key: const Key('chunked-preview-blocked'),
              style: TextStyle(fontSize: 12, color: TsColors.blocked),
            ),
          ),
        // 0.5.1 分组：确认前展示建议的大任务→小任务关系；取消/关闭不产生版本。
        if (preview.groups.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            '建议组织关系（大任务 → 小任务）',
            key: const Key('chunked-preview-groups-title'),
            style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: TsColors.textFaint),
          ),
          for (final group in preview.groups)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(
                _groupLine(preview, view, group),
                key: Key('chunked-preview-group-${group.candidateId}'),
                style: TextStyle(
                  fontSize: 12,
                  height: 1.4,
                  color: group.isEmpty ? TsColors.textFaint : TsColors.textPrimary,
                ),
              ),
            ),
          if (_ungroupedCount(preview, view) > 0)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                '未分组候选任务 ${_ungroupedCount(preview, view)} 个（保持未分组，可稍后手动归组）',
                key: const Key('chunked-preview-ungrouped'),
                style: TextStyle(fontSize: 11.5, color: TsColors.textFaint),
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              '分组只是建议：确认后才会随计划版本提交；取消或关闭不会修改现有计划。',
              style: TextStyle(fontSize: 11.5, color: TsColors.textFaint),
            ),
          ),
        ],
        for (final task in preview.tasks)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    '${view.excludedCandidateIds.contains(task.candidateId) ? '（已排除）' : ''}'
                    '${task.name}'
                    '${task.estimatedHours == null ? '' : ' · 约 ${task.estimatedHours} 小时'}'
                    '${task.deadline == null ? '' : ' · 截止 ${task.deadline}'}'
                    '${task.sourceSegmentIds.isEmpty ? '' : ' · 来源 ${task.sourceSegmentIds.length} 处'}',
                    key: Key('chunked-preview-task-${task.candidateId}'),
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.4,
                      color: view.excludedCandidateIds.contains(task.candidateId)
                          ? TsColors.textFaint
                          : TsColors.textPrimary,
                    ),
                  ),
                ),
                TextButton(
                  key: Key('chunked-preview-exclude-${task.candidateId}'),
                  style: TsButtons.outline(),
                  onPressed: view.committing
                      ? null
                      : () => _toggleTaskExcluded(
                            task.candidateId,
                            !view.excludedCandidateIds.contains(task.candidateId),
                          ),
                  child: Text(
                      view.excludedCandidateIds.contains(task.candidateId)
                          ? '恢复'
                          : '排除'),
                ),
              ],
            ),
          ),
        for (final line in view.coverageLines)
          Text('· $line',
              style: TextStyle(fontSize: 11.5, color: TsColors.textFaint)),
        for (final pending in preview.pending.take(6))
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              '${pending.critical ? '关键待确认' : '待确认'}：${pending.text}',
              style: TextStyle(
                fontSize: 12,
                height: 1.35,
                color: pending.critical ? TsColors.blocked : TsColors.textSecondary,
              ),
            ),
          ),
        for (final note in preview.notes.take(6))
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text('· ${note.text}',
                style: TextStyle(fontSize: 11.5, color: TsColors.textFaint)),
          ),
      ],
    );
  }

  /// 预览中的一行候选组：组名 + 成员任务名；空成员/被排除成员如实标注。
  String _groupLine(
      DraftPlanPreview preview, ChunkedPreviewView view, DraftGroupCandidate group) {
    final namesById = <String, String>{
      for (final task in preview.tasks) task.candidateId: task.name,
    };
    final members = <String>[];
    var excluded = 0;
    for (final id in group.memberCandidateIds) {
      if (view.excludedCandidateIds.contains(id)) {
        excluded++;
        continue;
      }
      final name = namesById[id];
      if (name != null && name.isNotEmpty) members.add(name);
    }
    final suffix = excluded > 0 ? '（另有 $excluded 个成员已被排除）' : '';
    if (members.isEmpty) {
      return '${group.name}：无有效成员，不会提交$suffix';
    }
    return '${group.name}：${members.join('、')}$suffix';
  }

  /// 未被任何候选组包含的（未排除）候选任务数量。
  int _ungroupedCount(DraftPlanPreview preview, ChunkedPreviewView view) {
    final grouped = <String>{
      for (final group in preview.groups)
        for (final id in group.memberCandidateIds)
          if (!view.excludedCandidateIds.contains(id)) id,
    };
    return preview.tasks
        .where((t) => !grouped.contains(t.candidateId))
        .where((t) => !view.excludedCandidateIds.contains(t.candidateId))
        .length;
  }

  Widget _row(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 120,
            child: Text(label,
                style: TextStyle(fontSize: 12, color: TsColors.textFaint)),
          ),
          Expanded(
            child: Text(value,
                style: TextStyle(fontSize: 12, color: TsColors.textPrimary)),
          ),
        ],
      ),
    );
  }

  static String _formattedBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    final kb = bytes / 1024;
    if (kb < 1024) return '${kb.toStringAsFixed(1)} KB';
    return '${(kb / 1024).toStringAsFixed(2)} MB';
  }
}
