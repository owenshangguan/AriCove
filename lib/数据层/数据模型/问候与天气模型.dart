// 数据层/数据模型：人文关怀——时间问候、天气入口、表情轮换（规格十二·补 A）。
import '../../核心层/多语言/多语言服务.dart';
//
// 本文件只定义**数据结构与文案表**：
//   - 时间段划分与问候语；
//   - 天气数据模型 + 两种获取路径（定位 / 手动填城市）；
//   - 手绘 SVG 表情插槽（不用 Emoji、不用黄色表情）。
//
// 不实现：定位权限申请、网络取天气、动画、UI。

/// 时间段（TimeSlot）：用于选择问候语与表情轮换。
///
/// 划分说明（规格十二·补 A1 固定划分，本地时间，按小时）：
///   清晨 6:00–8:00、早上 8:00–10:00、中午 10:00–14:00、下午 14:00–17:00、
///   傍晚 17:00–20:00、晚上 20:00–24:00、夜深了 24:00–6:00。
enum TimeSlot {
  /// 清晨（06:00–07:59）
  earlyMorning(label: '清晨', startHour: 6, endHour: 8),

  /// 早上（08:00–09:59）
  morning(label: '早上', startHour: 8, endHour: 10),

  /// 中午（10:00–13:59）
  noon(label: '中午', startHour: 10, endHour: 14),

  /// 下午（14:00–16:59）
  afternoon(label: '下午', startHour: 14, endHour: 17),

  /// 傍晚（17:00–19:59）
  evening(label: '傍晚', startHour: 17, endHour: 20),

  /// 晚上（20:00–23:59）
  night(label: '晚上', startHour: 20, endHour: 24),

  /// 夜深了（00:00–05:59）
  lateNight(label: '夜深了', startHour: 0, endHour: 6);

  const TimeSlot({
    required this.label,
    required this.startHour,
    required this.endHour,
  });

  /// 显示名称（UI 直接展示）。
  final String label;

  /// 起始小时（含）。
  final int startHour;

  /// 结束小时（不含）。跨零点时 [endHour] < [startHour]（如夜深 23→5）。
  final int endHour;

  /// 判断某小时是否属于本时段（自动处理跨零点）。
  ///
  /// 参数 [hour]：0–23 的本地小时；越界返回 false（调用方应先用 now.hour）。
  bool containsHour(int hour) {
    if (hour < 0 || hour > 23) return false;
    if (startHour < endHour) {
      return hour >= startHour && hour < endHour;
    }
    // 跨零点/末端区间：如夜深 0–5
    return hour >= startHour || hour < endHour;
  }

  /// 按时钟小时解析时段。
  ///
  /// 用途：首页问候组件每次构建/每次亮屏时调用，不需要计时器。
  static TimeSlot fromHour(int hour) {
    for (final slot in TimeSlot.values) {
      if (slot.containsHour(hour)) return slot;
    }
    // 兜底：数据表覆盖全天 0–23，理论上不会走到这里；返回"夜深"最安全。
    return TimeSlot.lateNight;
  }
}

/// 问候文案表（GreetingTexts）。
///
/// 全部为**占位文案**，UI 适配阶段可整体替换，不影响任何逻辑。
class GreetingTexts {
  const GreetingTexts._();

