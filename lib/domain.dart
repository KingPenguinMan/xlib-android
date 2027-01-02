import 'package:html/parser.dart' as html;

const knownHosts = <String>[
  'zlib.bz',
  'z-library.im',
  'z-library.website',
  'z-library.qa',
  'libb.la',
  'z-library.la',
  'library-access.sk',
  'z-lib.by',
  'z-library.sk',
  'z-lib.gd',
  'z-lib.gl',
  'z-library.ec',
  'article.sk',
  'articles.sk',
  '1lib.sk',
  'z-lib.fm',
  'z-lib.sk',
  'zliba.ru',
];

/// Additional active domains reported by the trusted API domain endpoint.
final Set<String> discoveredHosts = <String>{};

/// 当前账号的 Z-Library 个人专属抗封域名（登录后收割，退出即清）。
final Set<String> personalHosts = <String>{};

/// 云端动态线路清单（routes.json）下发的域名，免发版热更新。
final Set<String> remoteHosts = <String>{};

/// 补丁下发的线路域名（运行时生效，不写进代码；卸载补丁即失效）。
final Set<String> patchHosts = <String>{};

const routeBackupPrefix = 'xlib 线路备份 · ';

bool trustedOrigin(Uri uri, [Set<String> customOrigins = const {}]) =>
    uri.scheme == 'https' &&
    uri.host.isNotEmpty &&
    uri.userInfo.isEmpty &&
    (customOrigins.contains(uri.origin) ||
        ((uri.port == 0 || uri.port == 443) &&
            (knownHosts.contains(uri.host) ||
                discoveredHosts.contains(uri.host) ||
                personalHosts.contains(uri.host) ||
                remoteHosts.contains(uri.host) ||
                patchHosts.contains(uri.host) ||
                knownHosts.any(
                  (host) =>
                      host != 'z-lib.by' &&
                      host != 'z-library.sk' &&
                      uri.host.endsWith('.$host'),
                ) ||
                patchHosts.any(
                  (host) => host.isNotEmpty && uri.host.endsWith('.$host'),
                ))));

String textValue(dynamic value) => value == null ? '' : '$value';
int intValue(dynamic value, [int fallback = 0]) =>
    int.tryParse(textValue(value)) ?? fallback;
String plainText(dynamic value) =>
    html
        .parseFragment(textValue(value).replaceAll(RegExp(r'<br\s*/?>'), '\n'))
        .text
        ?.trim() ??
    '';
String fileSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

String safeFileName(String title, String extension) {
  var name = title.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_').trim();
  if (name.isEmpty) name = '未命名图书';
  if (name.runes.length > 90) name = String.fromCharCodes(name.runes.take(90));
  final ext = extension.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');
  return '$name.${ext.isEmpty ? 'bin' : ext}';
}

/// 识别 Z-Library 返回的默认「无封面」占位图 URL（如 `/img/cover-not-exists.png`），
/// 避免把灰底英文占位图当成真封面显示，从而触发 ISBN 兜底或内置书名封面卡片。
bool isPlaceholderCoverUrl(String url) {
  final lower = url.trim().toLowerCase();
  if (lower.isEmpty) return true;
  return lower.contains('cover-not-exists') ||
      lower.contains('cover_not_exists') ||
      lower.contains('cover-not-available') ||
      lower.contains('cover_not_available') ||
      lower.contains('no-cover') ||
      lower.contains('no_cover') ||
      lower.contains('nocover') ||
      lower.contains('default-cover') ||
      lower.contains('default_cover') ||
      lower.endsWith('/img/cover.png') ||
      lower.endsWith('/img/cover.jpg');
}

class Book {
  final String id,
      hash,
      title,
      author,
      cover,
      extension,
      size,
      year,
      language,
      publisher,
      isbn,
      description,
      date,
      downloadedAt,
      downloadPath,
      authorProfile,
      reviewJson;
  final double rating;
  final int ratingCount;

  /// 文字评论条数（官方页面的 Comments N）。
  final int commentCount;
  DateTime? get localDownloadTime {
    final raw = downloadedAt.trim();
    final timestamp = int.tryParse(raw);
    if (timestamp == null) {
      final normalized = raw
          .replaceAll('/', '-')
          .replaceFirst(RegExp(r'\s+'), 'T');
      final parsed = DateTime.tryParse(normalized);
      if (parsed == null) return null;
      if (parsed.isUtc || !normalized.contains('T')) return parsed.toLocal();
      // History mirrors may omit the UTC suffix on a server timestamp.
      return DateTime.tryParse('${normalized}Z')?.toLocal();
    }
    final millis = timestamp.abs() < 100000000000
        ? timestamp * 1000
        : timestamp;
    return millis.abs() > 8640000000000000
        ? null
        : DateTime.fromMillisecondsSinceEpoch(millis);
  }

