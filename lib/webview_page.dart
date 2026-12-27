import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'api.dart' show HttpTransport;
import 'domain.dart';

/// App 内嵌网页视图：在线试读、作者主页、书单作者、评论、官方捐款页等。
///
/// 用 InAppWebView 而不是 webview_flutter：后者滚动时会出现
/// 「画面回到变化前」的残影（PlatformView 重绘问题）。
///
/// 同步 App 登录态与传输层 Cookie（含 `bsrv`/`c_token`），开启跨子域第三方 Cookie，
/// 并保持与 [HttpTransport.userAgent] 一致，避免 Z-Library 在线阅读器报权限受限。
class WebViewPage extends StatefulWidget {
  final String url;
  final String title;
  final Session? session;

  /// 页面加载完成后注入的 JS（例如自动切到评论区）。
  final String? onLoadJs;

  /// 临时诊断：记录网页发出的所有 XHR/fetch 请求。
  final bool logRequests;

  /// 额外需要同步登录 Cookie 的主站 origin（例如打开 `reader.xxx` 时同步 `xxx`）。
  final String? extraCookieOrigin;

  /// 需要同步进 WebView 的主传输层 Cookie（如 `bsrv`、`c_token`、`selectedSiteMode`）。
  final Map<String, String> extraCookies;

  /// 首次请求的 Referer 头。
  final String? referer;

  /// 是否允许双指缩放（在线试读等场景需要）。
  final bool allowZoom;

  /// 在线试读直链失效/受限时，自动回退到原书籍详情页并在 WebView 原生会话里重进阅读器。
  final String? fallbackBookPageUrl;

  const WebViewPage({
    super.key,
    required this.url,
    this.title = '',
    this.session,
    this.onLoadJs,
    this.logRequests = false,
    this.extraCookieOrigin,
    this.extraCookies = const {},
    this.referer,
    this.allowZoom = false,
    this.fallbackBookPageUrl,
  });

  @override
  State<WebViewPage> createState() => _WebViewPageState();
}

