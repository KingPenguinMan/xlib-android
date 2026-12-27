import 'dart:async' show unawaited;
import 'dart:io' show File;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;

import 'api.dart';
import 'controller.dart';
import 'cover_cache.dart';
import 'eink.dart';
import 'domain.dart';
import 'webview_page.dart';

class BrandMark extends StatelessWidget {
  final double size;
  const BrandMark({super.key, this.size = 44});
  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: const Color(0xFFFAF8EF),
      borderRadius: BorderRadius.circular(size * .3),
    ),
    child: CustomPaint(painter: _XLogoPainter()),
  );
}

/// xlib 的 X 形 logo（与桌面图标同款：米白底 + 深绿 X）。
class _XLogoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFF263822)
      ..style = PaintingStyle.fill;
    double sx(double x) => x / 108 * size.width;
    double sy(double y) => y / 108 * size.height;
    final left = Path()
      ..moveTo(sx(29), sy(28))
      ..lineTo(sx(43), sy(28))
      ..lineTo(sx(79), sy(80))
      ..lineTo(sx(65), sy(80))
      ..close();
    final right = Path()
      ..moveTo(sx(65), sy(28))
      ..lineTo(sx(79), sy(28))
      ..lineTo(sx(43), sy(80))
      ..lineTo(sx(29), sy(80))
      ..close();
    canvas.drawPath(left, paint);
    canvas.drawPath(right, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class Pill extends StatelessWidget {
  final String text;
  final Color? color;
  const Pill(this.text, {super.key, this.color});
  @override
  Widget build(BuildContext context) {
    final c = color ?? Theme.of(context).colorScheme.primary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: c.withValues(alpha: .09),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: c),
      ),
    );
  }
}

class BookCover extends StatelessWidget {
  final Book book;
  final double width, height;
  const BookCover(this.book, {super.key, this.width = 58, this.height = 84});
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 液态玻璃等渐变主题：无封面时的占位也做成半透明玻璃，不突兀。
    final glassy = theme.scaffoldBackgroundColor == Colors.transparent;
    final colors = [
      const Color(0xffd9e3d5),
      const Color(0xffeadaca),
      const Color(0xffd9dfec),
      const Color(0xffe4d9e8),
    ];
    final bg =
        colors[book.title.runes.fold<int>(0, (a, b) => a + b) % colors.length];
    Widget placeholder() => Container(
      decoration: glassy
          ? BoxDecoration(
              color: theme.colorScheme.surface.withValues(
                alpha: theme.brightness == Brightness.dark ? .12 : .20,
              ),
              border: Border.all(
                color: Colors.white.withValues(
                  alpha: theme.brightness == Brightness.dark ? .18 : .42,
                ),
              ),
              borderRadius: BorderRadius.circular(4),
            )
          : BoxDecoration(color: bg),
      padding: EdgeInsets.all(width * .12),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.menu_book_rounded,
            size: width * .29,
            color: glassy ? theme.colorScheme.primary : const Color(0xff536359),
          ),
          SizedBox(height: height * .08),
          Text(
            book.title,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: glassy
                  ? theme.colorScheme.onSurface
                  : const Color(0xff32483c),
              fontSize: width * .14,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
    final isbn = book.isbn.replaceAll(RegExp(r'[^0-9Xx]'), '');
    final fallbackCover = isbn.isEmpty
        ? ''
        : 'https://covers.openlibrary.org/isbn/$isbn-M.jpg?default=false';
    final hasRealCover = !isPlaceholderCoverUrl(book.cover);
    final decodeWidth = (width * MediaQuery.devicePixelRatioOf(context))
        .round()
        .clamp(120, 600);
    final primaryUrl = hasRealCover ? book.cover : fallbackCover;
    final secondaryUrl = hasRealCover ? fallbackCover : '';

    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(4),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: .08),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: primaryUrl.isEmpty
            ? placeholder()
            : _DiskCachedCover(
                primaryUrl: primaryUrl,
                fallbackUrl: secondaryUrl,
                decodeWidth: decodeWidth,
                placeholderBuilder: placeholder,
              ),
      ),
    );
  }
}

class _DiskCachedCover extends StatefulWidget {
  final String primaryUrl;
  final String fallbackUrl;
  final int decodeWidth;
  final Widget Function() placeholderBuilder;