  /// 各时段的基础问候语（可多条，展示时按日期轮换，避免每天一模一样）。
  static final Map<TimeSlot, List<String>> bySlot = <TimeSlot, List<String>>{
    // 每条时段的第一句是用户指定的固定文案，其余为同语气的轮换补充
    // （展示时按"年内第几天 + 时段序号"取，换天才换，刷新页面不会跳）。
    TimeSlot.earlyMorning: [
      t('早呀，你像日出一样耀眼'),
      t('天刚亮，窗帘缝里都是光'),
      t('清晨的风很轻，先醒一醒'),
      t('这么早起，今天一定顺利'),
    ],
    TimeSlot.morning: [
      t('早上好，睡醒了吗'),
      t('早上好，先喝口水再出发'),
      t('新的一天，慢慢来也来得及'),
      t('早，今天想听点什么'),
    ],
    TimeSlot.noon: [
      t('中午好，希望你今天收获满满'),
      t('中午好，记得吃口热乎的'),
      t('忙到这儿，歇十分钟吧'),
      t('中午的光很好，别晒太久'),
    ],
    TimeSlot.afternoon: [
      t('下午好，放点音乐提提神吧'),
      t('下午好，困了就眯一会儿'),
      t('这个点最容易犯困，来首带劲的'),
      t('下午过半，撑住，快收工了'),
    ],
    TimeSlot.evening: [
      t('傍晚了，你真好看'),
      t('傍晚了，天边在烧云'),
      t('下班路上，风是软的'),
      t('天色暗下来，开一盏灯'),
    ],
    TimeSlot.night: [
      t('晚上好，这一刻我在你的眼睛里'),
      t('晚上好，今天辛苦了'),
      t('夜里适合听点安静的'),
      t('晚上好，把音量调小一点点'),
    ],
    TimeSlot.lateNight: [
      t('夜深了，早点睡吧'),
      t('这么晚还在听歌呀'),
      t('夜深了，别熬太久'),
      t('世界安静下来，只剩这首歌'),
    ],
  };

  /// 按星期微调的问候语（规格 A1"随星期微调"；**结构位**）。
  /// 键 = DateTime.weekday（1=周一…7=周日）；值为该星期追加/替换的候选语。
  /// 空 Map = 未配置；实装阶段由设计文案表填充，展示逻辑按"命中即优先"。
  static const Map<int, List<String>> weekdayVariants = <int, List<String>>{};

  /// 按节假日微调的问候语（**结构位**）。
  /// 键 = 节日标识（如 'new_year'，具体日历表由功能阶段引入，
  /// 本阶段不引入任何节假日库/联网日历）；值为候选语。
  static const Map<String, List<String>> holidayVariants =
      <String, List<String>>{};

  /// 带天气时的拼接模板：{greeting} 会被替换为时段问候，{weather} 为天气短句。
  /// 例："早上好 · 晴 22°C"
  /// 天气在前、问候在后（v0.9.7 用户要求："问候语写在天气后面"）。
  static const weatherTemplate = '{weather} · {greeting}';

  /// 天气短句表（按天气状况生成）。
  static final Map<WeatherCondition, String> weatherWords =
      <WeatherCondition, String>{
    WeatherCondition.clear: t('晴'),
    WeatherCondition.cloudy: t('多云'),
    WeatherCondition.overcast: t('阴'),
    WeatherCondition.rain: t('有雨'),
    WeatherCondition.snow: t('有雪'),
    WeatherCondition.fog: t('有雾'),
    WeatherCondition.wind: t('风大'),
    WeatherCondition.unknown: t('天气未知'),
  };
}

/// 天气状况（WeatherCondition）：只保留拼问候语所需的粗分类。
enum WeatherCondition { clear, cloudy, overcast, rain, snow, fog, wind, unknown }

/// 天气数据来源（WeatherSource）。
enum WeatherSource {
  /// 用户允许定位后自动获取。
  deviceLocation,

  /// 用户手动填写城市。
  manualCity,

  /// 尚未获取（显示云朵占位）。
  none,
}

/// 用户对天气入口的授权选择（WeatherConsent）。
///
/// 关键约束（规格要求）：**不主动申请定位权限**。
/// 只有用户在弹窗里明确选择"允许定位"才发起系统权限请求；
/// 选择"手动填城市"则不触碰定位；两者都不选则保持云朵占位。
enum WeatherConsent {
  /// 还没问过（首次显示云朵，点击才问）。
  notAsked,

  /// 用户选择用定位自动取天气（此时才请求系统定位权限）。
  useLocation,

  /// 用户选择手动填城市（不请求任何权限）。
  manualCity,

  /// 用户拒绝/关闭（保持云朵占位，不再主动打扰）。
  declined,
}

/// 天气自动更新周期（WeatherRefreshInterval）。
///
/// 用户反馈（2026-12-18）："授权了天气之后好像没自动更新，之前设过每小时一次"。
/// 旧版本只有手动刷新按钮、没有任何定时逻辑；这里把周期做成可存盘的设置项，
/// 由问候状态层按"上次更新时间 + 周期"判断是否补拉。
enum WeatherRefreshInterval {
  /// 关闭自动更新（只能手动刷新）。
  off,

