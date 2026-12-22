// 取数仓库层：歌词与索引接口位（CUE / 歌词）。
//
// 规格依据（第十二节第 3、4 条）：
//   - CUE 整轨分轨：预留索引解析与整轨列表结构位（索引功能，非解码格式）；
//   - 歌词同步：预留歌词加载与时间轴结构位（本地/内嵌歌词），同步显示接口位。
//
// 本阶段范围：只定义接口与数据结构（结构见 数据层/数据模型/播放增强模型.dart），
// 不实现文件解析、不读取任何标签、不做歌词渲染。

// import 'package:audiotags/audiotags.dart'; // TODO(下批恢复 audiotags)

// import '../../核心层/工具/应用日志.dart'; // TODO(下批恢复 audiotags)
import '../数据模型/播放增强模型.dart';
import '../数据模型/歌曲模型.dart';

/// CUE 索引服务（CueIndexService）：整轨音频 + .cue 文件 → 分轨列表。
///
/// 实现约定：
/// 1. 只解析索引文本（ANSI/UTF-8 编码需兼容），不解码音频；
/// 2. 解析失败返回 null 或抛异常由调用方提示，禁止静默返回空表让用户以为"没有分轨"；
/// 3. 分轨播放 = 对同一整轨文件按 [CueTrack.start, CueTrack.end) 区间 seek，
///    属播放器状态层职责，不在本服务内。
abstract class CueIndexService {
  /// 解析 .cue 文件并绑定到对应整轨文件；失败返回 null。
  ///
  /// 参数 [cueFilePath] .cue 文件路径；
  /// 参数 [audioFilePath] 整轨音频路径（CUE 内 FILE 字段可能不可靠，以实际选中文件为准）。
  Future<CueSheet?> loadCueSheet({
    required String cueFilePath,
    required String audioFilePath,
  });
}

/// 歌词服务（LyricsService）：为歌曲取得歌词时间轴。
///
/// 优先级约定（实装时按此顺序尝试，全部失败则视为无歌词）：
///   1. 本地同名 .lrc 文件（最可靠，用户可控）；
///   2. 内嵌歌词标签（音频文件内嵌，需元数据读取能力）；
///   3. 无 —— 不联网搜索歌词（App 不内置任何内容源）。
abstract class LyricsService {
  /// 加载指定歌曲的歌词；无歌词返回 null（页面显示"暂无歌词"，不是错误）。
  ///
  /// 参数 [song] 目标歌曲（本地文件用路径找同名 .lrc；在线源由源自身提供则走源）。
  Future<LyricsTimeline?> loadLyricsFor(Song song);

  /// 按播放进度取当前应高亮的行索引；无匹配返回 -1。
  ///
  /// 参数 [timeline] 歌词时间轴；[position] 当前播放位置。
  /// 说明：纯结构计算（二分查找），不涉及播放控制；实装时可下放到 UI 层缓存结果。
  int lineIndexAt(LyricsTimeline timeline, Duration position);
}

// ─────────────────────────────────────────────────────────────────────────────
// 歌词增强与标签编辑（规格十二·补 D6 / D8）：只建接口位，本阶段不实现。
// ─────────────────────────────────────────────────────────────────────────────

/// 在线歌词补全服务（OnlineLyricsFetchService）——规格 D6，**默认关**。
///
/// 红线约束（规格一·联网边界 ②）：
///   · 只允许从**公共开放歌词库**（LRCLIB 类：免费开放、无需密钥）拉取
///     **纯歌词文本**，存本地；**不抓音乐、不下载音频**；
///   · 仅在"本地无歌词 + 用户主动点按"时才发起请求，不做后台静默扫描；
///   · 该能力默认关闭，设置里有独立开关（SettingsKeys.lyricsEnhance）。
abstract class OnlineLyricsFetchService {
  /// 用户开关是否已开启（默认 false；关 = 本服务完全不工作）。
  bool get enabled;