  const _DiskCachedCover({
    required this.primaryUrl,
    required this.fallbackUrl,
    required this.decodeWidth,
    required this.placeholderBuilder,
  });

  @override
  State<_DiskCachedCover> createState() => _DiskCachedCoverState();
}

class _DiskCachedCoverState extends State<_DiskCachedCover> {
  File? _file;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(covariant _DiskCachedCover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.primaryUrl != widget.primaryUrl ||
        oldWidget.fallbackUrl != widget.fallbackUrl) {
      _resolve();
    }
  }

  void _resolve() {
    final cache = CoverDiskCache.instance;
    if (!cache.configured) {
      _file = null;
      return;
    }
    final hit = cache.peek(widget.primaryUrl) ??
        (widget.fallbackUrl.isNotEmpty ? cache.peek(widget.fallbackUrl) : null);
    _file = hit;
    if (hit != null) return;
    final gen = ++_generation;
    unawaited(() async {
      File? fetched = await cache.getOrFetch(widget.primaryUrl);
      if (fetched == null &&
          widget.fallbackUrl.isNotEmpty &&
          widget.fallbackUrl != widget.primaryUrl) {
        fetched = await cache.getOrFetch(widget.fallbackUrl);
      }
      if (!mounted || gen != _generation || fetched == null) return;
      setState(() => _file = fetched);
    }());
  }

  Widget _networkFallback(String url, {bool allowFallback = true}) =>
      Image.network(
        url,
        fit: BoxFit.cover,
        cacheWidth: widget.decodeWidth,
        headers: const {'User-Agent': 'Mozilla/5.0 z-lib-android'},
        errorBuilder: (_, e, s) =>
            allowFallback &&
                widget.fallbackUrl.isNotEmpty &&
                url != widget.fallbackUrl
            ? _networkFallback(widget.fallbackUrl, allowFallback: false)
            : widget.placeholderBuilder(),
        loadingBuilder: (context, child, event) =>
            event == null ? child : widget.placeholderBuilder(),
      );

  @override
  Widget build(BuildContext context) {
    if (!CoverDiskCache.instance.configured) {
      return _networkFallback(widget.primaryUrl);
    }
    final file = _file;
    if (file == null) return widget.placeholderBuilder();
    return Image.file(
      file,
      fit: BoxFit.cover,
      cacheWidth: widget.decodeWidth,
      errorBuilder: (_, e, s) => widget.placeholderBuilder(),
    );
  }
}

class BookTile extends StatelessWidget {
  final Book book;
  final VoidCallback onTap;
  final Widget? trailing;
  final bool showDownloadDate;
  final bool downloaded;
  const BookTile(
    this.book, {
    super.key,
    required this.onTap,
    this.trailing,
    this.showDownloadDate = false,
    this.downloaded = false,
  });

  String _downloadTimeLabel() {
    final raw = book.downloadedAt.trim();
    if (raw.isEmpty) return '下载时间未知';
    final time = book.localDownloadTime;
    if (time == null) return raw;
    String two(int value) => value.toString().padLeft(2, '0');
    return '${time.year}-${two(time.month)}-${two(time.day)} '
        '${two(time.hour)}:${two(time.minute)}';
  }

  @override
  Widget build(BuildContext context) => Card(
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(22),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            BookCover(book),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    book.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 5),
                  Text(
                    book.author.isEmpty ? '作者信息暂缺' : book.author,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      if (downloaded)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: Theme.of(context).colorScheme.primaryContainer,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.download_done_rounded,
                                size: 12,
                                color: Theme.of(context)
                                    .colorScheme
                                    .onPrimaryContainer,
                              ),
                              const SizedBox(width: 3),
                              Text(
                                '已下载',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onPrimaryContainer,
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (book.extension.isNotEmpty) Pill(book.extension),
                      if (book.size.isNotEmpty && book.size != '0 B')
                        Pill(book.size),
                      if (book.year.isNotEmpty) Pill(book.year),
                    ],
                  ),
                  if (showDownloadDate)
                    Padding(
                      padding: const EdgeInsets.only(top: 7),
                      child: Row(
                        children: [
                          Icon(
                            Icons.schedule_rounded,
                            size: 13,
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            '下载于 ${_downloadTimeLabel()}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  if (book.date.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        book.date,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                ],
              ),
            ),
            if (trailing != null) trailing!,
          ],
        ),
      ),
    ),
  );
}

