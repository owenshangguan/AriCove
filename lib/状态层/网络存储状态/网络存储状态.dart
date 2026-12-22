// =============================================================================
// 📄 网络存储状态.dart
// =============================================================================
// 所属层级：状态层
// 职责：网络存储快捷入口卡片的列表、改名、改地址、删除、点卡片连接。
// 被谁用：歌单页（左一屏）的「网络存储」卡片区、设置里的 WebDAV / SMB 连接区块（保存后落卡）。
// =============================================================================

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../核心层/工具/应用日志.dart';
import '../../数据层/数据模型/网络存储模型.dart';
import '../../数据层/取数仓库/网络存储仓库.dart';

/// 网络存储卡片状态。
class NetworkStorageState {
  const NetworkStorageState({
    this.entries = const <NetworkStorageEntry>[],
    this.loading = true,
    this.busyId,
  });

  final List<NetworkStorageEntry> entries;

  /// 首次从本机读取中。
  final bool loading;

  /// 正在连接/探测的卡片 id（卡片上转圈用）。
  final String? busyId;

  bool get isEmpty => entries.isEmpty;

  NetworkStorageState copyWith({
    List<NetworkStorageEntry>? entries,
    bool? loading,
    String? busyId,
    bool clearBusy = false,
  }) {
    return NetworkStorageState(
      entries: entries ?? this.entries,
      loading: loading ?? this.loading,
      busyId: clearBusy ? null : (busyId ?? this.busyId),
    );
  }
}

/// 网络存储卡片控制器。
class NetworkStorageController extends Notifier<NetworkStorageState> {
  @override
  NetworkStorageState build() {
    // 启动就拉一次本机卡片（很快，只是一个小 JSON）。
    Future.microtask(load);
    return const NetworkStorageState();
  }

  /// 从本机重新读取卡片列表。
  Future<void> load() async {
    final list = await NetworkStorageStore.loadAll();
    // 列表为空也要把 loading 置 false，否则空态一直转圈。
    state = state.copyWith(entries: list, loading: false);
  }

  /// 保存连接配置时落一张卡片：同类型同地址已存在则更新，否则新增。
  ///
  /// 这样用户反复点「保存」不会堆出一堆重复入口。
  Future<NetworkStorageEntry?> upsertByAddress({
    required NetworkStorageKind kind,
    required Map<String, String> config,
    String? password,
    String? name,
  }) async {
    final address = _addressOf(kind, config);
    if (address.isEmpty) return null;
    NetworkStorageEntry? existing;
    for (final e in state.entries) {
      if (e.kind == kind && _sameAddress(e, config)) {
        existing = e;
        break;
      }
    }
    final resolvedName = (name == null || name.trim().isEmpty)
        ? _defaultName(kind, config)
        : name.trim();
    if (existing != null) {
      final hasNewPass = password != null && password.isNotEmpty;
      if (hasNewPass) await NetworkStorageStore.writePassword(existing.id, password);
      final updated = existing.copyWith(
        name: resolvedName,
        config: config,
        hasSecret: hasNewPass ? true : existing.hasSecret,
        status: NetworkStorageStatus.unknown,
        checkedAtMs: 0,
      );
      await _replace(updated);
      return updated;
    }
    return addEntry(
      kind: kind,
      config: config,
      password: password,
      name: resolvedName,
    );
  }

  /// 新增一张卡片。
  Future<NetworkStorageEntry> addEntry({
    required NetworkStorageKind kind,
    required Map<String, String> config,
    String? password,
    String? name,
  }) async {
    final entry = NetworkStorageEntry(
      id: 'ns_${DateTime.now().microsecondsSinceEpoch}',
      name: (name ?? '').trim(),
      kind: kind,
      config: config,
      hasSecret: password != null && password.isNotEmpty,
    );
    if (password != null && password.isNotEmpty) {
      await NetworkStorageStore.writePassword(entry.id, password);
    }
    final next = <NetworkStorageEntry>[...state.entries, entry];
    await NetworkStorageStore.saveAll(next);
    state = state.copyWith(entries: next);
    AppLog.i('netstorage', '已生成快捷入口卡片 kind=${kind.name} id=${entry.id}');
    return entry;
  }

