// 本地存储：sqflite 数据库助手。
// 取数仓库层之下：只被取数仓库调用，页面层与状态层禁止直接访问。
// 本阶段只定库名、版本、建表清单与打开入口；CRUD 后续阶段实现。

import 'package:sqflite/sqflite.dart' as sqflite;

import '../常量/应用常量.dart';

/// 数据库助手（DatabaseHelper）：全局唯一数据库连接入口。
class DatabaseHelper {
  DatabaseHelper._();
  static final DatabaseHelper instance = DatabaseHelper._();

  sqflite.Database? _db;

  /// 打开（或创建）本地数据库；幂等，重复调用返回同一连接。
  Future<sqflite.Database> openDatabase() async {
    final existing = _db;
    if (existing != null && existing.isOpen) return existing;

    final dir = await sqflite.getDatabasesPath();
    final path = '$dir/${DbSchema.dbName}';

    _db = await sqflite.openDatabase(
      path,
      version: DbSchema.dbVersion,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    );
    return _db!;
  }

  Future<void> closeDatabase() async {
    final existing = _db;
    if (existing != null && existing.isOpen) {
      await existing.close();
      _db = null;
    }
  }

  // 建表清单：结构先定（设置表/收藏表/历史表/歌曲表/音源表），
  // CRUD 由取数仓库层封装后实现。
  Future<void> _onCreate(sqflite.Database db, int version) async {
    // 设置表：键-值存储（key TEXT PRIMARY KEY, value TEXT）
    // 收藏表：歌曲ID、来源标记、收藏时间
    // 历史表：歌曲ID、来源标记、播放时间
    // 歌曲表：本地歌曲元数据（第二阶段扫描打通时启用）
    // 音源表：用户导入音源配置（名称、地址、启用状态、排序）
    // TODO(第二/四阶段)：逐表补齐具体建表 SQL。
  }

  Future<void> _onUpgrade(sqflite.Database db, int oldVersion, int newVersion) async {
    // TODO(后续版本升级时实现迁移逻辑)。
  }
}
