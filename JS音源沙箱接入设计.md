# JS 音源沙箱接入设计（已裁决：支持）

> 状态：**已裁决**——用户确认支持 JS 脚本源。
> 规格第八节"禁止动态执行外部代码"的边界调整为：
> **禁止在沙箱白名单之外执行外部代码；经双重授权的 JS 音源是唯一许可例外。**
> 本文档是后续实装阶段的唯一设计依据；实装前须按第 6 节完成引擎 LICENSE 核对。

---

## 1. 设计目标与安全边界

| 边界 | 约定 |
| --- | --- |
| 运行隔离 | 用户脚本只运行在受限沙箱引擎内；沙箱外代码无法被脚本触达 |
| 能力白名单 | 沙箱只注入 3 项能力（见 §4）；白名单外 API 一律不可见（不提供 stub） |
| 双重授权 | ①设置层全局开关 `jsSourceAuthorized`（默认**关闭**，**打开时须二次确认并展示风险提示**）②每源导入时单独勾选 `sandboxAuthorized`（默认 false）。两者同时为 true 且源为 enabled 才允许加载 |
| 故障隔离 | 脚本崩溃/超时只影响该源自身（编排器将其临时下线），绝不打断播放主流程 |
| 资源上限 | 单次脚本调用超时（默认 8000ms，常量可调）；沙箱内存上限按引擎能力设置 |
| 隐私 | 脚本无遥测能力；网络请求仅允许发往该源自身地址；用户数据不可见 |
| 卸载 | 全局开关关闭 / 源被停用或删除 / 退出播放 → 必须调用 `unload()` 释放沙箱 |

## 2. 架构位置（分层归属）

```
页面层   音源管理页（导入/授权/启停 UI）
   ↓
状态层   设置状态：jsSourceAuthorized 全局开关、authorizeSandboxSource 源级授权
   ↓
取数仓库 搜索编排器 SearchOrchestrator（按 kind 分发；沙箱健康检查）
   ↓
本层     JsSourceSandbox（lib/数据层/取数仓库/在线音源占位.dart）
          → 沙箱引擎（独立依赖，实装阶段引入并核对 LICENSE）
```

- 沙箱**只被取数仓库层实例化与调用**；页面层/状态层禁止直接持有引擎对象。
- 沙箱实现类实现统一音源抽象 `AudioSource`，对上层与 JSON 源无差别。

## 3. 用户授权流程（双重确认）

> 实现状态（v0.4）：全局开关的**二次确认 UI 与风险提示已落地**
> （`功能模块/设置/JS源授权对话框.dart`，文案在 `CopyrightNotices.jsSourceWarning`）；
> 源级授权与音源管理 UI 待第四阶段。

1. 设置 → 音源管理 → 导入源 → 选择"JS 脚本源"；
2. 粘贴脚本内容或导入 .js 文件 → 契约校验（`SourceAccessContract.sandboxVersion`）；
3. **必须勾选"我已确认该脚本来源可信"**（写入 `AudioSourceConfig.sandboxAuthorized`）；
4. 启用前若全局开关 `jsSourceAuthorized` 为关 → 页面引导至「设置 → 启用 JS 源」：
   - 点击开关（开方向）→ 弹**二次确认对话框**，正文为风险提示原文：
     > 仅能引入已获授权的、安全的 JS 源。未知的恶意 JS 脚本运行时可能对您的隐私安全造成威胁。
     > 虽然本应用已为 JS 源提供受控沙箱（双重授权、能力白名单、故障隔离等措施），
     > 但仍然请您不要引入未知的 JS 源。
   - 点"取消"或关闭弹窗 → 保持关闭、不写任何状态；
   - 点"我已了解风险，仍要启用" → 才会调用 `setJsSourceAuthorized(true)`；
5. 关闭全局开关（关方向）→ **不需要二次确认**，即时生效，并卸载全部运行中的沙箱
   （`SettingsController.setJsSourceAuthorized(false)` 实现时通知取数仓库层）。

## 3.1 与静态配置源的关系

