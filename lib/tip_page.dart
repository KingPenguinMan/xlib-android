import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'controller.dart';
import 'domain.dart';
import 'native.dart';
import 'webview_page.dart';

/// GitHub 开源仓库地址（用于鼓励用户点 Star 支持）。
const kGithubRepoUrl = 'https://github.com/KingPenguinMan/xlib-android';

/// 捐赠页：支持一键保存赞赏码唤起微信、给 GitHub 点 Star，以及 Z-Library 官方捐款入口。
class TipPage extends StatefulWidget {
  final ReaderController? controller;
  const TipPage({super.key, this.controller});

  @override
  State<TipPage> createState() => _TipPageState();
}

class _TipPageState extends State<TipPage> {
  bool _saving = false;

  NativeBridge get _native => widget.controller?.native ?? NativeBridge();

  String _officialDonateUrl() {
    final c = widget.controller;
    final origin = (c != null && c.activeOrigin.startsWith('https://'))
        ? c.activeOrigin
        : 'https://${knownHosts.first}';
    return '$origin/how-to-donate';
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating),
      );
  }

  Future<void> _saveQr({required bool openWechat}) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final data = await rootBundle.load('assets/tip_qr.png');
      final bytes = data.buffer.asUint8List();
      final saved = await _native.saveImageToGallery(
        bytes,
        'xlib_donate_qr.png',
      );
      if (!mounted) return;
      if (!saved) {
        _toast('保存失败，可以直接截屏后在微信扫一扫里选择相册图片');
        return;
      }
      if (!openWechat) {
        _toast('赞赏码已保存到相册（Pictures/xlib）');
        return;
      }
      _toast('赞赏码已保存到相册，请在微信扫一扫右上角选择相册图片');
      final opened = await _native.openWechatScan();
      if (!opened && mounted) {
        _toast('赞赏码已保存到相册，未检测到微信，请手动打开微信扫一扫');
      }
    } catch (_) {
      _toast('保存失败，可以直接截屏后在微信扫一扫里选择相册图片');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _openGithubRepo() async {
    try {
      await _native.openUrl(kGithubRepoUrl);
    } catch (_) {
      _toast('无法打开浏览器，请手动访问 github.com/KingPenguinMan/xlib-android');
    }
  }

  void _openOfficialDonate(BuildContext context) {
    final url = _officialDonateUrl();
    final c = widget.controller;
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => WebViewPage(
          url: url,
          title: 'Z-Library 官方捐款',
          session: c?.session,
          extraCookieOrigin: c?.activeOrigin,
          extraCookies: (c != null && c.activeOrigin.isNotEmpty)
              ? c.api.transport.cookies(c.activeOrigin)
              : const {},
          referer: (c != null && c.activeOrigin.isNotEmpty)
              ? '${c.activeOrigin}/'
              : null,
          allowZoom: true,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('捐赠')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 36),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 上方：开发者赞赏卡片（二维码在上，附一键保存并打开微信扫一扫）
            Card(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 20, 18, 18),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.local_cafe_outlined,
                          size: 22,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '请开发者喝杯咖啡',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'xlib 由两位开发者业余维护，永久免费开源、无广告。你的每一份鼓励，都会帮我们继续寻找新线路、修补防护墙和打磨体验。',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(
                        height: 1.55,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x14000000),
                            blurRadius: 12,
                            offset: Offset(0, 3),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.asset(
                          'assets/tip_qr.png',
                          width: 216,
                          fit: BoxFit.contain,
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      '微信扫码赞赏开发者 · 金额随意',
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: FilledButton.icon(
                            onPressed: _saving
                                ? null
                                : () => _saveQr(openWechat: true),
                            icon: const Icon(
                              Icons.qr_code_scanner_rounded,
                              size: 18,
                            ),
                            label: const FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text('保存码并打开微信'),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 2,
                          child: OutlinedButton.icon(
                            onPressed: _saving
                                ? null
                                : () => _saveQr(openWechat: false),
                            icon: const Icon(Icons.download_rounded, size: 18),
                            label: const FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text('保存图片'),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),

            // 中间：免费支持 — 鼓励用户去 GitHub 点 Star
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.star_rounded,
                          color: Colors.amber.shade700,
                          size: 22,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '点颗 Star，同样是最好的支持',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '不方便打赏也没关系！在 GitHub 给 xlib 点一颗免费的 Star，能让更多找书的朋友发现它，也是我们持续维护的最大动力。',
                      style: theme.textTheme.bodySmall?.copyWith(height: 1.55),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.tonalIcon(
                        onPressed: _openGithubRepo,
                        icon: const Icon(Icons.star_outline_rounded, size: 18),
                        label: const Text('前往 GitHub 点 Star'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),

            // 下方：Z-Library 官方捐款入口卡片
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.public_rounded,
                          color: scheme.primary,
                          size: 22,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Z-Library 官方捐款',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '书库内容与服务器由 Z-Library 官方团队维护。通过下方按钮直达当前官方线路捐款页，支持官方运营并提升每日下载额度。',
                      style: theme.textTheme.bodySmall?.copyWith(height: 1.55),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: () => _openOfficialDonate(context),
                        icon: const Icon(Icons.open_in_new_rounded, size: 18),
                        label: const Text('前往 Z-Library 官方捐款页'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),
            Center(
              child: Text(
                '捐赠完全自愿 · xlib 永久免费开源',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 里程碑轻提醒弹窗（仅在累计下载满阈值后温和弹出一次，关闭后永久不再打扰）。
enum SupportMilestoneAction { star, donate, dismiss }

class SupportMilestoneSheet extends StatelessWidget {
  final int downloadedCount;
  const SupportMilestoneSheet({super.key, required this.downloadedCount});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 14, 22, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: scheme.outlineVariant,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: scheme.primaryContainer,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.auto_stories_rounded,
                    color: scheme.onPrimaryContainer,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    '已帮你顺利下完 $downloadedCount 本书啦',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              'xlib 由两位开发者业余维护，永久免费开源、无广告。如果它帮到了你，欢迎去 GitHub 点颗免费的 Star，或请我们喝杯咖啡。',
              style: theme.textTheme.bodyMedium?.copyWith(
                height: 1.55,
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: () =>
                  Navigator.pop(context, SupportMilestoneAction.star),
              icon: const Icon(Icons.star_rounded, size: 18),
              label: const Text('去 GitHub 点颗免费的 Star'),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () =>
                  Navigator.pop(context, SupportMilestoneAction.donate),
              icon: const Icon(Icons.local_cafe_outlined, size: 18),
              label: const Text('请开发者喝杯咖啡'),
            ),
            const SizedBox(height: 4),
            TextButton(
              onPressed: () =>
                  Navigator.pop(context, SupportMilestoneAction.dismiss),
              child: const Text('以后再说（不再提醒）'),
            ),
          ],
        ),
      ),
    );
  }
}