  /// 每 30 分钟。
  min30,

  /// 每小时（默认，与用户记忆里的那一档一致）。
  hour1,

  /// 每 3 小时。
  hour3,
}

/// 周期对应的时长（off 返回 1 小时，仅用于展示"多久算过期"）。
Duration weatherRefreshDuration(WeatherRefreshInterval v) => switch (v) {
      WeatherRefreshInterval.off => const Duration(hours: 1),
      WeatherRefreshInterval.min30 => const Duration(minutes: 30),
      WeatherRefreshInterval.hour1 => const Duration(hours: 1),
      WeatherRefreshInterval.hour3 => const Duration(hours: 3),
    };

/// 周期的展示名。
String weatherRefreshIntervalLabel(WeatherRefreshInterval v) => switch (v) {
      WeatherRefreshInterval.off => t('不自动更新'),
      WeatherRefreshInterval.min30 => t('每 30 分钟'),
      WeatherRefreshInterval.hour1 => t('每小时'),
      WeatherRefreshInterval.hour3 => t('每 3 小时'),
    };

/// 是否需要自动拉一次天气（纯函数，便于单测；不碰网络、不碰时钟）。
///
/// 规则：
///   · 周期为 off → 永不定时拉（手动刷新仍然可用）；
///   · 从未取过（cached == null）→ 需要拉；
///   · 距上次更新已超过周期 → 需要拉。
bool shouldAutoRefreshWeather({
  required WeatherSnapshot? cached,
  required WeatherRefreshInterval interval,
  required DateTime now,
}) {
  if (interval == WeatherRefreshInterval.off) return false;
  if (cached == null) return true;
  return now.difference(cached.fetchedAt) >= weatherRefreshDuration(interval);
}

/// 一次天气快照（WeatherSnapshot）。
///
/// 说明：天气是"可选装饰"，获取失败**不得影响首页可用性**，
/// 失败时回落到 [WeatherCondition.unknown] 并保留上次数据（见缓存策略）。
class WeatherSnapshot {
  const WeatherSnapshot({
    required this.condition,
    required this.temperatureC,
    required this.source,
    required this.fetchedAt,
    this.cityName,
    this.isStale = false,
  });

  /// 天气状况（粗分类，用于拼问候语）。
  final WeatherCondition condition;

  /// 温度（摄氏度，整数；UI 显示用）。
  final double temperatureC;

  /// 数据来源（定位 / 手动城市）。
  final WeatherSource source;

  /// 获取时间（用于判断缓存是否过期、UI 显示"几分钟前"）。
  final DateTime fetchedAt;

  /// 城市名（手动填写或反查得到；未知为 null）。
  final String? cityName;

  /// 是否为过期缓存（离线/请求失败时展示旧数据并标注，避免首页空白）。
  final bool isStale;

  /// 生成拼问候语用的天气短句，如 "晴 22°C"。
  String get shortText {
    final word = GreetingTexts.weatherWords[condition] ?? t('天气未知');
    return '$word ${temperatureC.round()}°C';
  }

  /// 缓存是否仍有效（规格 A2：初次打开刷新一次，之后**每 1 小时**自动刷新）。
  ///
  /// 参数 [now]：当前时间（测试可注入固定时间，避免依赖真实时钟）。
  /// 参数 [maxAge]：有效期，默认 1 小时（与自动刷新周期一致）；
  /// 调大减少请求，调小更实时。
  bool isFresh({DateTime? now, Duration maxAge = const Duration(hours: 1)}) {
    final current = now ?? DateTime.now();
    return current.difference(fetchedAt) <= maxAge;
  }
}

