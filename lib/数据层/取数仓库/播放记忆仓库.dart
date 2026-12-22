// 数据层/取数仓库：播放记忆仓库（v0.13.0，本地 SQLite，不上传）。
//
// 职责（专项指令第六节"全局播放记忆与习惯"）：
//   · 即时落盘：上次曲目（songId）、毫秒进度、当前队列顺序与下标、
//     播放模式、音量、最近播放历史；
//   · 启动恢复：读回快照，供"点播放键续播上次 / 继续收听"使用；
//   · 失效优雅回退：曲目被删/离线 → 状态层清掉失效记录，重新起播，不崩不卡。
//
// 为什么用 SQLite：sqflite 已在依赖里（MIT）；播放记忆要求"即时落盘、
// 结构化查询（最近 N 首）"，一张 KV 表 + 一个历史表最直接。
// 测试环境没有平台通道：所有方法吞异常降级（记忆变成内存态），不影响播放。

import 'dart:async';
import 'dart:convert' show jsonDecode, jsonEncode;

import 'package:sqflite/sqflite.dart';

import '../../核心层/工具/应用日志.dart';

/// 播放记忆快照（PlaybackMemorySnapshot）。
class PlaybackMemorySnapshot {
  const PlaybackMemorySnapshot({
    this.songId,
    this.positionMs = 0,
    this.queueSongIds = const <String>[],
    this.queueIndex = 0,
    this.playModeIndex = 0,
    this.volume = 1.0,
    this.updatedAt,
  });

  final String? songId;
  final int positionMs;
  final List<String> queueSongIds;
  final int queueIndex;
  final int playModeIndex;
  final double volume;
  final DateTime? updatedAt;

  bool get isEmpty => songId == null || songId!.isEmpty;

  Map<String, Object?> toJson() => <String, Object?>{
        'songId': songId,
        'positionMs': positionMs,
        'queue': queueSongIds,
        'queueIndex': queueIndex,
        'playModeIndex': playModeIndex,
        'volume': volume,
      };

  static PlaybackMemorySnapshot fromJson(Object? raw) {
    if (raw is! Map) return const PlaybackMemorySnapshot();
    final queue = <String>[
      if (raw['queue'] is List)
        for (final id in (raw['queue'] as List))
          if (id is String) id,
    ];
    return PlaybackMemorySnapshot(
      songId: raw['songId']?.toString(),
      positionMs: (raw['positionMs'] as num?)?.toInt() ?? 0,
      queueSongIds: queue,
      queueIndex: (raw['queueIndex'] as num?)?.toInt() ?? 0,
      playModeIndex: (raw['playModeIndex'] as num?)?.toInt() ?? 0,
      volume: (raw['volume'] as num?)?.toDouble() ?? 1.0,
    );
  }
}

/// 播放记忆仓库（播放记忆仓库）。
class PlaybackMemoryStore {
  PlaybackMemoryStore._();

  static final PlaybackMemoryStore instance = PlaybackMemoryStore._();

  static const _dbName = 'aricove_player.db';
  static const _tableMemory = 'playback_memory';
  static const _tableHistory = 'playback_history';
  static const _keySnapshot = 'snapshot';

  Database? _db;
  bool _broken = false;

  bool get usable => !_broken;

  /// 打开/升级库（幂等；失败置 _broken，之后所有调用降级为空操作）。
  Future<Database?> _open() async {
    if (_broken) return null;
    final db = _db;
    if (db != null) return db;
    try {
      _db = await openDatabase(
        _dbName,
        version: 1,
        onCreate: (db, version) async {
          await db.execute('CREATE TABLE $_tableMemory ('
              'k TEXT PRIMARY KEY, v TEXT NOT NULL, updated_at INTEGER)');
          await db.execute('CREATE TABLE $_tableHistory ('
              'song_id TEXT NOT NULL, played_at INTEGER NOT NULL)');
          await db.execute(
              'CREATE INDEX idx_history_at ON $_tableHistory (played_at DESC)');
        },
      );
      return _db;
    } catch (e) {
      // 测试环境/平台通道不可用：降级（记忆仅内存），绝不影响播放主流程。
      AppLog.w('memory', '播放记忆库不可用（降级为仅内存）', detail: '$e');
      _broken = true;
      return null;
    }
  }

  /// 保存快照（即时落盘；暂停/切歌/5 秒定期都会调）。
  Future<void> saveSnapshot(PlaybackMemorySnapshot snapshot) async {
    final db = await _open();
    if (db == null) return;
    try {
      await db.insert(
        _tableMemory,
        {
          'k': _keySnapshot,
          'v': jsonEncode(snapshot.toJson()),
          'updated_at': DateTime.now().millisecondsSinceEpoch,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    } catch (e) {
      AppLog.w('memory', '播放快照写入失败（不影响播放）', detail: '$e');
    }
  }

  /// 读取快照（无记录/库不可用返回空快照）。
  Future<PlaybackMemorySnapshot> loadSnapshot() async {
    final db = await _open();
    if (db == null) return const PlaybackMemorySnapshot();
    try {
      final rows = await db.query(
        _tableMemory,
        where: 'k = ?',
        whereArgs: [_keySnapshot],
        limit: 1,
      );
      if (rows.isEmpty) return const PlaybackMemorySnapshot();
      final raw = rows.first['v'];
      if (raw is String) {
        return PlaybackMemorySnapshot.fromJson(jsonDecode(raw));
      }
      return PlaybackMemorySnapshot.fromJson(raw);
    } catch (e) {
      AppLog.w('memory', '播放快照读取失败（视为无记忆）', detail: '$e');
      return const PlaybackMemorySnapshot();
    }
  }

  /// 记录一次播放（最近播放历史；新的在前，保留最近 N=100 条）。
  Future<void> recordPlayed(String songId) async {
    final db = await _open();
    if (db == null) return;
    try {
      await db.insert(_tableHistory, {
        'song_id': songId,
        'played_at': DateTime.now().millisecondsSinceEpoch,
      });
      // 淘汰超出 100 条的旧行。
      await db.execute('DELETE FROM $_tableHistory WHERE rowid NOT IN '
          '(SELECT rowid FROM $_tableHistory ORDER BY played_at DESC LIMIT 100)');
    } catch (e) {
      AppLog.w('memory', '播放历史写入失败（不影响播放）', detail: '$e');
    }
  }

  /// 最近播放的曲目 ID（新的在前）。
  Future<List<String>> recentSongIds({int limit = 100}) async {
    final db = await _open();
    if (db == null) return const <String>[];
    try {
      final rows = await db.query(
        _tableHistory,
        columns: ['song_id'],
        orderBy: 'played_at DESC',
        limit: limit,
      );
      final ids = <String>[];
      for (final row in rows) {
        final id = row['song_id']?.toString();
        if (id != null && !ids.contains(id)) ids.add(id);
      }
      return ids;
    } catch (e) {
      AppLog.w('memory', '播放历史读取失败（视为空）', detail: '$e');
      return const <String>[];
    }
  }

  /// 清失效记录（上次曲目已被删除/离线时调用；优雅回退，不崩）。
  Future<void> clearSnapshot() async {
    final db = await _open();
    if (db == null) return;
    try {
      await db.delete(_tableMemory, where: 'k = ?', whereArgs: [_keySnapshot]);
    } catch (e) {
      AppLog.w('memory', '失效快照清理失败', detail: '$e');
    }
  }
}
