// 共用组件：设计令牌（颜色/圆角/间距/图标统一入口）。
//
// 目的：全 App 控件与图标风格一致（用户明确要求"所有控件图标与首页图标保持风格一致"）。
// 规则：页面只能从这里取圆角/间距/图标，不各自写魔数；
//       图标统一用 Material Symbols 的 Rounded 变体（圆润线性，和首页手绘风格协调）。
// 配色：中性低饱和高级底（深炭灰/米白）+ 封面动态取色点缀；
//       草稿图中的绿/橙/紫为分层示意，已按规格全部废弃，不在此出现。

import 'package:flutter/material.dart';

/// 中性底色（明暗两套，规格第九章默认基调）。
class AppColors {
  const AppColors._();

  /// 浅色模式底：米白（略暖，不刺眼）。
  static const lightBackground = Color(0xFFF7F5F2);

  /// 浅色模式卡片底：纯白微暖。
  static const lightSurface = Color(0xFFFFFEFC);

  /// 深色模式底：深炭灰（非纯黑，避免 OLED 残影与死黑）。
  static const darkBackground = Color(0xFF16181A);

  /// 深色模式卡片底：略亮于背景。
  static const darkSurface = Color(0xFF1E2124);

  /// 文字主色（浅色模式）。
  static const lightOnSurface = Color(0xFF1D1F21);

  /// 文字主色（深色模式）。
  static const darkOnSurface = Color(0xFFECEDEE);

  /// 中性强调色兜底（无封面时）：雾蓝灰。
  static const neutralAccent = Color(0xFF6E7F8D);

  /// 收藏 / 喜欢 的语义色（红心用低饱和砖红，不用廉价荧光）。
  static const heartRed = Color(0xFFC25450);

  /// 收藏（书签）语义色：暖金。
  static const bookmarkGold = Color(0xFFB98A3E);
}

/// 圆角与间距（统一节奏，避免每页一套）。
class AppRadii {
  const AppRadii._();

  /// 大卡片（正在播放/歌词卡/快捷方块）。
  static const double card = 22;

  /// 弹窗卡片。
  static const double sheet = 24;

  /// 小控件（按钮/标签）。
  static const double chip = 12;

  /// 封面圆角。
  static const double cover = 16;
}

class AppSpacing {
  const AppSpacing._();

  /// 页面横向边距。
  static const double page = 18;

  /// 卡片间距。
  static const double gap = 12;

  /// 区块间距。
  static const double section = 20;
}

/// 统一图标集（Material Symbols Rounded，线性圆润风格）。
///
/// 命名按语义而非形状，保证"所有页面同一控件同一图标"；
/// 尺寸用 [AppIconSize]，不写裸数字。
class AppIcons {
  const AppIcons._();

  // —— 全族统一 Material Rounded 线性风格（圆头线宽一致），语义强相关、全局不重复。
  // 同一功能在不同入口允许用同一图标（如"随机"），不同功能绝不共用图标。

  // 导航与通用
  static const home = Icons.home_rounded;
  static const library = Icons.library_music_rounded;
  static const discover = Icons.explore_rounded; // 发现（冷门浏览）
  static const settings = Icons.settings_rounded; // 设置 = 齿轮
  static const more = Icons.more_vert_rounded;
  static const back = Icons.arrow_back_ios_new_rounded;
  static const close = Icons.close_rounded;
  static const chevronRight = Icons.chevron_right_rounded;
  static const note = Icons.music_note_rounded;

  // 播放控制
  static const play = Icons.play_arrow_rounded;
  static const pause = Icons.pause_rounded;
  static const previous = Icons.skip_previous_rounded;
  static const next = Icons.skip_next_rounded;
  static const stop = Icons.stop_rounded;
  static const queue = Icons.queue_music_rounded;
  static const volume = Icons.volume_up_rounded;
  static const speed = Icons.speed_rounded;
  static const lyrics = Icons.lyrics_rounded;
  /// 上箭头（桌面端“进歌词页”的点击入口，替代横滑）。
  static const arrowUp = Icons.keyboard_arrow_up_rounded;