- 静态配置源（JSON / YAML / TOML）**不执行任何代码**，其解析走
  `数据层/取数仓库/源配置解析器.dart`，与沙箱无关，**不受 JS 开关影响**；
- JS 源**不走配置格式解析器**：脚本是代码而非配置，只认 §5 的脚本契约（manifest 声明）；
- 因此"JSON/YAML/TOML 支持"与"JS 沙箱"是两条独立通道，
  关闭 JS 开关时静态配置源照常可用。

## 4. 沙箱能力白名单（JsSandboxCapability）

| 白名单项 | 能力 | 限制 |
| --- | --- | --- |
| `searchRequest` | 发起检索请求 | 仅可访问该源 `sourceUrl` 指向的地址；禁止任意 URL |
| `parseTrackInfo` | 解析单曲信息 | 纯数据加工，无网络 |
| `resolvePlayableUri` | 解析可播放地址 | 返回 URL 字符串，由宿主经 `PlayableUri` 交给播放内核 |

明确禁止注入：文件系统读写、任意网络访问、平台通道/原生调用、遥测上报、`eval`/动态 import、用户数据访问。

## 5. 脚本契约（JS 源作者须遵守）

脚本顶部须声明元数据，宿主据此校验：

```js
// @name 源显示名称
// @sandbox-version 1.0        // 须与 SourceAccessContract.sandboxVersion 匹配
// @kind js-source

function search(keyword, options) {}        // 返回 [{id,title,artist,album,duration,cover}]
function trackInfo(songId) {}               // 返回单曲信息对象
function playableUri(songId) {}             // 返回可播放地址字符串
```

- 三个函数至少实现 `search` 与 `playableUri`；缺失时导入校验拒绝；
- 所有函数必须同步可超时（宿主统一计时）；返回数据仅限纯 JSON 类型。

## 6. 引擎选型候选与 LICENSE 核对清单（实装前必做）

| 候选 | 引擎本体协议 | 绑定层协议（须核对） | 备注 |
| --- | --- | --- | --- |
| QuickJS / quickjs-ng 系 Dart 绑定（如 flutter_qjs、flutter_js） | QuickJS 本体 MIT | 待逐包核对 | 首选路线；注意绑定层是否夹带其他许可 |
| JavaScriptCore（iOS/macOS 系统内置） | 系统组件 | 平台绑定自写 | 仅覆盖 Apple 端，需降级策略 |
| 液核类方案（LiquidCore 等） | Apache-2.0 | 待核对 | 体积偏大，备选 |

核对纪律：引擎本体与 Dart/平台绑定层**分开核对**；任一层为 GPL/AGPL/CC-NC 即否决；
核对结论登记 `THIRD_PARTY_NOTICES.md` 并随包保留 LICENSE/NOTICE。

## 7. 生命周期

```
导入 → 契约校验 → 源级授权 → (全局开关开 + 启用) → 沙箱实例化 → loadScript
  ↓ 运行期：search/trackInfo/playableUri（带超时计时）
异常/超时 → healthy=false → 编排器临时下线该源 → 页面提示（四态之"出错"）
停用/删除/全局开关关 → unload 释放
```

## 8. 阶段排期与验收标准

| 事项 | 阶段 |
| --- | --- |
| 沙箱结构、双重授权字段、设置开关（含**二次确认 + 风险提示**） | **第一阶段已就绪**（v0.2–v0.4） |
| 音源管理页导入/授权/启停 UI 与持久化 | 第四阶段 |
| JS 引擎选型、LICENSE 核对、沙箱绑定实现 | 在线源实现阶段（第四阶段后） |
| 编排器接入 JS 源 + 健康下线机制 | 同上 |

验收：`flutter analyze` 零问题；冒烟测试全绿；全局开关关闭时任何路径都无法加载脚本
（以测试用例证明）；开关打开必须经过二次确认（`test/framework_test.dart` 已覆盖
"取消不启用 / 确认才启用 / 关闭不弹窗"）；超时/崩溃不影响正在播放的曲目。
