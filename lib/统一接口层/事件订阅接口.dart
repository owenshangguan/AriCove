// 统一接口层：事件订阅接口（只监听，不拦截）。
// 规格文档第八节第4条。消费方只能订阅事件流，不能打断主流程、
// 不能在回调中做重活（事件回调应快速返回，重逻辑自行调度）。

import 'dart:async';

import '对外事件类型.dart';

/// 事件订阅接口（EventSubscriptionApi）。
abstract class EventSubscriptionApi {
  /// 订阅指定类型的事件流。
  /// 参数：type = 事件类型；返回的流只读，cancel 即退订。
  /// 约束：订阅者不得在回调中拦截/修改主流程（如播放、导航）。
  Stream<AppEvent> subscribe(AppEventType type);

  /// 订阅全部事件。
  Stream<AppEvent> subscribeAll();
}
