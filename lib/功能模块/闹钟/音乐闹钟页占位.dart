// 功能模块/闹钟：音乐闹钟页（模块8 接真）。
//
// 规格十二·补 C1：多条闹钟、重复规则、渐入、贪睡、关闭；到点从曲库播放。
//
// 本页已接真（AlarmController + AlarmManager 调度）：
//   · 列表（时间/标签/重复/开关）+ 新增/编辑 + 删除；
//   · 调度失败/权限缺失如实提示（不假成功），可一键跳系统"闹钟和提醒"授权；
//   · 响铃浮层见 响铃浮层.dart（全 App 叠加，触发播放由应用层接线）。
// 平台差异如实提示：iOS/桌面暂不支持系统精确调度（入口置灰并说明）。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../数据层/数据模型/音乐闹钟模型.dart';
import '../../数据层/取数仓库/闹钟调度安卓实现.dart';
import '../../状态层/闹钟番茄状态/闹钟番茄状态.dart';
import '../../共用组件/页面空壳.dart';
import '../../核心层/多语言/多语言服务.dart';

/// 音乐闹钟页（MusicAlarmPageStub；类名保留兼容路由）。
class MusicAlarmPageStub extends ConsumerStatefulWidget {
  const MusicAlarmPageStub({super.key});

  @override
  ConsumerState<MusicAlarmPageStub> createState() =>
      _MusicAlarmPageStubState();
}

