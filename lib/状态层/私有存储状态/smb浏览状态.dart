// 状态层：SMB / NAS 目录浏览（v0.18.0）。
//
// 链路：私有存储页保存配置 → 「浏览共享目录」→ 列目录 → 下钻 → 点歌播放。
// 播放地址由本地串流桥给（见 smb流桥.dart），不把整个文件先下到手机。

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../核心层/工具/应用日志.dart';
import '../../数据层/取数仓库/smb仓库.dart';
import '../../核心层/多语言/多语言服务.dart';

class SmbBrowseState {
  const SmbBrowseState({
    this.path = '/',
    this.entries = const <SmbEntry>[],
    this.loading = false,
    this.error,
    this.client,
  });

  /// 共享内相对路径（以 / 开头；根 = '/'）。
  final String path;
  final List<SmbEntry> entries;
  final bool loading;
  final String? error;
  final SmbClient? client;

  SmbBrowseState copyWith({
    String? path,
    List<SmbEntry>? entries,
    bool? loading,
    String? error,
    SmbClient? client,
    bool clearError = false,
  }) =>
      SmbBrowseState(
        path: path ?? this.path,
        entries: entries ?? this.entries,
        loading: loading ?? this.loading,
        error: clearError ? null : (error ?? this.error),
        client: client ?? this.client,
      );
}

class SmbBrowseController extends Notifier<SmbBrowseState> {
  @override
  SmbBrowseState build() => const SmbBrowseState();

  Future<void> open(String path) async {
    final config = await SmbConfig.load();
    if (!config.isConfigured) {
      state = state.copyWith(loading: false, error: t('还没有配置 SMB 连接'));
      return;
    }
    final client = SmbClient(config);
    state = state.copyWith(
      loading: true,
      path: path,
      client: client,
      clearError: true,
    );
    try {
      final entries = await client.list(path);
      state = state.copyWith(entries: entries, loading: false);
    } on PrivateStorageException catch (e) {
      state = state.copyWith(loading: false, error: e.message);
    } catch (e) {
      AppLog.w('smb', '列目录异常', detail: '$e');
      state = state.copyWith(
          loading: false, error: t('列目录失败：{0}').replaceAll('{0}', '$e'));
    }
  }

  Future<void> up() async {
    final parts = state.path.split('/').where((s) => s.isNotEmpty).toList();
    if (parts.isEmpty) {
      await open('/');
      return;
    }
    parts.removeLast();
    await open(parts.isEmpty ? '/' : '/${parts.join('/')}/');
  }
}

final smbBrowseProvider =
    NotifierProvider<SmbBrowseController, SmbBrowseState>(
        SmbBrowseController.new);