  /// 改名（空名不允许，调用方已拦）。
  Future<void> rename(String id, String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    var target = _find(id);
    if (target == null) return;
    await _replace(target.copyWith(name: trimmed));
  }

  /// 改地址 / 账号 / 密码（长按卡片或菜单「编辑地址」）。
  Future<void> updateEntry(
    String id, {
    String? name,
    Map<String, String>? config,
    String? password,
  }) async {
    var target = _find(id);
    if (target == null) return;
    var hasSecret = target.hasSecret;
    if (password != null && password.isNotEmpty) {
      await NetworkStorageStore.writePassword(id, password);
      hasSecret = true;
    }
    target = target.copyWith(
      name: (name == null || name.trim().isEmpty) ? target.name : name.trim(),
      config: config ?? target.config,
      hasSecret: hasSecret,
      status: NetworkStorageStatus.unknown,
      checkedAtMs: 0,
    );
    await _replace(target);
  }

  /// 删除卡片（连带删掉 keystore 里的密码）——二次确认由界面层负责。
  Future<void> remove(String id) async {
    final next = <NetworkStorageEntry>[
      for (final e in state.entries)
        if (e.id != id) e,
    ];
    await NetworkStorageStore.saveAll(next);
    await NetworkStorageStore.deletePassword(id);
    state = state.copyWith(entries: next);
    AppLog.i('netstorage', '已删除快捷入口卡片 id=$id');
  }

  /// 点卡片：先把这条配置激活成当前配置，再探测一次，并把结果写回卡片。
  Future<NetworkStorageStatus> connect(String id) async {
    final entry = _find(id);
    if (entry == null) return NetworkStorageStatus.unknown;
    state = state.copyWith(busyId: id);
    NetworkStorageStatus status = NetworkStorageStatus.unknown;
    try {
      await NetworkStorageStore.activate(entry);
      status = await NetworkStorageStore.probe(entry);
    } catch (e) {
      AppLog.w('netstorage', '连接探测异常', detail: '$e');
      status = NetworkStorageStatus.unreachable;
    }
    final updated = entry.copyWith(
      status: status,
      checkedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    await _replace(updated, clearBusy: true);
    AppLog.i('netstorage', '卡片连接结果 status=${status.name} id=$id');
    return status;
  }

  // ── 内部 ──

  NetworkStorageEntry? _find(String id) {
    for (final e in state.entries) {
      if (e.id == id) return e;
    }
    return null;
  }

  Future<void> _replace(NetworkStorageEntry entry, {bool clearBusy = false}) async {
    final next = <NetworkStorageEntry>[
      for (final e in state.entries)
        if (e.id == entry.id) entry else e,
    ];
    await NetworkStorageStore.saveAll(next);
    state = state.copyWith(entries: next, clearBusy: clearBusy);
  }

  static String _addressOf(NetworkStorageKind kind, Map<String, String> cfg) {
    if (kind == NetworkStorageKind.webdav) {
      return (cfg['url'] ?? '').trim().replaceAll(RegExp(r'/+$'), '');
    }
    final host = (cfg['host'] ?? '').trim();
    final share = (cfg['share'] ?? '').trim();
    final sub = (cfg['sub'] ?? '').trim();
    return '$host|$share|$sub';
  }

  static bool _sameAddress(
      NetworkStorageEntry entry, Map<String, String> cfg) {
    return _addressOf(entry.kind, entry.config) == _addressOf(entry.kind, cfg);
  }

  static String _defaultName(
      NetworkStorageKind kind, Map<String, String> cfg) {
    final host = kind == NetworkStorageKind.webdav
        ? (cfg['url'] ?? '').trim()
        : (cfg['host'] ?? '').trim();
    final cleaned = host
        .replaceAll(RegExp(r'^[a-zA-Z]+://'), '')
        .replaceAll(RegExp(r'/+$'), '');
    return cleaned.isEmpty ? kind.label : '${kind.label} $cleaned';
  }
}

/// 网络存储卡片 Provider。
final networkStorageProvider =
    NotifierProvider<NetworkStorageController, NetworkStorageState>(
  NetworkStorageController.new,
);