  // 播放模式（单一按钮四态循环，四态图标互不重复且语义可辨）
  static const modeSequential = Icons.playlist_play_rounded; // 顺序 = 列表带播放头
  static const modeSingleLoop = Icons.repeat_one_rounded; // 单曲循环 = 1 字循环
  static const modeListLoop = Icons.repeat_rounded; // 列表循环 = 循环箭头
  static const modeShuffle = Icons.shuffle_rounded; // 随机 = 交叉箭头

  // 首页快捷与功能
  static const heart = Icons.favorite_border_rounded; // 我喜欢的 = 心形
  static const heartFilled = Icons.favorite_rounded;
  static const history = Icons.history_rounded; // 最近播放/历史 = 逆时针时钟
  static const shuffle = Icons.shuffle_rounded; // 随机漫游（与播放模式"随机"同功能同图）
  static const folder = Icons.folder_open_rounded; // 本地音乐 = 文件夹/音乐库
  static const search = Icons.search_rounded;
  static const scan = Icons.manage_search_rounded;
  static const add = Icons.add_rounded;
  static const download = Icons.download_rounded; // 下载（仅网络音源出现）
  static const playlist = Icons.list_alt_rounded; // 自建歌单/曲目清单
  static const playlistAdd = Icons.playlist_add_rounded;
  static const bookmark = Icons.bookmark_border_rounded;
  static const bookmarkFilled = Icons.bookmark_rounded;
  static const album = Icons.album_rounded;
  static const artist = Icons.person_rounded;
  static const genre = Icons.category_rounded;
  static const year = Icons.calendar_month_rounded;
  static const stats = Icons.insights_rounded; // 收听统计

  // 时间与提醒（定时停止不用月亮：月亮=夜晚，与"倒计时关闭"语义不符）
  static const alarm = Icons.alarm_rounded; // 音乐闹钟 = 闹钟钟面（带音符由文案表达）
  static const timer = Icons.timer_rounded; // 番茄钟 = 圆形计时盘
  static const pomodoro = Icons.timer_rounded; // 番茄钟（沿用计时盘；占位别名）
  static const recorder = Icons.mic_rounded; // 录音机 = 麦克风
  static const sleep = Icons.hourglass_bottom_rounded; // 定时停止 = 沙漏（倒计时关闭）

  // 设置项
  static const appearance = Icons.palette_rounded;
  static const motion = Icons.auto_awesome_motion_rounded;
  static const equalizer = Icons.graphic_eq_rounded;
  static const effects = Icons.tune_rounded;
  static const source = Icons.cloud_rounded;
  static const font = Icons.text_fields_rounded;
  static const format = Icons.audio_file_rounded;
  static const backup = Icons.archive_rounded;
  static const log = Icons.receipt_long_rounded;
  static const info = Icons.info_rounded;
  static const delete = Icons.delete_outline_rounded; // 删除保持"空心警示"惯例
  static const edit = Icons.edit_rounded;
  static const check = Icons.check_rounded;
  static const refresh = Icons.refresh_rounded;
  static const folderAdd = Icons.create_new_folder_rounded;
  static const image = Icons.image_outlined; // 背景图 = 图片
  static const dragHandle = Icons.drag_handle_rounded;

  /// 播放模式图标映射（播放逻辑循环切换按钮用）。
  static IconData modeIcon(int modeIndex) => switch (modeIndex) {
        0 => modeSequential,
        1 => modeSingleLoop,
        2 => modeListLoop,
        _ => modeShuffle,
      };
}

/// 图标尺寸令牌。
class AppIconSize {
  const AppIconSize._();

  /// 顶栏图标。
  static const double bar = 22;

  /// 卡片内图标。
  static const double card = 20;

  /// 主播控（播放/暂停）。
  static const double primaryControl = 44;

  /// 次播控（上一首/下一首）。
  static const double secondaryControl = 30;

  /// 大封面占位图标。
  static const double coverPlaceholder = 56;
}