class _WebViewPageState extends State<WebViewPage> {
  InAppWebViewController? _controller;
  bool _cookiesReady = false;
  bool _fallbackUsed = false;
  bool _autoClickedReader = false;
  double _progress = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_prepareCookies());
  }

  String? _cookieRootDomain(String host) {
    var clean = host.trim().toLowerCase();
    for (final prefix in const ['reader.', 'www.', 'zh.', 'en.']) {
      if (clean.startsWith(prefix)) {
        clean = clean.substring(prefix.length);
      }
    }
    return clean.contains('.') ? '.$clean' : null;
  }

  /// 把 App 的登录态和主传输层 Cookie 写进 WebView 的 Cookie 仓库，再去加载页面。
  Future<void> _prepareCookies() async {
    final s = widget.session;
    try {
      final uri = Uri.parse(widget.url);
      final targets = <String>{'https://${uri.host}'};
      final extra = widget.extraCookieOrigin;
      if (extra != null && extra.startsWith('https://')) {
        targets.add(extra);
      }
      final fallback = widget.fallbackBookPageUrl;
      if (fallback != null && fallback.startsWith('https://')) {
        final fbUri = Uri.tryParse(fallback);
        if (fbUri != null && fbUri.host.isNotEmpty) {
          targets.add('https://${fbUri.host}');
        }
      }
      final allCookies = <String, String>{...widget.extraCookies};
      if (s != null && s.valid) {
        allCookies['remix_userid'] = s.userId;
        allCookies['remix_userkey'] = s.userKey;
      }
      if (allCookies.isNotEmpty) {
        final manager = CookieManager.instance();
        for (final origin in targets) {
          final host = Uri.tryParse(origin)?.host ?? '';
          final rootDomain = _cookieRootDomain(host);
          for (final entry in allCookies.entries) {
            await manager.setCookie(
              url: WebUri(origin),
              name: entry.key,
              value: entry.value,
              path: '/',
              isSecure: true,
              sameSite: HTTPCookieSameSitePolicy.NONE,
            );
            if (rootDomain != null) {
              await manager.setCookie(
                url: WebUri(origin),
                name: entry.key,
                value: entry.value,
                domain: rootDomain,
                path: '/',
                isSecure: true,
                sameSite: HTTPCookieSameSitePolicy.NONE,
              );
            }
          }
        }
      }
    } catch (_) {
      // 注入失败也照常展示页面。
    } finally {
      if (mounted) setState(() => _cookiesReady = true);
    }
  }

  Future<void> _checkReaderFallback(
    InAppWebViewController controller,
    WebUri? currentUrl,
  ) async {
    final fallbackUrl = widget.fallbackBookPageUrl;
    if (fallbackUrl == null || fallbackUrl.isEmpty) return;
    final urlStr = currentUrl?.toString() ?? '';

    // 阶段 2：已经自动切回书籍详情页，在 WebView 同会话里自动点击官方「在线阅读」链接。
    if (_fallbackUsed && !_autoClickedReader && urlStr.contains('/book/')) {
      _autoClickedReader = true;
      await Future<void>.delayed(const Duration(milliseconds: 500));
      if (!mounted) return;
      try {
        await controller.evaluateJavascript(
          source: '''
            (function() {
              var link = document.querySelector('a[href*="reader."][href*="/read/"], a[href*="/read/"]');
              if (link && link.href) { window.location.href = link.href; }
            })();
          ''',
        );
      } catch (_) {}
      return;
    }

    // 阶段 1：检测阅读器是否因跨会话 token 报「private or its access is restricted」。
    if (!_fallbackUsed && urlStr.contains('/read/')) {
      await Future<void>.delayed(const Duration(milliseconds: 1600));
      if (!mounted || _fallbackUsed) return;
      try {
        final raw = await controller.evaluateJavascript(
          source:
              "(document.body && document.body.innerText ? document.body.innerText : '').toLowerCase()",
        );
        final text = '$raw';
        if (text.contains("can't display this document") ||
            text.contains('access is restricted') ||
            text.contains('provided link is private')) {
          _fallbackUsed = true;
          await controller.loadUrl(
            urlRequest: URLRequest(
              url: WebUri(fallbackUrl),
              headers: {
                if (widget.referer != null) 'Referer': widget.referer!,
              },
            ),
          );
        }
      } catch (_) {}
    }
  }

  Future<void> _handleBack() async {
    final ctrl = _controller;
    if (ctrl != null && await ctrl.canGoBack()) {
      await ctrl.goBack();
      return;
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_handleBack());
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.title.isEmpty ? '网页' : widget.title),
          actions: [
            if (widget.fallbackBookPageUrl != null)
              IconButton(
                tooltip: '打开原书详情页',
                icon: const Icon(Icons.public_rounded),
                onPressed: () {
                  _fallbackUsed = true;
                  _autoClickedReader = true;
                  _controller?.loadUrl(
                    urlRequest: URLRequest(
                      url: WebUri(widget.fallbackBookPageUrl!),
                    ),
                  );
                },
              ),
            IconButton(
              tooltip: '刷新',
              icon: const Icon(Icons.refresh),
              onPressed: () => _controller?.reload(),
            ),
          ],
          bottom: _cookiesReady && _progress > 0 && _progress < 1
              ? PreferredSize(
                  preferredSize: const Size.fromHeight(2),
                  child: LinearProgressIndicator(
                    value: _progress,
                    minHeight: 2,
                  ),
                )
              : null,
        ),
        body: !_cookiesReady
            ? const Center(child: CircularProgressIndicator())
            : InAppWebView(
                initialUrlRequest: URLRequest(
                  url: WebUri(widget.url),
                  headers: {
                    if (widget.referer != null && widget.referer!.isNotEmpty)
                      'Referer': widget.referer!,
                  },
                ),
                initialSettings: InAppWebViewSettings(
                  javaScriptEnabled: true,
                  domStorageEnabled: true,
                  databaseEnabled: true,
                  thirdPartyCookiesEnabled: true,
                  javaScriptCanOpenWindowsAutomatically: true,
                  mixedContentMode:
                      MixedContentMode.MIXED_CONTENT_COMPATIBILITY_MODE,
                  userAgent: HttpTransport.userAgent,
                  transparentBackground: false,
                  useShouldOverrideUrlLoading: false,
                  supportZoom: widget.allowZoom,
                  builtInZoomControls: widget.allowZoom,
                  displayZoomControls: false,
                  useShouldInterceptRequest: widget.logRequests,
                ),
                shouldInterceptRequest: (controller, request) async {
                  if (widget.logRequests) {
                    final u = request.url.toString();
                    if (!u.contains('.css') &&
                        !u.contains('.js') &&
                        !u.contains('.png') &&
                        !u.contains('.jpg') &&
                        !u.contains('.svg') &&
                        !u.contains('.woff')) {
                      debugPrint('[req] $u');
                    }
                  }
                  return null;
                },
                onWebViewCreated: (controller) {
                  _controller = controller;
                },
                onProgressChanged: (_, progress) {
                  if (mounted) setState(() => _progress = progress / 100.0);
                },
                onLoadStop: (controller, url) async {
                  if (mounted && _progress < 1) setState(() => _progress = 1);
                  final js = widget.onLoadJs;
                  if (js != null && js.isNotEmpty) {
                    await controller.evaluateJavascript(source: js);
                  }
                  unawaited(_checkReaderFallback(controller, url));
                },
              ),
      ),
    );
  }
}
