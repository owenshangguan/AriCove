// =============================================================================
// 📄 网络存储模型.dart
// =============================================================================
// 所属层级：数据层 / 数据模型
// 职责：WebDAV / SMB / NAS 的「快捷入口卡片」数据模型。
// 关键点：卡片只做一个「入口」，不复制各协议的字段语义——
//   非敏感连接字段统一放在 config（webdav: url/user；smb: host/port/share/sub/user/domain），
//   密码绝不进这里（存系统 keystore，见 核心层/本地存储/密钥存储.dart）。
// =============================================================================

/// 网络存储类型（卡片上展示协议名）。
///
/// 这三种在连接层面只有两类：WebDAV 与 SMB（NAS 就是 SMB 共享，
/// 只是用户习惯叫 NAS，所以单独给一个类型名，连的时候走同一条 SMB 链路）。
enum NetworkStorageKind {
  webdav('WebDAV'),
  smb('SMB'),
  nas('NAS');

  const NetworkStorageKind(this.label);

  /// 协议展示名（技术名词，不做翻译）。
  final String label;

  /// 是否走 SMB 链路（SMB / NAS 同一套）。
  bool get isSmbLike => this != NetworkStorageKind.webdav;

  static NetworkStorageKind parse(Object? raw) {
    final s = (raw ?? '').toString().toLowerCase();
    switch (s) {
      case 'smb':
        return NetworkStorageKind.smb;
      case 'nas':
        return NetworkStorageKind.nas;
      default:
        return NetworkStorageKind.webdav;
    }
  }
}

/// 上次连接结果（卡片上的状态文字 + 小圆点）。
enum NetworkStorageStatus {
  /// 还没连过（刚保存）。
  unknown,

  /// 连上了。
  ok,

  /// 认证失败（账号或密码不对）。
  authFailed,

  /// 网络不可达（地址打错 / 没连 Wi-Fi / 超时）。
  unreachable,

  /// 地址能通，但路径或共享不存在。
  pathMissing;

  /// 界面文案键（调用方套 t() 翻译）。
  String get labelKey {
    switch (this) {
      case NetworkStorageStatus.ok:
        return '上次连接成功';
      case NetworkStorageStatus.authFailed:
        return '认证失败';
      case NetworkStorageStatus.unreachable:
        return '网络不可达';
      case NetworkStorageStatus.pathMissing:
        return '路径不存在';
      case NetworkStorageStatus.unknown:
        return '尚未连接过';
    }
  }

  static NetworkStorageStatus parse(Object? raw) {
    switch ((raw ?? '').toString()) {
      case 'ok':
        return NetworkStorageStatus.ok;
      case 'authFailed':
        return NetworkStorageStatus.authFailed;
      case 'unreachable':
        return NetworkStorageStatus.unreachable;
      case 'pathMissing':
        return NetworkStorageStatus.pathMissing;
      default:
        return NetworkStorageStatus.unknown;
    }
  }
}

/// 一条网络存储快捷入口。
class NetworkStorageEntry {
  const NetworkStorageEntry({
    required this.id,
    required this.name,
    required this.kind,
    required this.config,
    this.status = NetworkStorageStatus.unknown,
    this.checkedAtMs = 0,
    this.hasSecret = false,
  });

  /// 本机唯一 id（卡片与 keystore 条目的对应关系）。
  final String id;

  /// 用户自定义名称（空则回退到协议名）。
  final String name;

  final NetworkStorageKind kind;

  /// 非敏感连接字段（不含密码）。
  final Map<String, String> config;

  final NetworkStorageStatus status;

  /// 上次连接的时间戳（毫秒）。
  final int checkedAtMs;

  /// 是否存过密码（密码本体在 keystore，不在这份 JSON 里）。
  final bool hasSecret;

  String get displayName => name.trim().isEmpty ? kind.label : name.trim();

  /// 卡片主标题下面那行地址（已脱敏：不出现密码，账号只留首尾）。
  String get displayHost {
    if (kind == NetworkStorageKind.webdav) {
      return _stripSlash(config['url'] ?? '');
    }
    final host = config['host'] ?? '';
    final port = config['port'] ?? '445';
    final share = config['share'] ?? '';
    final sub = config['sub'] ?? '';
    final path = [share, sub].where((s) => s.trim().isNotEmpty).join('/');
    if (host.isEmpty) return '';
    return path.isEmpty ? 'smb://$host:$port' : 'smb://$host:$port/$path';
  }

  /// 卡片上的账号（脱敏）。
  String get maskedUser {
    final u = config['user'] ?? '';
    if (u.isEmpty) return '';
    if (u.length <= 2) return '${u[0]}*';
    return '${u[0]}***${u[u.length - 1]}';
  }

  NetworkStorageEntry copyWith({
    String? name,
    Map<String, String>? config,
    NetworkStorageStatus? status,
    int? checkedAtMs,
    bool? hasSecret,
  }) {
    return NetworkStorageEntry(
      id: id,
      name: name ?? this.name,
      kind: kind,
      config: config ?? this.config,
      status: status ?? this.status,
      checkedAtMs: checkedAtMs ?? this.checkedAtMs,
      hasSecret: hasSecret ?? this.hasSecret,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'id': id,
        'name': name,
        'kind': kind.name,
        'config': config,
        'status': status.name,
        'checkedAt': checkedAtMs,
        'secret': hasSecret,
      };

  static NetworkStorageEntry fromJson(Map raw) {
    final cfg = <String, String>{};
    final rawCfg = raw['config'];
    if (rawCfg is Map) {
      rawCfg.forEach((k, v) {
        if (v != null) cfg[k.toString()] = v.toString();
      });
    }
    return NetworkStorageEntry(
      id: raw['id']?.toString() ?? '',
      name: raw['name']?.toString() ?? '',
      kind: NetworkStorageKind.parse(raw['kind']),
      config: cfg,
      status: NetworkStorageStatus.parse(raw['status']),
      checkedAtMs: (raw['checkedAt'] is num)
          ? (raw['checkedAt'] as num).toInt()
          : 0,
      hasSecret: raw['secret'] == true,
    );
  }

  static String _stripSlash(String s) {
    final t = s.trim();
    return t.replaceAll(RegExp(r'/+$'), '');
  }
}
