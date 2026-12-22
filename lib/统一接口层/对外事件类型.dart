// 统一接口层：对外事件类型定义。
// 规格文档第八节第4条"事件订阅接口（只监听，不拦截）"的事件清单。
// 消费方（如 AI 助手、皮肤引擎）只能订阅这些事件，不能打断主流程。

/// 对外事件类型（AppEventType）。
enum AppEventType {
  /// 播放开始（状态层 → 事件总线广播）。
  playbackStarted,

  /// 播放暂停。
  playbackPaused,

  /// 切歌（当前曲目变化）。
  trackChanged,

  /// 播放结束（自然播完）。
  playbackCompleted,

  /// 播放错误（内核报错；向上抛出并在页面提示）。
  playbackError,

  /// 页面打开。
  pageOpened,

  /// 页面返回。
  pageReturned,

  /// 设置变更（任一设置项经设置状态层变更后广播）。
  settingsChanged,
}

/// 对外事件载荷（AppEvent）：事件类型 + 附加数据。
class AppEvent {
  const AppEvent({required this.type, this.payload = const {}});

  /// 事件类型。
  final AppEventType type;

  /// 附加数据（键值对；如 trackChanged 携带歌曲ID，settingsChanged 携带键名）。
  /// 调参影响：消费方按 type 解释 payload；禁止把底层对象直接塞入 payload。
  final Map<String, Object?> payload;
}
