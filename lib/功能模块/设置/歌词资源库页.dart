// 功能模块/设置：歌词资源库（v0.16.5 起；v0.18.5 加歌词插件）。
//
// 两条并存的歌词来源，互相独立：
//   1. 「填网址」——只支持 LRCLIB 兼容的 base URL（/api/get、/api/search），
//      不执行任何代码，导入后先检测再启用。**v0.18.5 没有改动这条链路**；
//   2. 「导入插件」——v0.18.5 新增。用户导入一个歌词插件脚本（本地文件或
//      插件地址），在 JS 音源沙箱里执行，取回歌词文本（兼容洛雪式自定义源的
//      lyric 请求与插件式 getLyric）。
//
// 文案边界：不写具体站名、不提供插件清单；只说明"支持什么格式、走哪条链路、
// 需要打开哪个开关"，把插件来源与合法性交给用户自己判断。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../共用组件/基础卡片.dart';
import '../../共用组件/页面空壳.dart';
import '../../数据层/数据模型/歌词插件模型.dart';
import '../../数据层/数据模型/音源配置模型.dart';
import '../../数据层/取数仓库/在线歌词补全.dart';
import '../../数据层/取数仓库/歌词插件补全.dart';
import '../../数据层/取数仓库/源配置文本解析.dart';
import '../../数据层/取数仓库/系统选择器.dart';
import '../../数据层/取数仓库/音源导入服务.dart';
import '../../核心层/多语言/多语言服务.dart';
import '../../状态层/播放器状态/播放器状态.dart';
import '../../状态层/设置状态/设置状态.dart';
import '../设置/JS源授权对话框.dart';

class LyricsSourcePage extends ConsumerStatefulWidget {
  const LyricsSourcePage({super.key});

  @override
  ConsumerState<LyricsSourcePage> createState() => _LyricsSourcePageState();
}

class _LyricsSourcePageState extends ConsumerState<LyricsSourcePage> {
  List<String> _sources = const [];
  bool _loading = true;
  bool _busy = false;

  List<LyricsPluginConfig> _plugins = const [];
  bool _pluginBusy = false;
  String? _jsGate;

  @override
  void initState() {
    super.initState();
    _load();
    _loadPlugins();
  }

  Future<void> _load() async {
    final list = await OnlineLyricsService.customSources(force: true);
    if (!mounted) return;
    setState(() {
      _sources = List<String>.from(list);
      _loading = false;
    });
  }

  Future<void> _loadPlugins() async {
    final list = await LyricsPluginStore.list(force: true);
    final gate = await LyricsPluginService.jsGateMessage();
    if (!mounted) return;
    setState(() {
      _plugins = List<LyricsPluginConfig>.from(list);
      _jsGate = gate;
    });
  }

  // ── 填网址（LRCLIB 兼容库）：行为与 v0.16.5 完全一致 ──