/// 天气问候语表（v0.12 批次）：联网拿到天气后，与时段基础问候语一起进轮播池。
///
/// 只在"天气可用"（有快照、非过期、状况已知）时加入——
/// 离线时只用时段基础问候语，不会出现"离线却引用天气"的突兀句子。
final Map<WeatherCondition, List<String>> weatherGreetings =
    <WeatherCondition, List<String>>{
  WeatherCondition.clear: [
    t('今天天很晴，心情也跟着亮了'),
    t('阳光这么好，来首明快的吧'),
    t('晴天适合把喜欢的歌放大声一点'),
  ],
  WeatherCondition.cloudy: [
    t('多云的天，适合慢歌和发呆'),
    t('云层软软的，今天也别着急'),
  ],
  WeatherCondition.overcast: [
    t('天阴阴的，音乐来补点亮'),
    t('阴天听什么都有氛围感'),
  ],
  WeatherCondition.rain: [
    t('外面在下雨，雨声和白噪很配'),
    t('雨天和慢歌最搭了'),
    t('雨点打在窗上，歌放给你听'),
  ],
  WeatherCondition.snow: [
    t('下雪了，天地都安静下来'),
    t('雪天里一首暖歌刚刚好'),
  ],
  WeatherCondition.fog: [
    t('雾蒙蒙的，歌单陪你慢慢走'),
    t('雾里听歌，世界只剩你和旋律'),
  ],
  WeatherCondition.wind: [
    t('风呼呼的，来首带劲的压压场'),
    t('风大的天，耳机戴稳一点'),
  ],
  WeatherCondition.unknown: [],
};

/// 首页问候语（v0.12 批次恢复）。
///
/// 规则（用户第十二批原话）：
///   · 首页天气状态下面放问候语（不再放出行建议；出行建议只在设置页）；
///   · 联网拿到天气时，把 [weatherGreetings] 里对应状况的句子加进轮播池；
///   · 没联网（无天气/过期/状况未知）只用时段基础问候语。
///
/// 轮播是**确定性**的：按"年内第几天的 6 小时段"取，6 小时换一句，
/// 刷新页面不会跳变，一天最多换 4 次——比"每次打开都随机"更有陪伴感。
String greetingOf(DateTime now, WeatherSnapshot? weather) {
  final base = GreetingTexts.bySlot[TimeSlot.fromHour(now.hour)] ??
      <String>[t('你好呀')];
  final pool = <String>[...base];
  final weatherUsable = weather != null &&
      !weather.isStale &&
      weather.condition != WeatherCondition.unknown;
  if (weatherUsable) {
    pool.addAll(weatherGreetings[weather.condition] ?? const <String>[]);
  }
  final dayOfYear = now.difference(DateTime(now.year, 1, 1)).inDays;
  final index = (dayOfYear * 4 + now.hour ~/ 6) % pool.length;
  return pool[index];
}

/// 出行建议（v0.11.0）：天气页与首页只留"天气 + 出行建议"，不再显示问候语。
///
/// 为什么按"条件 + 温度"两句拼：用户要的是一句能照着做的话，
/// 不是一堆指标。温度只做冷/热两个额外提醒，避免变成啰嗦的清单。
String travelAdviceOf(WeatherSnapshot? weather) {  if (weather == null) {
    return t('取了天气后，这里会写今天出门要注意什么');
  }
  final tips = <String>[];
  switch (weather.condition) {
    case WeatherCondition.clear:
      tips.add(weather.temperatureC >= 28
          ? t('日晒有点强，防晒和水都别忘了')
          : t('天气晴，适合出门走走'));
    case WeatherCondition.cloudy:
      tips.add(t('多云，体感舒服，适合出门'));
    case WeatherCondition.overcast:
      tips.add(t('天阴着，光线偏暗，出门带件薄外套'));
    case WeatherCondition.rain:
      tips.add(t('有雨，带伞，路滑慢一点'));
    case WeatherCondition.snow:
      tips.add(t('有雪，注意防滑，穿保暖的鞋'));
    case WeatherCondition.fog:
      tips.add(t('有雾，能见度低，骑车开车都慢些'));
    case WeatherCondition.wind:
      tips.add(t('风大，外套穿紧一点'));
    case WeatherCondition.unknown:
      tips.add(t('天气数据缺一块，出门前抬头看一眼天'));
  }
  if (weather.temperatureC <= 5) {
    tips.add(t('气温低，围巾手套可以带上'));
  } else if (weather.temperatureC >= 32) {
    tips.add(t('体感偏热，正午少在户外久待'));
  }
  return tips.join('；');
}

