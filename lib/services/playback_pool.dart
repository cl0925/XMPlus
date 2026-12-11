// 会员播放池：只为「取会员音频地址」提供第三方 Cookie，不参与账号会话。
// 历史、收藏、订阅、听时上报仍走本机登录账号。
// 源地址可改、可保存；总开关关闭后完全回到账号默认取地址流程。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../models/xmly_models.dart';
import 'app_log.dart';

class PlaybackPool extends ChangeNotifier {
  PlaybackPool._();

  static final PlaybackPool instance = PlaybackPool._();

  /// 默认的第三方会员 Cookie 分发地址，可在设置页替换。
  static const defaultEndpoint =
      'https://raw.githubusercontent.com/WeiGiegie/666/main/xmly_data.json';

  /// 自动刷新周期。
  static const refreshInterval = Duration(minutes: 30);

  /// 两次拉取的最小间隔，避免播放失败时打爆远端。
  static const _minInterval = Duration(seconds: 60);

  static const _cacheName = 'playback-pool.json';

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 15),
      followRedirects: true,
      maxRedirects: 3,
    ),
  );

  Credentials? _credentials;
  String? _rawCookie;
  DateTime? _vipExpiry;
  DateTime? _fetchedAt;
  DateTime? _lastAttempt;
  Timer? _timer;
  File? _cacheFile;
  bool _loading = false;
  bool _enabled = true;
  String _status = '未加载';
  String _endpoint = defaultEndpoint;

  /// 关闭后所有取地址请求回到本机账号，凭据一律视为不可用。
  bool get enabled => _enabled;

  Credentials? get credentials => _enabled ? _credentials : null;

  bool get available => _enabled && _credentials != null;

  String get status => _status;

  String get endpoint => _endpoint;

  bool get loading => _loading;

  DateTime? get vipExpiry => _vipExpiry;

  DateTime? get fetchedAt => _fetchedAt;

  /// 发卡方原始 Cookie：保留 channel/impl，避免被本机重组格式覆盖。
  String? cookieFor(Credentials value) {
    if (!_enabled) return null;
    final raw = _rawCookie;
    if (raw == null || !identical(value, _credentials)) return null;
    return raw;
  }

  /// 启动时调用：先读本地缓存，再后台拉取，之后每 [refreshInterval] 刷新一次。
  Future<void> start({
    String? cacheDirectory,
    String? endpoint,
    bool? enabled,
  }) async {
    AppLog.instance.trace("lib/services/playback_pool.dart::PlaybackPool.start");

    if (endpoint != null && endpoint.trim().isNotEmpty) {
      _endpoint = endpoint.trim();
    }
    if (enabled != null) _enabled = enabled;
    if (cacheDirectory != null) {
      _cacheFile = File(p.join(cacheDirectory, _cacheName));
      await _loadCache();
    }
    _restartTimer();
    if (_enabled) unawaited(refresh());
    notifyListeners();
  }

  void stop() {
    AppLog.instance.trace("lib/services/playback_pool.dart::PlaybackPool.stop");

    _timer?.cancel();
    _timer = null;
  }

  /// 设置页总开关。
  void setEnabled(bool value) {
    AppLog.instance.trace(
      "lib/services/playback_pool.dart::PlaybackPool.setEnabled",
    );

    if (_enabled == value) return;
    _enabled = value;
    if (value) {
      _status = '已启用，正在拉取…';
      _lastAttempt = null;
      _restartTimer();
      unawaited(refresh(force: true));
    } else {
      _timer?.cancel();
      _timer = null;
      _status = '已关闭，播放走账号默认取地址';
    }
    notifyListeners();
  }

  void _restartTimer() {
    _timer?.cancel();
    _timer = null;
    if (!_enabled) return;
    _timer = Timer.periodic(refreshInterval, (_) => unawaited(refresh()));
  }

  /// 设置页保存后调用：换源并立即拉一次。
  Future<String?> applyEndpoint(String url) async {
    AppLog.instance.trace(
      "lib/services/playback_pool.dart::PlaybackPool.applyEndpoint",
    );

    final value = url.trim();
    final uri = Uri.tryParse(value);
    if (value.isEmpty ||
        uri == null ||
        !(uri.scheme == 'http' || uri.scheme == 'https') ||
        uri.host.isEmpty) {
      return '源地址必须是 http(s) 链接';
    }
    _endpoint = value;
    _lastAttempt = null;
    notifyListeners();
    if (_enabled) await refresh(force: true);
    return null;
  }

  /// 强制刷新（播放取地址失败时用），受 [_minInterval] 限流。
  Future<void> refresh({bool force = false}) async {
    AppLog.instance.trace("lib/services/playback_pool.dart::PlaybackPool.refresh");

    if (!_enabled || _loading) return;
    final now = DateTime.now();
    if (!force &&
        _lastAttempt != null &&
        now.difference(_lastAttempt!) < _minInterval) {
      return;
    }
    _loading = true;
    _lastAttempt = now;
    notifyListeners();
    try {
      final response = await _dio.get<dynamic>(
        _endpoint,
        options: Options(
          responseType: ResponseType.plain,
          headers: const {
            'Accept': 'application/json',
            'Cache-Control': 'no-cache',
            'User-Agent': 'XMPlus/1.0',
          },
        ),
      );
      final data = response.data;
      final text = data is String ? data : jsonEncode(data);
      final map = xmlyMap(jsonDecode(text));
      final cookie = '${map['cookie'] ?? ''}';
      if (cookie.isEmpty) throw const FormatException('cookie 字段为空');
      final parsed = Credentials.parse(cookie);
      final expiryMs = int.tryParse('${map['vipendtime'] ?? ''}');
      _credentials = parsed;
      _rawCookie = _cookieHeader(cookie);
      _vipExpiry = expiryMs == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(expiryMs);
      _fetchedAt = DateTime.now();
      _status =
          '拉取成功 uid=${parsed.uid} 会员到期=${_formatDate(_vipExpiry)}';
      await _saveCache(text);
      AppLog.instance.write(
        AppLogLevel.info,
        'playback_pool',
        '会员播放池已更新：uid=${parsed.uid} vip=${_formatDate(_vipExpiry)}',
        localOnly: true,
      );
    } catch (error) {
      _status = '拉取失败：$error';
      AppLog.instance.write(
        AppLogLevel.warning,
        'playback_pool',
        '会员播放池刷新失败，沿用上一次有效 Cookie',
        localOnly: true,
        data: {'endpoint': _endpoint, 'error': '$error'},
      );
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  Future<void> _loadCache() async {
    AppLog.instance.trace(
      "lib/services/playback_pool.dart::PlaybackPool._loadCache",
    );

    final file = _cacheFile;
    if (file == null || !await file.exists()) return;
    try {
      final text = await file.readAsString();
      final map = xmlyMap(jsonDecode(text));
      final savedEndpoint = '${map['endpoint'] ?? ''}';
      if (savedEndpoint.isNotEmpty) _endpoint = savedEndpoint;
      final cookie = '${map['cookie'] ?? ''}';
      if (cookie.isEmpty) return;
      final parsed = Credentials.parse(cookie);
      final expiryMs = int.tryParse('${map['vipendtime'] ?? ''}');
      _credentials = parsed;
      _rawCookie = _cookieHeader(cookie);
      _vipExpiry = expiryMs == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(expiryMs);
      final fetched = int.tryParse('${map['fetched_at'] ?? ''}');
      _fetchedAt = fetched == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(fetched);
      _status = '缓存 uid=${parsed.uid} 会员到期=${_formatDate(_vipExpiry)}';
    } catch (error) {
      AppLog.instance.write(
        AppLogLevel.warning,
        'playback_pool',
        '会员播放池缓存无效，已忽略',
        localOnly: true,
        data: {'error': '$error'},
      );
    }
  }

  Future<void> _saveCache(String remote) async {
    AppLog.instance.trace(
      "lib/services/playback_pool.dart::PlaybackPool._saveCache",
    );

    final file = _cacheFile;
    if (file == null) return;
    try {
      Map<String, dynamic> map;
      try {
        map = xmlyMap(jsonDecode(remote));
      } catch (_) {
        map = <String, dynamic>{};
      }
      map['fetched_at'] = '${DateTime.now().millisecondsSinceEpoch}';
      map['endpoint'] = _endpoint;
      await file.parent.create(recursive: true);
      await file.writeAsString(jsonEncode(map), flush: true);
    } catch (error) {
      AppLog.instance.write(
        AppLogLevel.warning,
        'playback_pool',
        '会员播放池缓存写入失败',
        localOnly: true,
        data: {'error': '$error'},
      );
    }
  }

  /// 远端 cookie 字段常带 domain/path 前缀，这里剥掉只留 name=value 对。
  static String _cookieHeader(String raw) {
    final parts = <String>[];
    for (final segment in raw.split(';')) {
      final item = segment.trim();
      if (item.isEmpty) continue;
      final lower = item.toLowerCase();
      if (lower.startsWith('domain=') || lower.startsWith('path=')) continue;
      parts.add(item);
    }
    return parts.join('; ');
  }

  static String _formatDate(DateTime? value) {
    if (value == null) return '未知';
    String two(int number) => number.toString().padLeft(2, '0');
    return '${value.year}-${two(value.month)}-${two(value.day)} '
        '${two(value.hour)}:${two(value.minute)}';
  }
}