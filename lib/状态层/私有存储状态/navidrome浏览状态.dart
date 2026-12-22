// 状态层：Navidrome / Subsonic 曲库浏览（v0.18.0）。
//
// 层级：根（歌手列表）→ 歌手（专辑）→ 专辑（歌曲）。用 trail 记住上一级。

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../核心层/工具/应用日志.dart';
import '../../核心层/多语言/多语言服务.dart';
import '../../数据层/取数仓库/navidrome仓库.dart';
import '../../数据层/取数仓库/smb仓库.dart' show PrivateStorageException;

class NavidromeBrowseState {
  const NavidromeBrowseState({
    this.entries = const <NavidromeEntry>[],
    this.trail = const <NavidromeEntry>[],
    this.loading = false,
    this.error,
    this.client,
  });

  final List<NavidromeEntry> entries;

  /// 已进入的目录（空 = 根）。
  final List<NavidromeEntry> trail;

  final bool loading;
  final String? error;
  final NavidromeClient? client;

  NavidromeBrowseState copyWith({
    List<NavidromeEntry>? entries,
    List<NavidromeEntry>? trail,
    bool? loading,
    String? error,
    NavidromeClient? client,
    bool clearError = false,
  }) =>
      NavidromeBrowseState(
        entries: entries ?? this.entries,
        trail: trail ?? this.trail,
        loading: loading ?? this.loading,
        error: clearError ? null : (error ?? this.error),
        client: client ?? this.client,
      );
}

class NavidromeBrowseController extends Notifier<NavidromeBrowseState> {
  @override
  NavidromeBrowseState build() => const NavidromeBrowseState();

  Future<void> openRoot() async {
    final config = await NavidromeConfig.load();
    if (!config.isConfigured) {
      state = state.copyWith(
        loading: false,
        error: t('还没有配置 Navidrome 地址'),
        entries: const <NavidromeEntry>[],
        trail: const <NavidromeEntry>[],
      );
      return;
    }
    final client = NavidromeClient(config);
    state = state.copyWith(
      loading: true,
      client: client,
      trail: const <NavidromeEntry>[],
      clearError: true,
    );
    try {
      final entries = await client.rootEntries();
      state = state.copyWith(entries: entries, loading: false);
    } on PrivateStorageException catch (e) {
      state = state.copyWith(loading: false, error: e.message);
    } catch (e) {
      AppLog.w('navidrome', '曲库根目录加载失败', detail: '$e');
      state = state.copyWith(
          loading: false, error: t('加载失败：{0}').replaceAll('{0}', '$e'));
    }
  }

  Future<void> openEntry(NavidromeEntry dir) async {
    final client = state.client ?? NavidromeClient(await NavidromeConfig.load());
    state = state.copyWith(
      loading: true,
      client: client,
      trail: [...state.trail, dir],
      clearError: true,
    );
    try {
      final entries = await client.children(dir.id);
      state = state.copyWith(entries: entries, loading: false);
    } on PrivateStorageException catch (e) {
      state = state.copyWith(loading: false, error: e.message);
    } catch (e) {
      AppLog.w('navidrome', '目录加载失败', detail: '$e');
      state = state.copyWith(
          loading: false, error: t('加载失败：{0}').replaceAll('{0}', '$e'));
    }
  }

  Future<void> up() async {
    final trail = [...state.trail];
    if (trail.isEmpty) {
      await openRoot();
      return;
    }
    trail.removeLast();
    final client = state.client;
    if (trail.isEmpty) {
      await openRoot();
      return;
    }
    if (client == null) {
      await openRoot();
      return;
    }
    state = state.copyWith(
        loading: true, trail: trail, clearError: true);
    try {
      final entries = await client.children(trail.last.id);
      state = state.copyWith(entries: entries, loading: false);
    } on PrivateStorageException catch (e) {
      state = state.copyWith(loading: false, error: e.message);
    } catch (e) {
      state = state.copyWith(
          loading: false, error: t('加载失败：{0}').replaceAll('{0}', '$e'));
    }
  }
}

final navidromeBrowseProvider =
    NotifierProvider<NavidromeBrowseController, NavidromeBrowseState>(
        NavidromeBrowseController.new);