  const Book({
    required this.id,
    required this.hash,
    required this.title,
    this.author = '',
    this.cover = '',
    this.extension = '',
    this.size = '',
    this.year = '',
    this.language = '',
    this.publisher = '',
    this.isbn = '',
    this.description = '',
    this.date = '',
    this.downloadedAt = '',
    this.downloadPath = '',
    this.authorProfile = '',
    this.rating = 0.0,
    this.ratingCount = 0,
    this.commentCount = 0,
    this.reviewJson = '',
  });
  String get ref => '$id:$hash';
  bool get downloadable => id.isNotEmpty && hash.isNotEmpty;
  Book withCover(String value) => Book(
    id: id,
    hash: hash,
    title: title,
    author: author,
    cover: value,
    extension: extension,
    size: size,
    year: year,
    language: language,
    publisher: publisher,
    isbn: isbn,
    description: description,
    date: date,
    downloadedAt: downloadedAt,
    downloadPath: downloadPath,
    authorProfile: authorProfile,
    rating: rating,
    ratingCount: ratingCount,
    commentCount: commentCount,
    reviewJson: reviewJson,
  );
  factory Book.fromJson(Map<String, dynamic> j) => Book(
    id: textValue(j['id']),
    hash: textValue(j['hash']),
    title: plainText(j['title']).isEmpty ? '未命名图书' : plainText(j['title']),
    author: plainText(j['author']),
    cover: textValue(
      j['cover'] ??
          j['cover_url'] ??
          j['coverUrl'] ??
          j['image'] ??
          j['image_url'] ??
          j['imageUrl'],
    ),
    extension: textValue(j['extension']).toUpperCase(),
    size: textValue(j['filesizeString']).isNotEmpty
        ? textValue(j['filesizeString'])
        : fileSize(intValue(j['filesize'])),
    year: textValue(j['year']),
    language: textValue(j['language']),
    publisher: plainText(j['publisher']),
    isbn: textValue(j['identifier'] ?? j['isbn']),
    description: plainText(j['description']),
    date: textValue(j['date']),
    // The history endpoint calls the download timestamp `date` on some
    // mirrors, while newer mirrors use `downloaded_at`.
    downloadedAt: textValue(
      j['downloaded_at'] ??
          j['downloadedAt'] ??
          j['download_date'] ??
          j['date_download'] ??
          j['dateDownload'] ??
          j['date'],
    ),
    downloadPath: textValue(j['downloadPath']),
    authorProfile: textValue(j['authorProfile']),
    rating: (j['rating'] is num)
        ? (j['rating'] as num).toDouble()
        : double.tryParse(textValue(j['rating'])) ?? 0.0,
    ratingCount: intValue(j['ratingCount']),
    commentCount: intValue(j['commentCount'] ?? j['comments_count']),
    reviewJson: textValue(j['reviewJson']),
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'hash': hash,
    'title': title,
    'author': author,
    'cover': cover,
    'extension': extension,
    'filesizeString': size,
    'year': year,
    'language': language,
    'publisher': publisher,
    'identifier': isbn,
    'description': description,
    'date': date,
    'downloaded_at': downloadedAt,
    'downloadPath': downloadPath,
    'authorProfile': authorProfile,
    'rating': rating,
    'ratingCount': ratingCount,
    'commentCount': commentCount,
    'reviewJson': reviewJson,
  };
}

/// 线路官方分类树里的一个节点。
class ZlibCategory {
  final int id;
  final String name;
  const ZlibCategory(this.id, this.name);
}

class BookPage {
  final List<Book> books;
  final int page, totalPages;
  const BookPage(this.books, this.page, this.totalPages);
  factory BookPage.fromJson(Map<String, dynamic> j, int requested) {
    final p = j['pagination'] is Map ? j['pagination'] as Map : j;
    final rawBooks = (j['books'] ?? j['data'] ?? j['items']) as List? ?? [];
    final books = rawBooks
        .whereType<Map>()
        .map((b) => Book.fromJson(Map<String, dynamic>.from(b)))
        .toList();
    final currentRaw = intValue(
      p['current'] ?? p['current_page'] ?? p['currentPage'] ?? p['page'],
      requested,
    );
    final current = currentRaw > 0 ? currentRaw : requested;
    var total = intValue(
      p['total_pages'] ??
          p['totalPages'] ??
          p['pages'] ??
          p['last_page'] ??
          p['lastPage'],
    );
    if (total <= 0) {
      final totalItems = intValue(
        p['total_items'] ??
            p['totalItems'] ??
            p['total_count'] ??
            p['totalCount'] ??
            p['total'],
      );
      final limit = intValue(
        p['limit'] ?? p['per_page'] ?? p['perPage'] ?? p['page_size'],
      );
      if (totalItems > 0) {
        final pageSize = limit > 0
            ? limit
            : (books.isNotEmpty ? books.length : 0);
        if (pageSize > 0) {
          total = (totalItems + pageSize - 1) ~/ pageSize;
        }
      }
    }
    final next = intValue(p['next'] ?? p['next_page'] ?? p['nextPage']);
    if (next > current && next > total) {
      total = next;
    }
    final hasNext =
        p['has_next'] == true ||
        p['hasNext'] == true ||
        p['has_more'] == true ||
        p['hasMore'] == true;
    if (hasNext && total <= current) {
      total = current + 1;
    }
    return BookPage(books, current, total);
  }
}