class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title, message;
  final String? action;
  final VoidCallback? onAction;
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.action,
    this.onAction,
  });
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 30, vertical: 36),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.all(23),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.primary.withValues(alpha: .08),
            shape: BoxShape.circle,
          ),
          child: Icon(
            icon,
            size: 36,
            color: Theme.of(context).colorScheme.primary,
          ),
        ),
        const SizedBox(height: 20),
        Text(
          title,
          style: Theme.of(context).textTheme.titleLarge,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 9),
        Text(
          message,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
            height: 1.7,
          ),
        ),
        if (action != null) ...[
          const SizedBox(height: 22),
          FilledButton(onPressed: onAction, child: Text(action!)),
        ],
      ],
    ),
  );
}

Future<void> guarded(
  BuildContext context,
  Future<void> Function() action,
) async {
  try {
    await action();
  } catch (e) {
    if (context.mounted)
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e is ApiException ? e.message : '操作未完成：$e'),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }
}

Future<bool> showLogin(
  BuildContext context,
  ReaderController controller, {
  bool initialRegister = false,
}) async =>
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => LoginSheet(
        controller: controller,
        initialRegister: initialRegister,
      ),
    ) ??
    false;

class LoginSheet extends StatefulWidget {
  final ReaderController controller;
  final bool initialRegister;
  const LoginSheet({
    super.key,
    required this.controller,
    this.initialRegister = false,
  });
  @override
  State<LoginSheet> createState() => _LoginSheetState();
}

class _LoginSheetState extends State<LoginSheet> {
  final email = TextEditingController();
  final password = TextEditingController();
  final confirmPassword = TextEditingController();
  final nickname = TextEditingController();
  final form = GlobalKey<FormState>();
  late bool registerMode = widget.initialRegister;
  bool busy = false;
  bool obscure = true;
  bool obscureConfirm = true;
  String error = '';
  String notice = '';

  @override
  void dispose() {
    email.dispose();
    password.dispose();
    confirmPassword.dispose();
    nickname.dispose();
    super.dispose();
  }