  Future<void> _add() async {
    final controller = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(t('导入歌词资源库')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              t('填写与 LRCLIB 兼容的地址（提供 /api/get 与 /api/search）。导入后会先检测，可用才保存。'),
              style: const TextStyle(fontSize: 12, height: 1.5),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: controller,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: 'https://your-lyrics-server.example.com',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(t('取消')),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(controller.text.trim()),
            child: Text(t('检测并添加')),
          ),
        ],
      ),
    );
    if (url == null || url.isEmpty || !mounted) return;
    setState(() => _busy = true);
    final (ok, message) = await OnlineLyricsService.testSource(url);
    if (!mounted) return;
    if (!ok) {
      setState(() => _busy = false);
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(message)));
      return;
    }
    final normalized = OnlineLyricsService.normalizeBase(url)!;
    final next = [..._sources];
    if (!next.contains(normalized)) next.insert(0, normalized);
    await OnlineLyricsService.saveCustomSources(next);
    if (!mounted) return;
    setState(() {
      _sources = next;
      _busy = false;
    });
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _remove(String base) async {
    final next = _sources.where((s) => s != base).toList();
    await OnlineLyricsService.saveCustomSources(next);
    if (!mounted) return;
    setState(() => _sources = next);
  }

  // ── 歌词插件（v0.18.5） ──

  Future<void> _importPlugin() async {
    final result = await showModalBottomSheet<SourceImportResult>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const _PluginImportSheet(),
    );
    if (result == null || !mounted) return;
    if (!result.ok) {
      _toast(result.error ?? t('导入失败'));
      return;
    }
    final contract = result.contract!;
    final body = (contract.scriptBody ?? '').trim();
    if (contract.kind != SourceKind.jsSandbox || body.isEmpty) {
      _toast(t('这不是脚本插件：请选择 .js 插件文件，或填脚本的原始地址'));
      return;
    }
    final existing = await LyricsPluginStore.list();
    if (existing.any((p) => p.sourceUrl == contract.sourceUrl)) {
      _toast(t('这个插件已经在列表里了，不用重复导入'));
      return;
    }
    setState(() => _pluginBusy = true);
    final plugin = await LyricsPluginStore.add(
      name: contract.sourceName,
      sourceUrl: contract.sourceUrl,
      scriptBody: body,
      origin: contract.origin,
    );
    // 能力探测要真的执行脚本，所以只在 JS 闸门打开时做。
    final gate = await LyricsPluginService.jsGateMessage();
    PluginLyricCapability? capability;
    if (gate == null) {
      capability = await LyricsPluginService.capabilityOf(body);
    }
    await _loadPlugins();
    if (!mounted) return;
    setState(() => _pluginBusy = false);
    await _showPluginResultDialog(plugin, capability, gate);
  }

  Future<void> _showPluginResultDialog(
    LyricsPluginConfig plugin,
    PluginLyricCapability? capability,
    String? gate,
  ) async {
    if (!mounted) return;
    final scheme = Theme.of(context).colorScheme;
    final String title;
    final String body;
    if (gate != null) {
      title = t('插件已导入，但暂时不会运行');
      body = '$gate\n\n${t('打开开关后再回来点「测试」，就能确认这个插件能不能取到歌词。')}';
    } else if (capability == null) {
      title = t('插件已导入');
      body = t('没有拿到能力信息，可以点列表里的「测试」直接试一首。');
    } else if (capability.error != null) {
      title = t('插件已导入，但脚本没跑起来');
      body = '${capability.error}\n\n${t('脚本本身报错时，插件再好也用不了；先确认这个脚本能在其它播放器里正常运行。')}';
    } else if (capability.pluginStyle) {
      title = t('已识别：插件式歌词接口');
      body = t('脚本导出了 getLyric，可以直接按歌名取歌词。歌词补全会把「歌名 + 歌手」交给它。');
    } else if (capability.lxStyle) {
      title = t('已识别：洛雪式自定义源');
      final sources = capability.lxSources.isEmpty
          ? t('（脚本没有声明源）')
          : capability.lxSources.join('、');
      body = t('脚本注册了 LX 的 lyric 请求，声明的源：{0}。补全歌词时会优先用 local 源，其次用声明了 lyric 的源。')
          .replaceAll('{0}', sources);
    } else {
      title = t('脚本能跑，但没找到歌词接口');
      body = t('它既没有导出 getLyric，也没有注册 LX 的 lyric 请求。这类脚本多半是音源（只解播放地址），拿不到歌词。');
    }
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title, style: const TextStyle(fontSize: 16)),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(plugin.name, style: const TextStyle(fontSize: 13)),
              const SizedBox(height: 8),
              Text(body, style: const TextStyle(fontSize: 12.5, height: 1.6)),
              const SizedBox(height: 10),
              Text(
                t('歌词插件与音源脚本共用同一个 JS 沙箱：只能发网络请求，碰不到你的文件、相册和通讯录；单个插件超时或报错只影响它自己。'),
                style: TextStyle(
                  fontSize: 11,
                  height: 1.6,
                  color: scheme.onSurface.withValues(alpha: 0.55),
                ),
              ),
            ],
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(t('知道了')),
          ),
        ],
      ),
    );
  }

  Future<void> _openJsSwitch() async {
    final notifier = ref.read(settingsProvider.notifier);
    final settings = ref.read(settingsProvider);
    if (!settings.jsSandboxEnabled) {
      await notifier.setJsSandboxEnabled(true);
    }
    if (!mounted) return;
    final ok = await confirmEnableJsSource(context);
    if (!ok) return;
    await notifier.setJsSourceAuthorized(true);
    await _loadPlugins();
    if (!mounted) return;
    _toast(t('JS 源已开启，歌词插件现在可以运行了'));
  }

  Future<void> _testPlugin(LyricsPluginConfig plugin) async {
    final song = ref.read(playerStateProvider).currentSong;
    final preset = song == null
        ? ''
        : [song.title, (song.artist ?? '')]
            .where((s) => s.trim().isNotEmpty)
            .join(' ');
    final controller = TextEditingController(text: preset);
    final keyword = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(t('测试这个歌词插件')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              t('用「歌名 + 歌手」去这个插件里找一次歌词。这只是测试，不会写入缓存。'),
              style: const TextStyle(fontSize: 12, height: 1.5),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: controller,
              autofocus: true,
              decoration: InputDecoration(
                labelText: t('歌名 歌手'),
                hintText: t('例如：晴天 周杰伦'),
                border: const OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(t('取消')),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(controller.text.trim()),
            child: Text(t('测试')),
          ),
        ],
      ),
    );
    if (keyword == null || keyword.trim().isEmpty || !mounted) return;
    setState(() => _pluginBusy = true);
    final attempt = await LyricsPluginService.fetchWith(
      plugin,
      keyword: keyword.trim(),
      duration: song?.duration,
    );
    if (!mounted) return;
    setState(() => _pluginBusy = false);
    final scheme = Theme.of(context).colorScheme;
    final text = attempt.text;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          text != null ? t('这个插件能取到歌词') : t('这次没取到歌词'),
          style: const TextStyle(fontSize: 16),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                text != null
                    ? t('{0} 行 · {1}')
                        .replaceAll('{0}', '${text.split('\n').length}')
                        .replaceAll(
                            '{1}',
                            pluginLyricHasTimeline(text)
                                ? t('带时间轴（可逐行同步）')
                                : t('纯文本（无时间轴，只整段显示）'))
                    : (attempt.detail ?? t('没有返回内容')),
                style: const TextStyle(fontSize: 12.5, height: 1.6),
              ),
              if (text != null) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: scheme.onSurface.withValues(alpha: 0.04),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    text
                        .split('\n')
                        .take(6)
                        .map((l) => l.length > 60 ? '${l.substring(0, 60)}…' : l)
                        .join('\n'),
                    style: const TextStyle(fontSize: 11, height: 1.5),
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(t('知道了')),
          ),
        ],
      ),
    );
  }

  void _toast(String text) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return PageShell(
      title: t('歌词资源库'),
      showBackButton: true,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
        children: [
          Text(
            t('在线补全歌词时会按顺序尝试：歌词插件 → 你导入的库 → 内置 LRCLIB。某个来源超时会自动换下一个；全部超时或都没收录时会明确提示。'),
            style: TextStyle(
              fontSize: 11,
              height: 1.6,
              color: scheme.onSurface.withValues(alpha: 0.5),
            ),
          ),
          const SizedBox(height: 12),
          SoftCard(
            padding: EdgeInsets.zero,
            child: ListTile(
              dense: true,
              leading: const Icon(Icons.public_rounded, size: 18),
              title: Text(t('内置：LRCLIB'), style: const TextStyle(fontSize: 13.5)),
              subtitle: Text(
                t('开源、免密钥、全球通用；无法删除'),
                style: TextStyle(
                    fontSize: 10.5,
                    color: scheme.onSurface.withValues(alpha: 0.45)),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Text(t('我导入的资源库'),
                  style: TextStyle(
                      fontSize: 12.5,
                      color: scheme.onSurface.withValues(alpha: 0.7))),
              const Spacer(),
              TextButton.icon(
                onPressed: _busy ? null : _add,
                icon: _busy
                    ? const SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.add_link_rounded, size: 16),
                label: Text(t('导入'), style: const TextStyle(fontSize: 12)),
              ),
            ],
          ),
          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Center(
                  child: SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2))),
            )
          else if (_sources.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Text(
                t('还没有导入。需要更快的歌词源时可以自己添加。'),
                style: TextStyle(
                    fontSize: 11,
                    color: scheme.onSurface.withValues(alpha: 0.45)),
              ),
            )
          else
            SoftCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  for (final base in _sources)
                    ListTile(
                      dense: true,
                      leading: const Icon(Icons.dns_rounded, size: 18),
                      title: Text(base,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12.5)),
                      subtitle: Text(t('已检测可用'),
                          style: const TextStyle(fontSize: 10.5)),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline_rounded, size: 18),
                        onPressed: () => _remove(base),
                      ),
                    ),
                ],
              ),
            ),
          const SizedBox(height: 22),
          Divider(color: scheme.onSurface.withValues(alpha: 0.06)),
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(Icons.extension_rounded,
                  size: 17, color: scheme.onSurface.withValues(alpha: 0.6)),
              const SizedBox(width: 6),
              Text(t('歌词插件'),
                  style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurface.withValues(alpha: 0.7))),
              const Spacer(),
              TextButton.icon(
                onPressed: _pluginBusy ? null : _importPlugin,
                icon: _pluginBusy
                    ? const SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.add_rounded, size: 16),
                label: Text(t('导入插件'), style: const TextStyle(fontSize: 12)),
              ),
            ],
          ),
          Text(
            t('插件是别人写的一小段脚本：补全歌词时把「歌名 + 歌手」交给它，它去自己的来源取回歌词文本。支持本地插件文件与插件地址两种导入方式；洛雪式自定义源（lyric 请求）与插件式 getLyric 都能接。'),
            style: TextStyle(
              fontSize: 11,
              height: 1.6,
              color: scheme.onSurface.withValues(alpha: 0.5),
            ),
          ),
          if (_jsGate != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              decoration: BoxDecoration(
                color: scheme.error.withValues(alpha: 0.07),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: scheme.error.withValues(alpha: 0.18)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.info_outline_rounded,
                          size: 15, color: scheme.error),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          _jsGate!,
                          style: const TextStyle(fontSize: 11.5, height: 1.5),
                        ),
                      ),
                    ],
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: _openJsSwitch,
                      child: Text(t('去开启'), style: const TextStyle(fontSize: 12)),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 10),
          if (_plugins.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                t('还没有导入歌词插件。没有插件时，补全歌词只用上面的资源库。'),
                style: TextStyle(
                    fontSize: 11,
                    color: scheme.onSurface.withValues(alpha: 0.45)),
              ),
            )
          else
            for (var i = 0; i < _plugins.length; i++)
              _PluginRow(
                plugin: _plugins[i],
                isFirst: i == 0,
                isLast: i == _plugins.length - 1,
                onToggle: (v) async {
                  await LyricsPluginStore.setEnabled(_plugins[i].pluginId, v);
                  await _loadPlugins();
                },
                onUp: () async {
                  await LyricsPluginStore.move(_plugins[i].pluginId, -1);
                  await _loadPlugins();
                },
                onDown: () async {
                  await LyricsPluginStore.move(_plugins[i].pluginId, 1);
                  await _loadPlugins();
                },
                onDelete: () async {
                  await LyricsPluginStore.remove(_plugins[i].pluginId);
                  await _loadPlugins();
                },
                onTest: () => _testPlugin(_plugins[i]),
              ),
          const SizedBox(height: 10),
          Text(
            t('插件来源与合法性由你自己判断；本应用不内置、不推荐任何插件。补全歌词只取文本，不下载音频。'),
            style: TextStyle(
              fontSize: 10.5,
              height: 1.6,
              color: scheme.onSurface.withValues(alpha: 0.4),
            ),
          ),
        ],
      ),
    );
  }
}

