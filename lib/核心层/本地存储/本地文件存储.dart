// 本地存储：键值文件存储（KeyValueFileStore）。
//
// 用途：设置项、队列快照、逐歌进度记忆等结构化小数据的本地持久化。
// 实现方式：单个 JSON 文件（应用文档目录），整读整写；适合键值规模
// （几十个键、每个值几 KB），不引入数据库开销。
// 大数据（曲库表、历史表）后续仍走 sqflite（见 数据库助手.dart）。
//
// 纪律：只被取数仓库层调用；页面层与状态层禁止直接访问。
// 异常策略：读失败（文件不存在/损坏）→ 返回空表并记日志，不抛出（首次启动无文件是常态）；
//           写失败 → 抛出（写失败必须让上层知道，禁止静默丢数据）。

import 'dart:convert';
import 'dart:io';

import '../工具/应用日志.dart';

/// 键值文件存储。
class KeyValueFileStore {
  KeyValueFileStore({required this.filePath});

  /// 存储文件绝对路径（由取数仓库层注入；测试可注入临时目录）。
  final String filePath;

  /// 内存缓存（首次读取后加载；写操作先改缓存再落盘）。
  Map<String, Object?>? _cache;

  /// 首次加载的去重 Future（并发教训：_loadAll 是异步的，20 路并发写会各自
  /// 读盘并各自 new 一份空表，互相覆盖缓存。所有调用方必须共享同一份加载）。
  Future<Map<String, Object?>>? _loading;

  /// 落盘串行队列（真机日志教训：并发 _flush 会同时写/改名同一个 .tmp，
  /// 第二个 rename 找不到 tmp 抛 PathNotFoundException）。所有落盘排队执行。
  Future<void> _flushQueue = Future<void>.value();

  /// 读取全部键值（内部缓存优先；未加载时读盘一次，并发共享同一加载）。
  Future<Map<String, Object?>> _loadAll() {
    final cached = _cache;
    if (cached != null) return Future<Map<String, Object?>>.value(cached);
    return _loading ??= _loadFromDisk();
  }

  Future<Map<String, Object?>> _loadFromDisk() async {
    try {
      final file = File(filePath);
      if (!await file.exists()) {
        _cache = <String, Object?>{};
        return _cache!;
      }
      final text = await file.readAsString();
      final decoded = jsonDecode(text);
      _cache = decoded is Map<String, Object?>
          ? decoded
          : <String, Object?>{};
    } catch (e, s) {
      // 文件损坏：不阻塞启动，记日志并从空表开始（用户设置回到默认）。
      AppLog.e('store', '设置文件读取失败，回退默认值', detail: '$e\n$s');
      _cache = <String, Object?>{};
    }
    _loading = null;
    return _cache!;
  }

  /// 读取字符串值；无值返回 null。
  Future<String?> readString(String key) async {
    final all = await _loadAll();
    final v = all[key];
    return v is String ? v : null;
  }

  /// 写入字符串值（JSON 序列化由调用方完成或直接存原文）。
  Future<void> writeString(String key, String value) async {
    final all = await _loadAll();
    all[key] = value;
    await _flush(all);
  }

  /// 写入结构化值（自动 JSON 序列化）。
  Future<void> writeJson(String key, Object? value) async {
    final all = await _loadAll();
    all[key] = value;
    await _flush(all);
  }

  /// 读取结构化值；无值返回 null。
  Future<Object?> readJson(String key) async {
    final all = await _loadAll();
    return all[key];
  }

  /// 落盘（先写临时文件再改名，避免写一半崩溃导致文件损坏）。
  ///
  /// 竞态防护：排队串行执行；改名失败（tmp 意外丢失）时重写一次再改名。
  Future<void> _flush(Map<String, Object?> all) async {
    final snapshot = Map<String, Object?>.of(all);
    _flushQueue = _flushQueue.then((_) => _flushNow(snapshot));
    return _flushQueue;
  }

  Future<void> _flushNow(Map<String, Object?> snapshot) async {
    final file = File(filePath);
    await file.parent.create(recursive: true);
    final tmp = File('$filePath.tmp');
    await tmp.writeAsString(jsonEncode(snapshot));
    try {
      await tmp.rename(filePath);
    } on FileSystemException {
      // tmp 被并发/外部清掉：重写一次再改名；仍失败才向上抛。
      await tmp.writeAsString(jsonEncode(snapshot));
      await tmp.rename(filePath);
    }
  }
}