  Future<void> _openInAppAuth(AuthWebMode mode) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = '';
    });
    try {
      await widget.controller.ensureRoute();
      final origin = widget.controller.activeOrigin;
      if (origin.isEmpty) throw const ApiException('当前暂无可用线路，请先切换线路');
      if (!mounted) return;
      final captured = await Navigator.of(context).push<Session>(
        MaterialPageRoute(
          builder: (_) => AuthWebViewPage(
            origin: origin,
            mode: mode,
            initialEmail: email.text.trim(),
            initialPassword: password.text,
            initialName: nickname.text.trim(),
            extraCookies: widget.controller.api.transport.cookies(origin),
          ),
        ),
      );
      if (captured != null && captured.valid) {
        await widget.controller.adoptSession(captured);
        widget.controller.say(
          mode == AuthWebMode.register ? '注册并登录成功' : '登录成功',
        );
        if (mounted) Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _showRecoverDialog() async {
    final sentMsg = await showDialog<String>(
      context: context,
      builder: (_) => _PasswordRecoveryDialog(
        controller: widget.controller,
        initialEmail: email.text.trim(),
      ),
    );
    if (sentMsg != null && sentMsg.isNotEmpty && mounted) {
      setState(() {
        error = '';
        notice = sentMsg;
      });
    }
  }

  Future<void> submit() async {
    if (busy || !form.currentState!.validate()) return;
    setState(() {
      busy = true;
      error = '';
      notice = '';
    });
    try {
      if (!registerMode) {
        await widget.controller.login(email.text, password.text);
        if (mounted) Navigator.pop(context, true);
      } else {
        final result = await widget.controller.register(
          email.text,
          password.text,
          name: nickname.text,
        );
        if (!mounted) return;
        if (result.signedIn) {
          widget.controller.say(
            result.message.isNotEmpty ? result.message : '注册成功，已自动登录',
          );
          Navigator.pop(context, true);
          return;
        }
        // 需要邮箱验证码或人机验证：直接无缝接力到应用内注册页，不跳外部浏览器。
        setState(() {
          busy = false;
          notice = result.message;
        });
        await _openInAppAuth(AuthWebMode.register);
      }
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SingleChildScrollView(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          24,
          4,
          24,
          24 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Form(
          key: form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const BrandMark(),
              const SizedBox(height: 14),
              Text(
                registerMode ? '创建 Z-Library 账户' : '欢迎来到 xlib',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 6),
              Text(
                registerMode
                    ? '直接在应用内注册，完成后自动登录并同步收藏'
                    : '使用你的 Z-Library 账户登录',
                style: TextStyle(color: colors.onSurfaceVariant),
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment<bool>(
                      value: false,
                      label: Text('登录'),
                      icon: Icon(Icons.login_rounded, size: 17),
                    ),
                    ButtonSegment<bool>(
                      value: true,
                      label: Text('注册'),
                      icon: Icon(Icons.person_add_alt_1_rounded, size: 17),
                    ),
                  ],
                  selected: {registerMode},
                  onSelectionChanged: busy
                      ? null
                      : (selection) => setState(() {
                            registerMode = selection.first;
                            error = '';
                            notice = '';
                          }),
                ),
              ),
              const SizedBox(height: 8),
              AnimatedBuilder(
                animation: widget.controller,
                builder: (context, _) => TextButton.icon(
                  onPressed: busy
                      ? null
                      : () => showRoutes(context, widget.controller),
                  icon: const Icon(Icons.lan_outlined, size: 17),
                  label: Text('当前线路：${widget.controller.host}'),
                ),
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: email,
                enabled: !busy,
                keyboardType: TextInputType.emailAddress,
                autofillHints: const [AutofillHints.email],
                decoration: const InputDecoration(
                  labelText: '邮箱',
                  prefixIcon: Icon(Icons.alternate_email),
                ),
                validator: (v) {
                  final text = (v ?? '').trim();
                  return text.contains('@') && text.contains('.')
                      ? null
                      : '请输入有效邮箱';
                },
              ),
              if (registerMode) ...[
                const SizedBox(height: 12),
                TextFormField(
                  controller: nickname,
                  enabled: !busy,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: '昵称（选填）',
                    hintText: '留空则默认使用邮箱前缀',
                    prefixIcon: Icon(Icons.badge_outlined),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              TextFormField(
                controller: password,
                enabled: !busy,
                obscureText: obscure,
                autofillHints: [
                  registerMode
                      ? AutofillHints.newPassword
                      : AutofillHints.password,
                ],
                onFieldSubmitted: (_) {
                  if (!registerMode) submit();
                },
                decoration: InputDecoration(
                  labelText: registerMode ? '设置密码（6–32 位）' : '密码',
                  prefixIcon: const Icon(Icons.lock_outline),
                  suffixIcon: IconButton(
                    tooltip: obscure ? '显示密码' : '隐藏密码',
                    onPressed: () => setState(() => obscure = !obscure),
                    icon: Icon(
                      obscure
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                    ),
                  ),
                ),
                validator: (v) {
                  final value = v ?? '';
                  if (value.isEmpty) return '请输入密码';
                  if (registerMode && (value.length < 6 || value.length > 32)) {
                    return '密码长度需在 6–32 位之间';
                  }
                  return null;
                },
              ),
              if (registerMode) ...[
                const SizedBox(height: 12),
                TextFormField(
                  controller: confirmPassword,
                  enabled: !busy,
                  obscureText: obscureConfirm,
                  onFieldSubmitted: (_) => submit(),
                  decoration: InputDecoration(
                    labelText: '确认密码',
                    prefixIcon: const Icon(Icons.lock_reset_outlined),
                    suffixIcon: IconButton(
                      tooltip: obscureConfirm ? '显示密码' : '隐藏密码',
                      onPressed: () =>
                          setState(() => obscureConfirm = !obscureConfirm),
                      icon: Icon(
                        obscureConfirm
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                      ),
                    ),
                  ),
                  validator: (v) =>
                      v == password.text ? null : '两次输入的密码不一致',
                ),
              ],
              if (!registerMode)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      TextButton(
                        onPressed: busy ? null : _showRecoverDialog,
                        child: const Text('忘记密码？'),
                      ),
                      TextButton(
                        onPressed: busy
                            ? null
                            : () => _openInAppAuth(AuthWebMode.login),
                        child: const Text('应用内网页登录'),
                      ),
                    ],
                  ),
                ),
              if (notice.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: colors.primaryContainer.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      notice,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: colors.onSurface,
                          ),
                    ),
                  ),
                ),
              if (error.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Text(
                    error,
                    style: TextStyle(color: colors.error),
                  ),
                ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: busy ? null : submit,
                  child: busy
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(registerMode ? '立即注册' : '登录并开始找书'),
                ),
              ),
              const SizedBox(height: 10),
              if (registerMode)
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: busy
                        ? null
                        : () => _openInAppAuth(AuthWebMode.register),
                    icon: const Icon(Icons.verified_user_outlined, size: 18),
                    label: const Text('应用内网页注册（含邮箱验证）'),
                  ),
                )
              else
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: busy
                        ? null
                        : () => setState(() {
                              registerMode = true;
                              error = '';
                              notice = '';
                            }),
                    icon: const Icon(Icons.person_add_alt_1_rounded),
                    label: const Text('没有账户？应用内注册'),
                  ),
                ),
              const SizedBox(height: 10),
              Text(
                '密码不会保存；登录凭据保存在本机应用数据中。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PasswordRecoveryDialog extends StatefulWidget {
  final ReaderController controller;
  final String initialEmail;
  const _PasswordRecoveryDialog({
    required this.controller,
    required this.initialEmail,
  });
  @override
  State<_PasswordRecoveryDialog> createState() =>
      _PasswordRecoveryDialogState();
}