/// 手绘表情插槽（FaceExpression）：首页表情轮换容器要展示的素材描述。
///
/// 约束（规格明确）：
///   - 使用手绘 SVG 积极表情，**不用 Emoji、不用黄色表情**；
///   - 本阶段只登记"插槽 + 资源 ID"，不打包实际 SVG 素材，也不做动画；
///   - 容器位以后可整体替换为动画桌宠或 AI 入口（见 HomeMoodSlot）。
class FaceExpression {
  const FaceExpression({
    required this.assetId,
    required this.description,
    required this.slots,
    this.moods = const <MoodKind>[],
  });

  /// SVG 资源标识（约定：`assets/faces/<id>.svg`；本阶段资源不存在，仅登记）。
  final String assetId;

  /// 素材含义说明（供设计阶段替换时对照，不展示给用户）。
  final String description;

  /// 适用于哪些时段（空列表 = 全时段可用）。
  final List<TimeSlot> slots;

  /// 适用于哪些播放状态（空列表 = 不限状态）。
  final List<MoodKind> moods;
}

/// 表情/状态类别（MoodKind）：决定表情轮换与容器文案。
enum MoodKind {
  /// 空闲待机
  idle,

  /// 正在播放（轻快）
  playing,

  /// 夜深/安静
  calm,

  /// 下雨等天气联动
  rainy,

  /// 专注（番茄钟进行中）
  focus,
}

/// 表情插槽清单（FaceExpressionSlots）：占位清单，素材后期由设计提供。
class FaceExpressionSlots {
  const FaceExpressionSlots._();

  /// 当前登记的插槽（assetId 仅为约定名，文件由设计阶段提供）。
  static final List<FaceExpression> all = <FaceExpression>[
    FaceExpression(
      assetId: 'face_morning_stretch',
      description: t('清晨伸懒腰的小家伙（线稿，非黄色表情）'),
      slots: [TimeSlot.earlyMorning, TimeSlot.morning],
      moods: [MoodKind.idle],
    ),
    FaceExpression(
      assetId: 'face_day_humming',
      description: t('白天哼歌的小家伙'),
      slots: [TimeSlot.noon, TimeSlot.afternoon],
      moods: [MoodKind.playing, MoodKind.idle],
    ),
    FaceExpression(
      assetId: 'face_evening_lamp',
      description: t('傍晚抱着小灯的小家伙'),
      slots: [TimeSlot.evening, TimeSlot.night],
      moods: [MoodKind.idle],
    ),
    FaceExpression(
      assetId: 'face_late_sleepy',
      description: t('夜深打瞌睡的小家伙'),
      slots: [TimeSlot.lateNight],
      moods: [MoodKind.calm, MoodKind.idle],
    ),
    FaceExpression(
      assetId: 'face_rain_umbrella',
      description: t('下雨撑伞的小家伙（天气联动）'),
      slots: [],
      moods: [MoodKind.rainy],
    ),
  ];

  /// 表情轮换周期：**每小时换一个**（规格 A3）。
  static const Duration rotationPeriod = Duration(hours: 1);

  /// 按小时轮换挑表情（规格 A3 的**唯一入口**；纯函数，可测试）。
  ///
  /// 规则：
  ///   · 初次打开（[lastUsedAssetId] 为 null 且无记录）→ 显示上一次用过的；
  ///     调用方须自行持久化 lastUsedAssetId（存 GreetingSettings，第四阶段接入）；
  ///   · 到了新的整点（epochHour 变化）→ 在插槽清单里**随机换一个**，
  ///     且保证与上一个不同（避免"换了个寂寞"）；
  ///   · 同一小时内的重复调用返回同一结果（不在一小时内频繁跳变）。
  ///
  /// 参数 [epochHour]：自纪元起的小时数（`DateTime.now().difference(纪元).inHours`），
  /// 用它做伪随机种子：确定性、可测试、且天然"每小时一换"。
  /// 参数 [lastUsedAssetId]：上一次展示的素材 ID（null = 首次使用）。
  static FaceExpression nextForHour(int epochHour, {String? lastUsedAssetId}) {
    if (all.isEmpty) {
      throw StateError('FaceExpressionSlots.all 不应为空');
    }
    // 固定种子的 LCG 伪随机（与光斑布局同一套路：确定、可测、无真实随机源）。
    var seed = (epochHour * 2654435761 + 1013904223) & 0x7FFFFFFF;
    seed = (seed * 48271) % 0x7FFFFFFF;
    final start = seed % all.length;

    // 在环上找第一个"不是上一个"的素材；清单只有一条时只能重复。
    for (var i = 0; i < all.length; i++) {
      final candidate = all[(start + i) % all.length];
      if (candidate.assetId != lastUsedAssetId || all.length == 1) {
        return candidate;
      }
    }
    return all.first;
  }