class _MusicAlarmPageStubState extends ConsumerState<MusicAlarmPageStub> {
  @override
  Widget build(BuildContext context) {
    final state = ref.watch(alarmStateProvider);
    final notifier = ref.read(alarmStateProvider.notifier);
    final scheme = Theme.of(context).colorScheme;

    return PageShell(
      title: t('音乐闹钟'),
      showBackButton: true,
      actions: [
        IconButton(
          icon: const Icon(Icons.info_outline),
          tooltip: t('闹钟权限说明'),
          onPressed: _showPermissionGuide,
        ),
      ],
      fab: state.scheduleSupported
          ? FloatingActionButton.extended(
              onPressed: () => _editAlarm(context, null),
              icon: const Icon(Icons.add_alarm),
              label: Text(t('新闹钟')),
            )
          : null,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 平台能力说明（如实）：Android 12+ 需"闹钟和提醒"权限。
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(state.capability.noteForUi,
                style: TextStyle(
                    fontSize: 11.5, color: scheme.onSurfaceVariant)),
          ),
          if (state.nextAlarm != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: Text(
                t('下一个：{0} · {1}{2}点').replaceAll('{0}', '${state.nextAlarm!.timeLabel}').replaceAll('{1}', '${state.nextAlarm!.repeat.label} · ').replaceAll('{2}', '${nextTriggerFor(state.nextAlarm!, DateTime.now())?.hour ?? ''}'),
                style: TextStyle(
                    fontSize: 11.5, color: scheme.primary),
              ),
            ),
          Expanded(
            child: state.alarms.isEmpty
                ? Center(
                    child: Text(
                      state.scheduleSupported
                          ? t('还没有闹钟\n点右下角新增一条')
                          : t('当前平台暂不支持系统闹钟调度\n（iOS/桌面版本后续接入）'),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          color: scheme.onSurfaceVariant, height: 1.6),
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
                    children: [
                      for (final alarm in state.alarms)
                        Card(
                          margin: const EdgeInsets.symmetric(vertical: 4),
                          child: ListTile(
                            onTap: () => _editAlarm(context, alarm),
                            title: Text(
                              '${alarm.timeLabel}  ${alarm.label}',
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w600,
                                color: alarm.enabled
                                    ? null
                                    : scheme.onSurfaceVariant,
                              ),
                            ),
                            subtitle: Text(
                              t('{0} · 渐入 {1}s{2} · 音量 {3}%').replaceAll('{0}', '${alarm.repeat.label}').replaceAll('{1}', '${alarm.fadeInSeconds}').replaceAll('{2}', '${alarm.snoozeEnabled ? t(' · 贪睡 {0}分').replaceAll('{2}', '${alarm.snoozeMinutes}') : t(' · 不贪睡')}').replaceAll('{3}', '${alarm.safeVolumePercent}'),
                              style: const TextStyle(fontSize: 12),
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  icon: Icon(Icons.delete_outline,
                                      size: 20,
                                      color: scheme.onSurfaceVariant),
                                  tooltip: t('删除'),
                                  onPressed: () =>
                                      notifier.removeAlarm(alarm.alarmId),
                                ),
                                Switch(
                                  value: alarm.enabled,
                                  onChanged: (v) async {
                                    final err = await notifier
                                        .setAlarmEnabled(alarm.alarmId, v);
                                    if (err != null && mounted) {
                                      ScaffoldMessenger.of(this.context)
                                        ..clearSnackBars()
                                        ..showSnackBar(SnackBar(
                                            content: Text(err)));
                                    }
                                  },
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  /// 新增/编辑闹钟（null = 新增）。
  Future<void> _editAlarm(BuildContext context, MusicAlarm? existing) async {
    final result = await showDialog<MusicAlarm>(
      context: context,
      builder: (_) => _AlarmEditDialog(initial: existing),
    );
    if (result == null || !mounted) return;
    final notifier = ref.read(alarmStateProvider.notifier);
    final err = existing == null
        ? await notifier.addAlarm(result)
        : await notifier.updateAlarm(result);
    if (err != null && mounted) {
      ScaffoldMessenger.of(this.context)
        ..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(err)));
    }
  }

  /// 权限说明 + 一键引导（Android 12+ "闹钟和提醒"授权）。
  Future<void> _showPermissionGuide() async {
    final granted = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(t('闹钟精确触发权限')),
        content: Text(
            t('Android 12 及以上需要"闹钟和提醒"特殊权限才能准点响铃。\n\n未授权时闹钟可能延迟（系统按窗口近似触发）。\n应用重启后闹钟计划会自动恢复（需打开一次本应用）。')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(t('知道了'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(t('去授权'))),
        ],
      ),
    );
    if (granted == true) {
      // 引导去系统"闹钟和提醒"授权页；返回后由用户重试保存/启用（不假成功）。
      await AndroidAlarmScheduler.instance.requestPermissions();
    }
  }
}

/// 编辑对话框（时间/标签/重复/渐入/贪睡/音量）。
class _AlarmEditDialog extends ConsumerStatefulWidget {
  const _AlarmEditDialog({this.initial});

  final MusicAlarm? initial;

  @override
  ConsumerState<_AlarmEditDialog> createState() => _AlarmEditDialogState();
}

class _AlarmEditDialogState extends ConsumerState<_AlarmEditDialog> {
  late int _hour = widget.initial?.hour ?? 7;
  late int _minute = widget.initial?.minute ?? 30;
  late final TextEditingController _label =
      TextEditingController(text: widget.initial?.label ?? '');
  late AlarmRepeatKind _kind =
      widget.initial?.repeat.kind ?? AlarmRepeatKind.daily;
  late final Set<int> _customDays =
      widget.initial?.repeat.customDays ?? {1};
  late int _fadeIn = widget.initial?.fadeInSeconds ?? 15;
  late bool _snooze = widget.initial?.snoozeEnabled ?? true;
  late int _snoozeMinutes = widget.initial?.snoozeMinutes ?? 5;
  late int _volume = widget.initial?.safeVolumePercent ?? 70;
  // 波轮控制器：默认时间选择改用波轮（截图标注①），圆形表盘保留为次入口。
  late final FixedExtentScrollController _hourCtrl =
      FixedExtentScrollController(initialItem: _hour);
  late final FixedExtentScrollController _minuteCtrl =
      FixedExtentScrollController(initialItem: _minute);

  @override
  void dispose() {
    _label.dispose();
    _hourCtrl.dispose();
    _minuteCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dayNames = [t('一'), t('二'), t('三'), t('四'), t('五'), t('六'), t('日')];
    return AlertDialog(
      title: Text(widget.initial == null ? t('新闹钟') : t('编辑闹钟')),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 时间选择：默认波轮上下滚动，右侧小按钮“表盘”仍可打开圆形表盘。
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                _TimeWheel(
                  controller: _hourCtrl,
                  itemCount: 24,
                  value: _hour,
                  onChanged: (v) => setState(() => _hour = v),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 2),
                  child: Text(':',
                      style: TextStyle(
                          fontSize: 30, fontWeight: FontWeight.w600)),
                ),
                _TimeWheel(
                  controller: _minuteCtrl,
                  itemCount: 60,
                  value: _minute,
                  onChanged: (v) => setState(() => _minute = v),
                ),
                const SizedBox(width: 8),
                TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    textStyle: TextStyle(fontSize: 12),
                  ),
                  onPressed: () async {
                    final picked = await showTimePicker(
                      context: context,
                      initialTime: TimeOfDay(hour: _hour, minute: _minute),
                    );
                    if (picked != null && context.mounted) {
                      setState(() {
                        _hour = picked.hour;
                        _minute = picked.minute;
                      });
                      _hourCtrl.jumpToItem(picked.hour);
                      _minuteCtrl.jumpToItem(picked.minute);
                    }
                  },
                  child: Text(t('表盘')),
                ),
              ],
            ),
            TextField(
              controller: _label,
              decoration: InputDecoration(
                  labelText: t('标签（如：起床）'), isDense: true),
            ),
            SizedBox(height: 12),
            // 重复规则
            SegmentedButton<AlarmRepeatKind>(
              segments: [
                ButtonSegment(
                    value: AlarmRepeatKind.once, label: Text(t('一次'))),
                ButtonSegment(
                    value: AlarmRepeatKind.daily, label: Text(t('每天'))),
                ButtonSegment(
                    value: AlarmRepeatKind.workdays, label: Text(t('工作日'))),
                ButtonSegment(
                    value: AlarmRepeatKind.custom, label: Text(t('自定义'))),
              ],
              selected: {_kind},
              onSelectionChanged: (s) => setState(() => _kind = s.first),
            ),
            if (_kind == AlarmRepeatKind.custom)
              Wrap(
                spacing: 6,
                children: [
                  for (var d = 1; d <= 7; d++)
                    FilterChip(
                      label: Text(dayNames[d - 1]),
                      selected: _customDays.contains(d),
                      onSelected: (v) => setState(() {
                        v ? _customDays.add(d) : _customDays.remove(d);
                      }),
                    ),
                ],
              ),
            const SizedBox(height: 12),
            // 渐入
            Row(
              children: [
                Text(t('渐入'), style: TextStyle(fontSize: 13)),
                Expanded(
                  child: SegmentedButton<int>(
                    segments: [
                      ButtonSegment(value: 0, label: Text(t('关'))),
                      ButtonSegment(value: 10, label: Text('10s')),
                      ButtonSegment(value: 15, label: Text('15s')),
                      ButtonSegment(value: 30, label: Text('30s')),
                    ],
                    selected: {_fadeIn},
                    onSelectionChanged: (s) => setState(() => _fadeIn = s.first),
                  ),
                ),
              ],
            ),
            // 贪睡
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(t('允许贪睡'), style: TextStyle(fontSize: 13)),
              value: _snooze,
              onChanged: (v) => setState(() => _snooze = v),
            ),
            if (_snooze)
              Row(
                children: [
                  Text(t('贪睡间隔'), style: TextStyle(fontSize: 13)),
                  Expanded(
                    child: Slider(
                      value: _snoozeMinutes.toDouble(),
                      min: 1,
                      max: 30,
                      divisions: 29,
                      label: t('{0} 分钟').replaceAll('{0}', '${_snoozeMinutes}'),
                      onChanged: (v) =>
                          setState(() => _snoozeMinutes = v.round()),
                    ),
                  ),
                ],
              ),
            // 独立音量（规格 C1：不跟随系统）
            Row(
              children: [
                Text(t('闹钟音量'), style: TextStyle(fontSize: 13)),
                Expanded(
                  child: Slider(
                    value: _volume.toDouble(),
                    min: 0,
                    max: 100,
                    divisions: 20,
                    label: '$_volume%',
                    activeColor: scheme.primary,
                    onChanged: (v) => setState(() => _volume = v.round()),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t('取消')),
        ),
        FilledButton(
          onPressed: () {
            final id = widget.initial?.alarmId ??
                'alarm-${DateTime.now().millisecondsSinceEpoch}';
            Navigator.pop(
              context,
              MusicAlarm(
                alarmId: id,
                hour: _hour,
                minute: _minute,
                label: _label.text.trim().isEmpty ? t('闹钟') : _label.text.trim(),
                enabled: widget.initial?.enabled ?? true,
                repeat: AlarmRepeat(kind: _kind, customDays: _customDays),
                fadeInSeconds: _fadeIn,
                snoozeEnabled: _snooze,
                snoozeMinutes: _snoozeMinutes,
                volumePercent: _volume,
                createdAt: widget.initial?.createdAt ?? DateTime.now(),
              ),
            );
          },
          child: Text(t('保存')),
        ),
      ],
    );
  }
}

/// 时间波轮（截图标注①：默认用波轮调时间，圆形表盘保留但不默认）。
class _TimeWheel extends StatelessWidget {
  const _TimeWheel({
    required this.controller,
    required this.itemCount,
    required this.value,
    required this.onChanged,
  });

  final FixedExtentScrollController controller;
  final int itemCount;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: 60,
      height: 136,
      child: ListWheelScrollView.useDelegate(
        controller: controller,
        itemExtent: 36,
        diameterRatio: 1.6,
        perspective: 0.0035,
        physics: const FixedExtentScrollPhysics(),
        onSelectedItemChanged: (i) {
          if (i != value) onChanged(i);
        },
        childDelegate: ListWheelChildBuilderDelegate(
          childCount: itemCount,
          builder: (context, index) {
            final selected = index == value;
            return Center(
              child: Text(
                index.toString().padLeft(2, '0'),
                style: TextStyle(
                  fontSize: selected ? 26 : 18,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  color: selected
                      ? scheme.primary
                      : scheme.onSurface.withValues(alpha: 0.45),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