/// 单个歌词插件一行（启用 / 调序 / 测试 / 删除）。
class _PluginRow extends StatelessWidget {
  const _PluginRow({
    required this.plugin,
    required this.isFirst,
    required this.isLast,
    required this.onToggle,
    required this.onUp,
    required this.onDown,
    required this.onDelete,
    required this.onTest,
  });

  final LyricsPluginConfig plugin;
  final bool isFirst;
  final bool isLast;
  final ValueChanged<bool> onToggle;
  final VoidCallback onUp;
  final VoidCallback onDown;
  final VoidCallback onDelete;
  final VoidCallback onTest;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      decoration: BoxDecoration(
        color: scheme.onSurface.withValues(alpha: 0.035),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: scheme.onSurface.withValues(alpha: 0.05)),
      ),
      child: Row(
        children: [
          Icon(
            Icons.lyrics_rounded,
            size: 19,
            color: plugin.enabled
                ? scheme.primary
                : scheme.onSurface.withValues(alpha: 0.35),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        plugin.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 13.5, fontWeight: FontWeight.w500),
                      ),
                    ),
                    if (plugin.version != null) ...[
                      const SizedBox(width: 6),
                      Text(
                        'v${plugin.version}',
                        style: TextStyle(
                            fontSize: 9.5,
                            color: scheme.onSurface.withValues(alpha: 0.4)),
                      ),
                    ],
                  ],
                ),
                Text(
                  plugin.sourceUrl.isEmpty ? t('（脚本内嵌）') : plugin.sourceUrl,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    color: scheme.onSurface.withValues(alpha: 0.4),
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: Icon(Icons.play_circle_outline_rounded,
                size: 20, color: scheme.onSurface.withValues(alpha: 0.55)),
            onPressed: onTest,
            tooltip: t('测试'),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: Icon(Icons.keyboard_arrow_up_rounded,
                size: 20,
                color: isFirst
                    ? scheme.onSurface.withValues(alpha: 0.15)
                    : scheme.onSurface.withValues(alpha: 0.5)),
            onPressed: isFirst ? null : onUp,
            tooltip: t('上移'),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: Icon(Icons.keyboard_arrow_down_rounded,
                size: 20,
                color: isLast
                    ? scheme.onSurface.withValues(alpha: 0.15)
                    : scheme.onSurface.withValues(alpha: 0.5)),
            onPressed: isLast ? null : onDown,
            tooltip: t('下移'),
          ),
          Switch(
            value: plugin.enabled,
            onChanged: onToggle,
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: Icon(Icons.delete_outline_rounded,
                size: 19, color: scheme.onSurface.withValues(alpha: 0.4)),
            onPressed: onDelete,
            tooltip: t('删除'),
          ),
        ],
      ),
    );
  }
}