  /// 按时段 + 状态挑一个插槽（旧入口：找不到时回落到第一个，保证容器不空白）。
  ///
  /// 保留原因：时段/状态仍是**过滤条件**（如雨天才出撑伞表情）；
  /// 轮换节奏请走 [nextForHour]，两者配合使用：先按时段状态筛，再按小时轮换。
  ///
  /// 参数 [slot]：当前时段；参数 [mood]：当前状态。
  static FaceExpression pick(TimeSlot slot, MoodKind mood) {
    for (final face in all) {
      final slotOk = face.slots.isEmpty || face.slots.contains(slot);
      final moodOk = face.moods.isEmpty || face.moods.contains(mood);
      if (slotOk && moodOk) return face;
    }
    for (final face in all) {
      if (face.slots.isEmpty || face.slots.contains(slot)) return face;
    }
    return all.first;
  }
}

/// 问候与天气设置（GreetingSettings）：挂在设置状态层持久化。
class GreetingSettings {
  const GreetingSettings({
    this.greetingEnabled = true,
    this.consent = WeatherConsent.notAsked,
    this.manualCity,
    this.cachedWeather,
    this.faceSlotEnabled = true,
    this.showWeatherInline = true,
    this.weatherRefreshInterval = WeatherRefreshInterval.hour1,
  });

  /// 是否显示首页问候（关闭后首页不显示问候文案，但播放功能不受影响）。
  final bool greetingEnabled;

  /// 用户对天气的授权选择（默认 notAsked：只显示云朵，点击才问）。
  final WeatherConsent consent;

  /// 手动填写的城市名（consent == manualCity 时使用）。
  final String? manualCity;

  /// 最近一次天气快照（离线时用于展示旧数据并标注过期）。
  final WeatherSnapshot? cachedWeather;

  /// 是否显示表情插槽（关闭后容器留空，不影响将来替换为 AI 入口）。
  final bool faceSlotEnabled;

  /// 是否把天气拼进问候语（关闭则只显示问候、不显示温度）。
  final bool showWeatherInline;

  /// 自动更新周期（v0.18.12：默认每小时；off = 只能手动刷新）。
  final WeatherRefreshInterval weatherRefreshInterval;

  /// 是否已经可以自动取天气（用户选了定位且已有城市，或选了手动城市）。
  bool get canFetchWeather =>
      consent == WeatherConsent.useLocation ||
      (consent == WeatherConsent.manualCity &&
          (manualCity != null && manualCity!.isNotEmpty));

  GreetingSettings copyWith({
    bool? greetingEnabled,
    WeatherConsent? consent,
    String? manualCity,
    WeatherSnapshot? cachedWeather,
    bool? faceSlotEnabled,
    bool? showWeatherInline,
    WeatherRefreshInterval? weatherRefreshInterval,
  }) {
    return GreetingSettings(
      greetingEnabled: greetingEnabled ?? this.greetingEnabled,
      consent: consent ?? this.consent,
      manualCity: manualCity ?? this.manualCity,
      cachedWeather: cachedWeather ?? this.cachedWeather,
      faceSlotEnabled: faceSlotEnabled ?? this.faceSlotEnabled,
      showWeatherInline: showWeatherInline ?? this.showWeatherInline,
      weatherRefreshInterval:
          weatherRefreshInterval ?? this.weatherRefreshInterval,
    );
  }
}