  /// 按曲目信息拉取歌词文本；失败返回 null（UI 提示"未找到"，不算错误）。
  ///
  /// 参数 [title]/[artist]/[album]：来自本地内嵌标签；[duration] 用于精确匹配。
  /// 返回值为纯文本歌词（含时间轴），由调用方解析为 LyricsTimeline。
  Future<String?> fetchLyricsText({
    required String title,
    required String artist,
    String? album,
    Duration? duration,
  });
}

/// 音频标签字段（AudioTagFields）：规格 D8，扫描时由 TagLib 类库读取的内嵌标签。
class AudioTagFields {
  const AudioTagFields({
    this.title,
    this.artist,
    this.album,
    this.genre,
    this.year,
    this.embeddedLyrics,
    this.embeddedCoverPath,
    this.durationMs,
    this.bitrateKbps,
  });

  /// 标题 / 歌手 / 专辑 / 流派 / 年份（均可能缺失——缺失时曲库显示文件名兜底）。
  final String? title;
  final String? artist;
  final String? album;
  final String? genre;
  final int? year;

  /// 内嵌歌词文本（原始 LRC/纯文本；解析交歌词模块）。
  final String? embeddedLyrics;

  /// 内嵌封面提取后的临时文件路径（null = 无内嵌封面）。
  final String? embeddedCoverPath;

  /// 时长（毫秒）/ 码率（kbps）。
  final int? durationMs;
  final int? bitrateKbps;

  /// 标签是否完整（用于提示用户"哪些歌建议补标签"）。
  bool get isComplete =>
      title != null &&
      title!.isNotEmpty &&
      artist != null &&
      artist!.isNotEmpty &&
      album != null &&
      album!.isNotEmpty;
}

/// 标签编辑服务（TagEditService）——规格 D8，**本地编辑并写回文件**。
///
/// 约束：
///   · 读取用 TagLib 类库（宽松协议，引入前核对 LICENSE 并登记）；
///   · 写回只改**用户本机文件**的标签帧，不上传、不改动音频数据本身；
///   · 写回前必须提示用户"将修改原文件"，失败时不留半截状态。
// TODO(下批恢复 audiotags)：本地标签编辑服务已实装（先读后写保留封面），
// 恢复依赖并取消下段注释即生效。
/*
/// 本地标签编辑服务（模块9 实装；audiotags MIT，Rust 原生实现）。
///
/// 写回策略：先读文件现有 Tag（保留封面等未编辑字段），只覆盖用户改过的
/// 字段，再整体写回——避免"编辑标题把封面抹掉"。
class LocalTagEditService implements TagEditService {
  const LocalTagEditService();

  @override
  Future<AudioTagFields?> readTags(String filePath) async {
    try {
      final tag = await AudioTags.read(filePath);
      if (tag == null) return null;
      return AudioTagFields(
        title: tag.title,
        artist: tag.trackArtist,
        album: tag.album,
        genre: tag.genre,
        year: tag.year,
        embeddedLyrics: tag.lyrics,
        durationMs: tag.duration != null ? tag.duration! * 1000 : null,
      );
    } catch (_) {
      return null; // 原生库不可用/无标签：交 UI 展示"无法读取"
    }
  }

  @override
  Future<bool> writeTags(String filePath, AudioTagFields fields) async {
    try {
      final existing = await AudioTags.read(filePath);
      final tag = Tag(
        title: fields.title ?? existing?.title,
        trackArtist: fields.artist ?? existing?.trackArtist,
        album: fields.album ?? existing?.album,
        genre: fields.genre ?? existing?.genre,
        year: fields.year ?? existing?.year,
        lyrics: fields.embeddedLyrics ?? existing?.lyrics,
        pictures: existing?.pictures ?? const [],
      );
      await AudioTags.write(filePath, tag);
      return true;
    } catch (e) {
      AppLog.w('tags', '标签写回失败', detail: '$filePath: $e');
      return false;
    }
  }
}

*/

abstract class TagEditService {
  /// 读取文件内嵌标签；读取失败返回 null（不抛出，交 UI 展示"无法读取"）。
  Future<AudioTagFields?> readTags(String filePath);

  /// 把用户编辑后的标签写回文件；成功返回 true。
  Future<bool> writeTags(String filePath, AudioTagFields fields);
}