class _PasswordRecoveryDialogState extends State<_PasswordRecoveryDialog> {
  late final TextEditingController _email = TextEditingController(
    text: widget.initialEmail,
  );
  bool _sending = false;
  String _error = '';

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final addr = _email.text.trim();
    if (!addr.contains('@') || !addr.contains('.')) {
      setState(() => _error = '请输入有效邮箱');
      return;
    }
    setState(() {
      _sending = true;
      _error = '';
    });
    try {
      final msg = await widget.controller.recoverPassword(addr);
      if (mounted) Navigator.pop(context, msg);
    } catch (e) {
      if (mounted) {
        setState(() {
          _sending = false;
          _error = '$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('找回密码'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('输入注册邮箱，Z-Library 会发送重置密码链接到你的邮箱。'),
        const SizedBox(height: 12),
        TextField(
          controller: _email,
          enabled: !_sending,
          keyboardType: TextInputType.emailAddress,
          onSubmitted: (_) => _send(),
          decoration: const InputDecoration(
            labelText: '注册邮箱',
            prefixIcon: Icon(Icons.alternate_email),
          ),
        ),
        if (_error.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(
            _error,
            style: TextStyle(
              color: Theme.of(context).colorScheme.error,
              fontSize: 13,
            ),
          ),
        ],
      ],
    ),
    actions: [
      TextButton(
        onPressed: _sending ? null : () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: _sending ? null : _send,
        child: _sending
            ? const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Text('发送重置邮件'),
      ),
    ],
  );
}

Future<bool> _routeConfirmation(
  BuildContext context,
  String title,
  Widget content,
  String action,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(title),
        content: content,
        scrollable: true,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

Future<void> _migrateRoutes(
  BuildContext context,
  ReaderController c,
  String action,
) async {
  final accountId = c.session?.userId;
  if (accountId == null) throw const ApiException('请先登录，再迁移账号线路');
  if (action == 'export') {
    final payload = c.routeTransferCode();
    await Clipboard.setData(ClipboardData(text: payload));
    c.say('线路迁移码已复制，可发送到新设备');
    return;
  }
  if (action == 'backup') {
    if (c.api.customOrigins.isEmpty) throw const ApiException('当前没有可备份的自定义线路');
    final ok = await _routeConfirmation(
      context,
      '备份线路到账号',
      Text(
        '将 ${c.api.customOrigins.length} 条自定义线路的地址保存为这个账号的私有书单。换设备后，登录同一账号，选择「从账号恢复」。',
      ),
      '备份',
    );
    if (!ok || !context.mounted || c.session?.userId != accountId) return;
    await c.backupCustomRoutes();
    c.say('线路已备份到账号');
    return;
  }
  final List<String> origins;
  if (action == 'import') {
    final data = await Clipboard.getData('text/plain');
    if (data?.text?.trim().isEmpty ?? true)
      throw const ApiException('请先复制旧设备生成的线路迁移码');
    origins = c.decodeRouteBackup(data!.text!);
  } else {
    origins = await c.fetchRouteBackup();
  }
  if (!context.mounted || c.session?.userId != accountId) return;
  final added = origins.where((o) => !c.api.customOrigins.contains(o)).toList();
  if (added.isEmpty) {
    c.say('备份中的线路已全部保存在本机');
    return;
  }
  final ok = await _routeConfirmation(
    context,
    '恢复 ${added.length} 条线路',
    Text('以下线路将加入本机，已有线路会保留。仅恢复你信任的地址，连接时会使用账号凭据。\n\n${added.join('\n')}'),
    '合并到本机',
  );
  if (!ok || !context.mounted) return;
  final count = await c.importCustomRoutes(added, accountId);
  c.say('已恢复 $count 条自定义线路');
}

Future<void> _showProxyDialog(BuildContext context, ReaderController c) async {
  var selectedMode = c.proxyMode;
  final textController = TextEditingController(text: c.customProxy);
  try {
    final result = await showDialog<({String mode, String custom})>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (dialog, setState) => AlertDialog(
          title: const Text('网络代理设置'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SegmentedButton<String>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: 'system', label: Text('跟随系统')),
                    ButtonSegment(value: 'custom', label: Text('手动代理')),
                    ButtonSegment(value: 'direct', label: Text('直连')),
                  ],
                  selected: {selectedMode},
                  onSelectionChanged: (value) =>
                      setState(() => selectedMode = value.first),
                ),
                const SizedBox(height: 12),
                Text(
                  switch (selectedMode) {
                    'direct' => '强制忽略系统代理，全部请求直接连接。',
                    'custom' =>
                      '全局请求（选线、搜书、封面、下载）均走此 HTTP 代理。',
                    _ =>
                      c.detectedSystemProxy.isEmpty
                          ? '默认自动跟随系统代理（当前未检测到系统代理）。'
                          : '已自动检测到系统代理：${c.detectedSystemProxy}',
                  },
                  style: Theme.of(dialog).textTheme.bodySmall,
                ),
                if (selectedMode == 'custom') ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: textController,
                    autofocus: true,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(
                      labelText: 'HTTP 代理地址',
                      hintText: '127.0.0.1:7890',
                      helperText: '格式：主机:端口（例如 127.0.0.1:7890）',
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, (
                mode: selectedMode,
                custom: textController.text,
              )),
              child: const Text('保存并重测'),
            ),
          ],
        ),
      ),
    );
    if (result != null && context.mounted) {
      await guarded(
        context,
        () => c.setProxySettings(mode: result.mode, custom: result.custom),
      );
    }
  } finally {
    textController.dispose();
  }
}