/// 歌词插件导入面板（插件地址 / 本地文件 / 粘贴脚本）。
///
/// 三种方式都汇到同一个解析入口（音源导入服务），所以"本地文件"与
/// "插件地址"拿到的东西完全一致：脚本正文 + 来源标识。
class _PluginImportSheet extends StatefulWidget {
  const _PluginImportSheet();

  @override
  State<_PluginImportSheet> createState() => _PluginImportSheetState();
}

enum _PluginImportMode { url, file, paste }

class _PluginImportSheetState extends State<_PluginImportSheet> {
  _PluginImportMode _mode = _PluginImportMode.url;
  final TextEditingController _url = TextEditingController();
  final TextEditingController _paste = TextEditingController();
  String? _pickedPath;
  String? _pickedName;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _url.dispose();
    _paste.dispose();
    super.dispose();
  }

  Future<void> _pickFile() async {
    final picked = await SystemPicker.pickConfig();
    if (!mounted) return;
    if (!picked.ok) {
      setState(() => _error = picked.error);
      return;
    }
    setState(() {
      _pickedPath = picked.path;
      _pickedName = picked.path!.split('/').last;
      _error = null;
    });
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    SourceImportResult result;
    switch (_mode) {
      case _PluginImportMode.url:
        result = await SourceImportService.fromUrl(url: _url.text.trim());
        break;
      case _PluginImportMode.file:
        final path = _pickedPath;
        if (path == null) {
          setState(() {
            _busy = false;
            _error = t('还没选插件文件');
          });
          return;
        }
        result = await SourceImportService.fromFile(path);
        break;
      case _PluginImportMode.paste:
        final text = _paste.text;
        result = SourceImportService.fromText(
          text: text,
          format: detectSourceFormat(text),
          origin: ImportOrigin.localFile,
        );
        break;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (!result.ok) {
      setState(() => _error = result.error);
      return;
    }
    Navigator.pop(context, result);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.only(
        left: 18,
        right: 18,
        bottom: MediaQuery.of(context).viewInsets.bottom + 16,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(t('导入歌词插件'),
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text(
              t('只导入你自己信任来源的脚本；插件只存在本机，不上传。'),
              style: TextStyle(
                  fontSize: 10.5, color: scheme.onSurface.withValues(alpha: 0.45)),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                _ModeChip(
                  label: t('插件地址'),
                  selected: _mode == _PluginImportMode.url,
                  onTap: () => setState(() => _mode = _PluginImportMode.url),
                ),
                const SizedBox(width: 8),
                _ModeChip(
                  label: t('本地文件'),
                  selected: _mode == _PluginImportMode.file,
                  onTap: () => setState(() => _mode = _PluginImportMode.file),
                ),
                const SizedBox(width: 8),
                _ModeChip(
                  label: t('粘贴脚本'),
                  selected: _mode == _PluginImportMode.paste,
                  onTap: () => setState(() => _mode = _PluginImportMode.paste),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (_mode == _PluginImportMode.url)
              TextField(
                controller: _url,
                keyboardType: TextInputType.url,
                style: const TextStyle(fontSize: 13.5),
                decoration: InputDecoration(
                  labelText: t('插件地址'),
                  hintText: t('https://…/lyric-plugin.js'),
                  isDense: true,
                ),
              ),
            if (_mode == _PluginImportMode.file) ...[
              OutlinedButton.icon(
                onPressed: _pickFile,
                icon: const Icon(Icons.folder_open_rounded, size: 18),
                label: Text(
                  _pickedName == null
                      ? t('选择插件文件')
                      : t('已选：{0}').replaceAll('{0}', _pickedName!),
                  style: const TextStyle(fontSize: 13),
                ),
              ),
              const SizedBox(height: 4),
              Text(t('支持 .js 插件文件（UTF-8 文本）'),
                  style: TextStyle(
                      fontSize: 10, color: scheme.onSurface.withValues(alpha: 0.45))),
            ],
            if (_mode == _PluginImportMode.paste)
              TextField(
                controller: _paste,
                maxLines: 7,
                minLines: 5,
                style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
                decoration: InputDecoration(
                  labelText: t('粘贴脚本内容'),
                  hintText: '/**\n * @name 我的歌词插件\n */\n…',
                  alignLabelWithHint: true,
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, style: TextStyle(fontSize: 11.5, color: scheme.error)),
            ],
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _busy ? null : _submit,
                child: Text(_busy ? t('正在解析…') : t('解析并导入'),
                    style: const TextStyle(fontSize: 13.5)),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              t('导入后会立刻执行一次脚本，确认它到底注册了哪种歌词接口；跑不起来会直接告诉你原因。'),
              style: TextStyle(
                  fontSize: 10, color: scheme.onSurface.withValues(alpha: 0.42)),
            ),
          ],
        ),
      ),
    );
  }
}

class _ModeChip extends StatelessWidget {
  const _ModeChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: selected
              ? scheme.primary.withValues(alpha: 0.16)
              : scheme.onSurface.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected
                ? scheme.primary.withValues(alpha: 0.45)
                : scheme.onSurface.withValues(alpha: 0.08),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            color: selected ? scheme.primary : scheme.onSurface.withValues(alpha: 0.7),
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ),
    );
  }
}