class Session {
  final String userId, userKey, email;
  const Session(this.userId, this.userKey, this.email);
  bool get valid => userId.isNotEmpty && userKey.isNotEmpty;
  Map<String, dynamic> toJson() => {
    'userId': userId,
    'userKey': userKey,
    'email': email,
  };
  factory Session.fromJson(Map<String, dynamic> j) => Session(
    textValue(j['userId']),
    textValue(j['userKey']),
    textValue(j['email']),
  );
}

enum RouteStatus { waiting, testing, healthy, blocked, timeout, failed }

class RouteInfo {
  final String origin;
  RouteStatus status;
  String detail;
  int milliseconds;
  String? resolvedOrigin;
  int failureCount;
  DateTime? cooldownUntil;
  RouteInfo(
    this.origin, {
    this.status = RouteStatus.waiting,
    this.detail = '尚未检测',
    this.milliseconds = 0,
    this.resolvedOrigin,
    this.failureCount = 0,
    this.cooldownUntil,
  });
  String get host => Uri.parse(origin).host;
  bool get usable => status == RouteStatus.healthy;
  String get effectiveOrigin => resolvedOrigin ?? origin;
  bool get coolingDown =>
      cooldownUntil != null && DateTime.now().isBefore(cooldownUntil!);
  int get cooldownRemainingSeconds => coolingDown
      ? cooldownUntil!.difference(DateTime.now()).inSeconds.clamp(1, 3600)
      : 0;
  bool get availableNow => usable && !coolingDown;

  void markSuccess(int elapsedMs) {
    failureCount = 0;
    cooldownUntil = null;
    status = RouteStatus.healthy;
    detail = '可连接';
    if (elapsedMs > 0) {
      milliseconds = milliseconds > 0
          ? (milliseconds * 0.6 + elapsedMs * 0.4).round()
          : elapsedMs;
    }
  }

  void markFailure(String reason) {
    failureCount++;
    final seconds = switch (failureCount) {
      1 => 30,
      2 => 120,
      _ => 300,
    };
    cooldownUntil = DateTime.now().add(Duration(seconds: seconds));
    final brief = reason.length > 36 ? '${reason.substring(0, 36)}…' : reason;
    detail = '暂避中（$brief）';
  }
}

class DownloadRecord {
  final String id, title, status, uri, error, fileName;
  final int received, total, created;
  final Book book;
  const DownloadRecord({
    required this.id,
    required this.title,
    required this.status,
    required this.uri,
    required this.error,
    required this.fileName,
    required this.received,
    required this.total,
    required this.created,
    required this.book,
  });
  bool get active => status == 'running' || status == 'queued';
  bool get complete => status == 'complete';
  double? get progress =>
      total > 0 ? (received / total).clamp(0, 1).toDouble() : null;
  factory DownloadRecord.fromJson(Map<String, dynamic> j) => DownloadRecord(
    id: textValue(j['id']),
    title: textValue(j['title']),
    status: textValue(j['status']),
    uri: textValue(j['uri']),
    error: textValue(j['error']),
    fileName: textValue(j['fileName']),
    received: intValue(j['received']),
    total: intValue(j['total']),
    created: intValue(j['created']),
    book: Book.fromJson(Map<String, dynamic>.from(j['book'] as Map? ?? {})),
  );
}

/// 社区书单里的一个列表（标题 + ID + 详情路径 + 描述）。
class Booklist {
  final String id;
  final String title;
  final String href;
  final String description;
  final int quantity;
  final bool isFavorite;
  final String author;
  final String authorProfile;
  final String views;
  final int comments;
  final List<String> covers;
  const Booklist({
    required this.id,
    required this.title,
    this.href = '',
    this.description = '',
    this.quantity = 0,
    this.isFavorite = false,
    this.author = '',
    this.authorProfile = '',
    this.views = '',
    this.comments = 0,
    this.covers = const [],
  });
}

/// 书单列表的一页。
class BooklistPage {
  final List<Booklist> lists;
  final int page;
  final int totalPages;
  const BooklistPage(this.lists, this.page, this.totalPages);
}