Widget _routeBadge(
  BuildContext context,
  String label, {
  required Color background,
  required Color foreground,
}) => Container(
  margin: const EdgeInsets.only(left: 6),
  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
  decoration: BoxDecoration(
    color: background,
    borderRadius: BorderRadius.circular(6),
  ),
  child: Text(
    label,
    style: TextStyle(
      fontSize: 10,
      fontWeight: FontWeight.w600,
      color: foreground,
    ),
  ),
);

Widget _buildRouteCard(BuildContext context, ReaderController c, RouteInfo r) {
  final scheme = Theme.of(context).colorScheme;
  final chosen = c.activeOrigin == r.effectiveOrigin;
  final cooling = r.coolingDown;
  final color = r.availableNow
      ? scheme.primary
      : cooling
      ? scheme.tertiary
      : r.status == RouteStatus.failed ||
            r.status == RouteStatus.blocked ||
            r.status == RouteStatus.timeout
      ? scheme.error
      : scheme.outline;
  final subtitle = cooling
      ? '${r.detail} · 约 ${r.cooldownRemainingSeconds} 秒后恢复'
      : r.detail;
  final isCustom = c.api.customOrigins.contains(r.origin);
  final resolvedHost = r.resolvedOrigin != null
      ? Uri.parse(r.resolvedOrigin!).host
      : r.host;
  final isPersonal =
      personalHosts.contains(r.host) || personalHosts.contains(resolvedHost);
  final isRemote =
      !isPersonal &&
      !isCustom &&
      !knownHosts.contains(r.host) &&
      remoteHosts.contains(r.host);

  return Card(
    child: ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
      leading: r.status == RouteStatus.testing
          ? const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(
              r.availableNow
                  ? Icons.check_circle_outline
                  : cooling
                  ? Icons.pause_circle_outline
                  : Icons.language_rounded,
              color: color,
            ),
      title: Row(
        children: [
          Flexible(
            child: Text(
              Uri.parse(
                isCustom
                    ? r.origin
                    : (r.usable ? r.effectiveOrigin : r.origin),
              ).authority,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          if (isPersonal)
            _routeBadge(
              context,
              '专属',
              background: scheme.primaryContainer,
              foreground: scheme.onPrimaryContainer,
            ),
          if (isRemote)
            _routeBadge(
              context,
              '云端',
              background: scheme.secondaryContainer,
              foreground: scheme.onSecondaryContainer,
            ),
          if (isCustom)
            _routeBadge(
              context,
              '自定义',
              background: scheme.tertiaryContainer,
              foreground: scheme.onTertiaryContainer,
            ),
        ],
      ),
      subtitle: Text(
        subtitle,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 12, color: color),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (chosen) Icon(Icons.check_rounded, color: color),
              if (r.usable)
                Text(
                  '${r.milliseconds} ms',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
            ],
          ),
          if (isCustom)
            IconButton(
              tooltip: '删除自定义线路',
              icon: const Icon(Icons.delete_outline),
              onPressed: c.probing
                  ? null
                  : () => guarded(context, () async {
                      final ok = await _routeConfirmation(
                        context,
                        '删除本机线路',
                        Text('从此设备移除 ${r.origin}？'),
                        '删除',
                      );
                      if (ok) await c.deleteCustomRoute(r.origin);
                    }),
            ),
        ],
      ),
      onTap: r.status == RouteStatus.testing
          ? null
          : () => guarded(context, () async {
              await c.selectRoute(r);
              if (context.mounted) Navigator.pop(context);
            }),
    ),
  );
}

