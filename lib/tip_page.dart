import 'package:flutter/material.dart';

import 'controller.dart';
import 'domain.dart';
import 'webview_page.dart';

/// 捐赠页：支持自愿赞赏开发者，同时提供 Z-Library 官方捐款入口。
class TipPage extends StatelessWidget {
  final ReaderController? controller;
  const TipPage({super.key, this.controller});

  String _officialDonateUrl() {
    final c = controller;
    final origin = (c != null && c.activeOrigin.startsWith('https://'))
        ? c.activeOrigin
        : 'https://${knownHosts.first}';
    return '$origin/how-to-donate';
  }

  void _openOfficialDonate(BuildContext context) {
    final url = _officialDonateUrl();
    final c = controller;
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
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 40),
        children: [
          // 顶部：图标 + 标题
          Center(
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: .08),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.volunteer_activism_outlined,
                size: 30,
                color: scheme.primary,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Center(child: Text('捐赠支持', style: theme.textTheme.titleLarge)),
          const SizedBox(height: 18),

          // 上方：开发者赞赏二维码（沿用原收款码）
          Center(
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x14000000),
                    blurRadius: 14,
                    offset: Offset(0, 4),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.asset(
                  'assets/tip_qr.png',
                  width: 236,
                  fit: BoxFit.contain,
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Center(child: Text('微信扫码赞赏开发者 · 金额随意', style: theme.textTheme.bodySmall)),
          const SizedBox(height: 22),

          // 说明
          const _Paragraph(
            icon: Icons.auto_awesome_outlined,
            text: 'xlib 一直免费、开源、没有广告，捐赠完全自愿，不影响任何功能使用。',
          ),
          const SizedBox(height: 12),
          const _Paragraph(
            icon: Icons.favorite_outline,
            text: '感谢大家的反馈与支持，我们会持续打磨，让 xlib 越来越好用。',
          ),
          const SizedBox(height: 26),

          // 下方：Z-Library 官方捐款入口卡片
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.public_rounded, color: scheme.primary, size: 22),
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
                    child: FilledButton.icon(
                      onPressed: () => _openOfficialDonate(context),
                      icon: const Icon(Icons.open_in_new_rounded, size: 18),
                      label: const Text('前往 Z-Library 官方捐款页'),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),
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
    );
  }
}

/// 带小图标的说明段落。
class _Paragraph extends StatelessWidget {
  final IconData icon;
  final String text;
  const _Paragraph({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icon, size: 16, color: theme.colorScheme.primary),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: theme.textTheme.bodyMedium?.copyWith(height: 1.65),
          ),
        ),
      ],
    );
  }
}