Future<void> showRoutes(
  BuildContext context,
  ReaderController c,
) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (context) => FractionallySizedBox(
    heightFactor: .9,
    child: AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        final activeRoutes = c.routes
            .where(
              (r) =>
                  r.usable ||
                  r.status == RouteStatus.testing ||
                  r.status == RouteStatus.waiting,
            )
            .toList();
        final failedRoutes = c.routes
            .where(
              (r) =>
                  !r.usable &&
                  r.status != RouteStatus.testing &&
                  r.status != RouteStatus.waiting,
            )
            .toList();
        final scheme = Theme.of(context).colorScheme;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '选择连接线路',
                          style: Theme.of(context).textTheme.headlineSmall,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          c.probing
                              ? '正在并发竞速检测并同步云端线路…'
                              : c.healthyCount > c.availableRouteCount
                              ? '${c.availableRouteCount} 条立即可用 · ${c.healthyCount - c.availableRouteCount} 条波动暂避中'
                              : '${c.healthyCount} 条可用 · 失败自动暂避并切换',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  if (c.healthyCount > 1)
                    IconButton(
                      tooltip: '换一条可用线路',
                      icon: const Icon(Icons.swap_horiz_rounded),
                      onPressed: c.probing
                          ? null
                          : () => guarded(context, () async {
                              await c.switchToNextRoute();
                            }),
                    ),
                  IconButton(
                    tooltip: '添加线路（支持批量）',
                    icon: const Icon(Icons.add_rounded),
                    onPressed: () async {
                      var input = '';
                      final value = await showDialog<String>(
                        context: context,
                        builder: (dialog) => AlertDialog(
                          title: const Text('添加自定义线路'),
                          content: TextField(
                            autofocus: true,
                            minLines: 1,
                            maxLines: 4,
                            keyboardType: TextInputType.multiline,
                            decoration: const InputDecoration(
                              labelText: 'HTTPS 域名（可每行一条）',
                              hintText: 'z-lib.fm\nhttps://example.org',
                              helperText: '支持一次粘贴多条域名；仅添加你信任的站点。',
                              helperMaxLines: 2,
                            ),
                            onChanged: (value) => input = value,
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(dialog),
                              child: const Text('取消'),
                            ),
                            FilledButton(
                              onPressed: () => Navigator.pop(dialog, input),
                              child: const Text('添加并检测'),
                            ),
                          ],
                        ),
                      );
                      if (value != null && context.mounted) {
                        await guarded(context, () async {
                          final added = await c.addRoutesBatch(value);
                          c.say('已添加 $added 条自定义线路');
                        });
                      }
                    },
                  ),
                  PopupMenuButton<String>(
                    tooltip: '线路迁移与更多',
                    icon: const Icon(Icons.import_export),
                    enabled: !c.migratingRoutes,
                    onSelected: (action) {
                      if (action == 'proxy') {
                        _showProxyDialog(context, c);
                        return;
                      }
                      guarded(
                        context,
                        () => _migrateRoutes(context, c, action),
                      );
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'backup', child: Text('备份到账号')),
                      PopupMenuItem(value: 'restore', child: Text('从账号恢复')),
                      PopupMenuDivider(),
                      PopupMenuItem(value: 'export', child: Text('复制线路迁移码')),
                      PopupMenuItem(value: 'import', child: Text('从剪贴板导入')),
                      PopupMenuDivider(),
                      PopupMenuItem(value: 'proxy', child: Text('网络代理设置')),
                    ],
                  ),
                  IconButton(
                    tooltip: '重新检测',
                    onPressed: c.probing ? null : () => c.probeRoutes(),
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: SegmentedButton<bool>(
                expandedInsets: EdgeInsets.zero,
                segments: const [
                  ButtonSegment(
                    value: true,
                    label: Text('自动选择'),
                    icon: Icon(Icons.auto_awesome_outlined),
                  ),
                  ButtonSegment(
                    value: false,
                    label: Text('手动选择'),
                    icon: Icon(Icons.touch_app_outlined),
                  ),
                ],
                selected: {c.automatic},
                onSelectionChanged: (value) =>
                    guarded(context, () => c.setAutomatic(value.first)),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 14),
              child: Text(
                c.automatic
                    ? '优先使用个人专属域名与稳定线路，波动失败时自动暂避并切换；全部不可用时会自动重测。'
                    : '点击下方线路固定使用；若该线路暂时断连仍会自动尝试备用线路。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            if (c.probing) const LinearProgressIndicator(minHeight: 2),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: [
                  for (final r in activeRoutes) ...[
                    _buildRouteCard(context, c, r),
                    const SizedBox(height: 8),
                  ],
                  if (activeRoutes.isEmpty && !c.probing)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          '当前没有连通的线路，请检查网络或切换 Wi-Fi / 移动网络后点右上角重新检测。',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    ),
                  if (failedRoutes.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    ExpansionTile(
                      tilePadding: const EdgeInsets.symmetric(horizontal: 8),
                      initiallyExpanded: activeRoutes.isEmpty,
                      title: Text(
                        '不可用线路（${failedRoutes.length} 条）',
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      children: [
                        for (final r in failedRoutes) ...[
                          _buildRouteCard(context, c, r),
                          const SizedBox(height: 8),
                        ],
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        );
      },
    ),
  ),
);

/// 列表下滑后浮现的「搜索 + 回到顶部」按钮组。
///
/// 页面滑到深处时，顶部入口和搜索入口都够不着，这两个按钮负责把它们拉回来。
/// [tag] 用来区分不同页面的 heroTag，避免同一屏出现两个 FAB 时冲突。
class ScrollQuickActions extends StatelessWidget {
  final bool visible;
  final String tag;
  final VoidCallback onTop;
  final VoidCallback? onSearch;
  const ScrollQuickActions({
    super.key,
    required this.visible,
    required this.tag,
    required this.onTop,
    this.onSearch,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return AnimatedSlide(
      offset: visible ? Offset.zero : const Offset(0, .35),
      duration: uiDuration(180),
      curve: Curves.easeOut,
      child: AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: uiDuration(180),
        child: IgnorePointer(
          ignoring: !visible,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (onSearch != null) ...[
                FloatingActionButton.small(
                  heroTag: '$tag-search',
                  tooltip: '搜索',
                  onPressed: onSearch,
                  backgroundColor: colors.primaryContainer,
                  foregroundColor: colors.onPrimaryContainer,
                  child: const Icon(Icons.search, size: 20),
                ),
                const SizedBox(height: 10),
              ],
              FloatingActionButton.small(
                heroTag: '$tag-top',
                tooltip: '回到顶部',
                onPressed: onTop,
                backgroundColor: colors.surfaceContainerHighest,
                foregroundColor: colors.onSurfaceVariant,
                child: const Icon(Icons.arrow_upward, size: 20),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
