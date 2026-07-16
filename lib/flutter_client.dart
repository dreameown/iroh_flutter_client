library flutter_client;

import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';
import 'package:http/http.dart' as http;
import 'src/iroh_ffi.dart';
import 'src/auth.dart';

/// 环境变量 `IROH_FLUTTER_TRACE_HTTP=1` 时，[NasClient] 会对每次响应打 [developer.log] 诊断（可配合 [NasClient.debugLogHttpTrace]）。
const String kIrohFlutterTraceHttpEnv = 'IROH_FLUTTER_TRACE_HTTP';

/// 单次 iroh HTTP 响应的诊断信息，用于排查「Invalid image data」等：信封是否走 body_b64、
/// 还原后字节头是否为 PNG/JPEG、是否像 JSON 错误页等。
class IrohHttpTrace {
  IrohHttpTrace({
    required this.method,
    required this.path,
    required this.tunnelProfile,
    required this.statusCode,
    required this.responseContentType,
    required this.bodyByteLength,
    required this.envelopeBodySource,
    this.bodyFieldRuntimeType,
    required this.headHex,
    required this.looksLikePng,
    required this.looksLikeJpeg,
    required this.looksLikeGif,
    required this.looksLikeWebp,
    required this.looksLikeJsonObjectOrArray,
    this.asciiPreview,
    this.requestHeadersSafe,
  });

  final String method;
  final String path;
  final String tunnelProfile;
  final int statusCode;
  final String? responseContentType;
  final int bodyByteLength;

  /// `body_b64` / `body_base64` / `body`（经 Dart 侧还原）
  final String envelopeBodySource;
  final String? bodyFieldRuntimeType;

  /// 前若干字节的十六进制，便于对照 PNG 魔数 `89 50 4e 47` 等
  final String headHex;

  final bool looksLikePng;
  final bool looksLikeJpeg;
  final bool looksLikeGif;
  final bool looksLikeWebp;

  /// 解码后的负载是否像 JSON 对象/数组（常为 401/HTML 包装或错误结构）
  final bool looksLikeJsonObjectOrArray;

  /// 若为可打印 ASCII/UTF-8 文本，截取一段便于发现 HTML/JSON 错误信息
  final String? asciiPreview;

  /// 请求头（已去掉 Authorization / X-Iroh-Auth），便于对照 Accept 等
  final Map<String, String>? requestHeadersSafe;

  /// 多行报告，便于直接贴进 issue
  String toReport() {
    final buf = StringBuffer()
      ..writeln('[IrohHttpTrace] $method $path')
      ..writeln('  tunnelProfile: $tunnelProfile  status: $statusCode');
    if (requestHeadersSafe != null && requestHeadersSafe!.isNotEmpty) {
      buf.writeln('  request headers (safe): $requestHeadersSafe');
    }
    buf
      ..writeln(
        '  response Content-Type: ${responseContentType ?? '(none)'}',
      )
      ..writeln(
        '  envelope: source=$envelopeBodySource  body.runtimeType=${bodyFieldRuntimeType ?? 'n/a'}',
      )
      ..writeln('  body bytes: $bodyByteLength')
      ..writeln(
        '  magic: png=$looksLikePng jpeg=$looksLikeJpeg gif=$looksLikeGif webp=$looksLikeWebp  jsonish=$looksLikeJsonObjectOrArray',
      )
      ..writeln('  head (hex): $headHex');
    if (asciiPreview != null) {
      buf.writeln('  text preview: $asciiPreview');
    }
    if (looksLikePng == false &&
        looksLikeJpeg == false &&
        (looksLikeJsonObjectOrArray ||
            (asciiPreview != null &&
                asciiPreview!.trimLeft().startsWith('<')))) {
      buf.writeln(
        '  hint: 负载不像图片魔数，更像 JSON/HTML/错误页；检查鉴权、URL、以及服务端是否对二进制使用 body_b64。',
      );
    }
    return buf.toString();
  }

  /// 由 Rust 返回信封与还原后的 [bodyBytes] 构造（仅用于 [NasClient] 内部与测试）。
  factory IrohHttpTrace.fromEnvelope({
    required String method,
    required String path,
    required String tunnelProfile,
    required int statusCode,
    required Map<String, String> responseHeaders,
    required Map<String, dynamic> envelope,
    required List<int> bodyBytes,
    Map<String, String>? requestHeadersForTrace,
  }) {
    final ct = _headerCi(responseHeaders, 'content-type');
    final b64 = envelope['body_b64'] ?? envelope['body_base64'];
    final String source;
    if (b64 is String && b64.isNotEmpty) {
      source = 'body_b64';
    } else {
      source = 'body_field_coerced';
    }
    final rawBody = envelope['body'];
    return IrohHttpTrace(
      method: method,
      path: path,
      tunnelProfile: tunnelProfile,
      statusCode: statusCode,
      responseContentType: ct,
      bodyByteLength: bodyBytes.length,
      envelopeBodySource: source,
      bodyFieldRuntimeType:
          rawBody == null ? null : rawBody.runtimeType.toString(),
      headHex: describeBytesHeadHex(bodyBytes, maxBytes: 32),
      looksLikePng: _bytesLookLikePng(bodyBytes),
      looksLikeJpeg: _bytesLookLikeJpeg(bodyBytes),
      looksLikeGif: _bytesLookLikeGif(bodyBytes),
      looksLikeWebp: _bytesLookLikeWebp(bodyBytes),
      looksLikeJsonObjectOrArray: _bytesLookLikeJsonStart(bodyBytes),
      asciiPreview: _asciiPreviewForBytes(bodyBytes, maxChars: 180),
      requestHeadersSafe: requestHeadersForTrace,
    );
  }

  /// 同库内供 [logImageBytesDebug] 使用。
  static String? _asciiPreviewForBytes(List<int> b, {required int maxChars}) {
    if (b.isEmpty) return null;
    final n = b.length < 400 ? b.length : 400;
    final slice = b.sublist(0, n);
    var printable = 0;
    for (final x in slice) {
      if (x == 0x09 || x == 0x0a || x == 0x0d || (x >= 0x20 && x < 0x7F)) {
        printable++;
      }
    }
    if (printable < slice.length * 0.85) return null;
    final s = utf8.decode(slice, allowMalformed: true);
    if (s.length > maxChars) return '${s.substring(0, maxChars)}…';
    return s;
  }

  static String? _headerCi(Map<String, String> h, String name) {
    final want = name.toLowerCase();
    for (final e in h.entries) {
      if (e.key.toLowerCase() == want) return e.value;
    }
    return null;
  }

  static bool _bytesLookLikePng(List<int> b) =>
      b.length >= 8 &&
      b[0] == 0x89 &&
      b[1] == 0x50 &&
      b[2] == 0x4E &&
      b[3] == 0x47;

  static bool _bytesLookLikeJpeg(List<int> b) =>
      b.length >= 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF;

  static bool _bytesLookLikeGif(List<int> b) =>
      b.length >= 6 &&
      b[0] == 0x47 &&
      b[1] == 0x49 &&
      b[2] == 0x46 &&
      b[3] == 0x38;

  static bool _bytesLookLikeWebp(List<int> b) {
    if (b.length < 12) return false;
    // RIFF....WEBP
    return b[0] == 0x52 &&
        b[1] == 0x49 &&
        b[2] == 0x46 &&
        b[3] == 0x46 &&
        b[8] == 0x57 &&
        b[9] == 0x45 &&
        b[10] == 0x42 &&
        b[11] == 0x50;
  }

  static bool _bytesLookLikeJsonStart(List<int> b) {
    if (b.isEmpty) return false;
    var i = 0;
    while (i < b.length &&
        (b[i] == 0x20 || b[i] == 0x09 || b[i] == 0x0a || b[i] == 0x0d)) {
      i++;
    }
    if (i >= b.length) return false;
    return b[i] == 0x7B || b[i] == 0x5B; // { [
  }
}

/// 将字节头部格式化为十六进制（用于 [CachedAuthenticatedImage] 等处手动打点）。
String describeBytesHeadHex(List<int> bytes, {int maxBytes = 32}) {
  final n = bytes.length < maxBytes ? bytes.length : maxBytes;
  if (n == 0) return '(empty)';
  final parts = <String>[];
  for (var i = 0; i < n; i++) {
    parts.add(bytes[i].toRadixString(16).padLeft(2, '0'));
  }
  final more =
      bytes.length > maxBytes ? ' (+${bytes.length - maxBytes} bytes)' : '';
  return '${parts.join(' ')}$more';
}

String _maskEndpoint(String endpointId) {
  final s = endpointId.trim();
  if (s.isEmpty) return '(empty)';
  if (s.length <= 12) return s;
  return '${s.substring(0, 8)}...${s.substring(s.length - 4)}';
}

/// 在图片解码失败处调用：打印魔数判断与头十六进制，便于与 [IrohHttpTrace] 对照。
void logImageBytesDebug(String contextLabel, List<int> bytes) {
  final png = IrohHttpTrace._bytesLookLikePng(bytes);
  final jpeg = IrohHttpTrace._bytesLookLikeJpeg(bytes);
  final head = describeBytesHeadHex(bytes, maxBytes: 32);
  final preview = IrohHttpTrace._asciiPreviewForBytes(bytes, maxChars: 180);
  developer.log(
    '[logImageBytesDebug] $contextLabel len=${bytes.length} png=$png jpeg=$jpeg head=$head'
    '${preview != null ? ' preview=$preview' : ''}',
    name: 'iroh_flutter_client',
  );
}

class IrohWsMessage {
  final bool isBinary;
  final String? text;
  final List<int>? bytes;

  IrohWsMessage({required this.isBinary, this.text, this.bytes});
}

class IrohWsReadFrame {
  final IrohWsMessage? message;
  final bool closed;

  const IrohWsReadFrame({this.message, required this.closed});
}

class IrohWebSocket {
  final int sessionId;
  bool _closed = false;

  IrohWebSocket(this.sessionId);

  Future<void> sendText(String text) async {
    _ensureOpen();
    final resp = IrohFFI.wsSend(
      sessionId: sessionId,
      isBinary: false,
      data: utf8.encode(text),
    );
    _ensureNoError(resp, 'ws send text');
  }

  Future<void> sendBinary(List<int> bytes) async {
    _ensureOpen();
    final resp = IrohFFI.wsSend(
      sessionId: sessionId,
      isBinary: true,
      data: bytes,
    );
    _ensureNoError(resp, 'ws send binary');
  }

  Future<IrohWsMessage?> read({int timeoutMs = 30000}) async {
    _ensureOpen();
    final resp = IrohFFI.wsRead(sessionId: sessionId, timeoutMs: timeoutMs);
    if (resp == null) {
      throw Exception('Iroh ws read failed');
    }
    final frame = _parseReadFrame(resp);
    if (frame.closed) {
      _closed = true;
    }
    return frame.message;
  }

  Future<void> close({int code = 1000, String reason = ''}) async {
    if (_closed) return;
    final resp =
        IrohFFI.wsClose(sessionId: sessionId, code: code, reason: reason);
    _closed = true;
    _ensureNoError(resp, 'ws close');
  }

  void _ensureOpen() {
    if (_closed) {
      throw StateError('IrohWebSocket is closed');
    }
  }

  static void _ensureNoError(String? resp, String action) {
    if (resp == null) {
      throw Exception('Iroh $action failed');
    }
    final data = jsonDecode(resp) as Map<String, dynamic>;
    if (data.containsKey('error')) {
      throw Exception('Iroh $action error: ${data['error']}');
    }
  }

  static IrohWsReadFrame parseReadFrameForTest(String responseJson) =>
      _parseReadFrame(responseJson);

  static IrohWsReadFrame _parseReadFrame(String responseJson) {
    final data = jsonDecode(responseJson) as Map<String, dynamic>;
    if (data.containsKey('error')) {
      throw Exception('Iroh ws read error: ${data['error']}');
    }
    final kind = data['type']?.toString();
    if (kind == 'timeout' || kind == 'control') {
      return const IrohWsReadFrame(closed: false);
    }
    if (kind == 'eof' || kind == 'closed' || kind == 'close') {
      return const IrohWsReadFrame(closed: true);
    }
    if (kind == 'text') {
      return IrohWsReadFrame(
        closed: false,
        message: IrohWsMessage(
          isBinary: false,
          text: data['text']?.toString() ?? '',
        ),
      );
    }
    if (kind == 'binary') {
      final body = data['body_b64'] ?? data['data_b64'];
      return IrohWsReadFrame(
        closed: false,
        message: IrohWsMessage(
          isBinary: true,
          bytes: body is String && body.isNotEmpty
              ? base64Decode(body)
              : const [],
        ),
      );
    }
    if (kind == 'message') {
      final isBinary = data['is_binary'] == true;
      if (isBinary) {
        final body = data['body_b64'] ?? data['data_b64'];
        return IrohWsReadFrame(
          closed: false,
          message: IrohWsMessage(
            isBinary: true,
            bytes: body is String && body.isNotEmpty
                ? base64Decode(body)
                : const [],
          ),
        );
      }
      return IrohWsReadFrame(
        closed: false,
        message: IrohWsMessage(
          isBinary: false,
          text: data['text']?.toString() ?? '',
        ),
      );
    }
    return const IrohWsReadFrame(closed: false);
  }
}

class IrohSseEvent {
  final String type;
  final String? event;
  final String? id;
  final String? data;
  final int? retryMs;
  final int? bytesBuffered;

  IrohSseEvent({
    required this.type,
    this.event,
    this.id,
    this.data,
    this.retryMs,
    this.bytesBuffered,
  });
}

class IrohSseSession {
  final int sessionId;
  bool _closed = false;

  IrohSseSession(this.sessionId);

  Future<IrohSseEvent?> readNext({int timeoutMs = 30000}) async {
    if (_closed) return null;
    final resp = IrohFFI.sseRead(sessionId: sessionId, timeoutMs: timeoutMs);
    if (resp == null) {
      throw Exception('Iroh sse read failed');
    }
    final data = jsonDecode(resp) as Map<String, dynamic>;
    if (data.containsKey('error')) {
      throw Exception('Iroh sse read error: ${data['error']}');
    }
    final type = data['type']?.toString() ?? 'unknown';
    if (type == 'eof') {
      _closed = true;
    }
    if (type == 'timeout') {
      return null;
    }
    return IrohSseEvent(
      type: type,
      event: data['event']?.toString(),
      id: data['id']?.toString(),
      data: data['data']?.toString(),
      retryMs: data['retry_ms'] is int ? data['retry_ms'] as int : null,
      bytesBuffered:
          data['bytes_buffered'] is int ? data['bytes_buffered'] as int : null,
    );
  }

  Future<void> close() async {
    if (_closed) return;
    final resp = IrohFFI.sseClose(sessionId: sessionId);
    _closed = true;
    if (resp == null) {
      throw Exception('Iroh sse close failed');
    }
    final data = jsonDecode(resp) as Map<String, dynamic>;
    if (data.containsKey('error')) {
      throw Exception('Iroh sse close error: ${data['error']}');
    }
  }
}

/// Authentication configuration
enum AuthMethod {
  /// No authentication (insecure, not recommended for production)
  none,

  /// HMAC-SHA256 token authentication (recommended)
  hmacToken,

  /// Simple API key authentication
  apiKey,
}

/// Configuration for connecting to nas listener
class ConnectConfig {
  final String endpointId;
  final String relayUrl;
  final List<String>? addrs;
  final String? keyFile;
  final String? secretKey;
  final String? secretKeyEnv;

  /// Authentication method to use
  final AuthMethod authMethod;

  /// Shared secret for HMAC token authentication
  /// Required if authMethod is AuthMethod.hmacToken
  final String? sharedSecret;

  /// API key for simple authentication
  /// Required if authMethod is AuthMethod.apiKey
  final String? apiKey;

  ConnectConfig({
    required this.endpointId,
    required this.relayUrl,
    this.addrs,
    this.keyFile,
    this.secretKey,
    this.secretKeyEnv,
    this.authMethod = AuthMethod.none,
    this.sharedSecret,
    this.apiKey,
  }) {
    // Validate authentication configuration
    if (authMethod == AuthMethod.hmacToken && sharedSecret == null) {
      throw ArgumentError(
        'sharedSecret is required when using hmacToken authentication',
      );
    }
    if (authMethod == AuthMethod.apiKey && apiKey == null) {
      throw ArgumentError(
        'apiKey is required when using apiKey authentication',
      );
    }
  }

  Map<String, dynamic> toMap() {
    return {
      'endpoint_id': endpointId,
      'relay_url': relayUrl,
      if (addrs != null) 'addrs': addrs,
      if (keyFile != null) 'key_file': keyFile,
      if (secretKey != null) 'secret_key': secretKey,
      if (secretKeyEnv != null) 'secret_key_env': secretKeyEnv,
    };
  }
}

/// Client for connecting to nas listener using iroh directly
///
/// This client uses iroh FFI bindings to connect directly to the nas listener,
/// without requiring an external proxy process.
class NasClient {
  final ConnectConfig config;
  int? _endpointId;
  Future<bool>? _initializeFuture;

  /// 每次成功收到 HTTP 信封后回调，用于排查图片解码失败等（见 [IrohHttpTrace.toReport]）。
  final void Function(IrohHttpTrace trace)? onHttpTrace;

  /// 为 `true` 时通过 [developer.log] 输出 [IrohHttpTrace]；也可设环境变量 [kIrohFlutterTraceHttpEnv]`=1`。
  final bool debugLogHttpTrace;

  /// Create a new NasClient
  ///
  /// [debugLogHttpTrace] 默认为 `true`，启动后每次 HTTP 响应会打 [IrohHttpTrace]（[developer.log]，
  /// name: `iroh_flutter_client`）。发布环境请传 `false`，或仅依赖环境变量 [kIrohFlutterTraceHttpEnv]`=1`。
  NasClient({
    required this.config,
    this.onHttpTrace,
    this.debugLogHttpTrace = false,
  });

  bool get _wantsHttpTrace =>
      onHttpTrace != null ||
      debugLogHttpTrace ||
      Platform.environment[kIrohFlutterTraceHttpEnv] == '1';

  /// 供追踪：去掉敏感头，其余原样保留便于对照 Cookie 等（如需可再收紧）。
  static Map<String, String> _headersSafeForTrace(Map<String, String> headers) {
    final out = <String, String>{};
    for (final e in headers.entries) {
      final k = e.key.toLowerCase();
      if (k == 'x-iroh-auth' || k == 'authorization') continue;
      out[e.key] = e.value;
    }
    return out;
  }

  void _emitHttpTraceIfNeeded({
    required String method,
    required String path,
    required String tunnelProfile,
    required int statusCode,
    required Map<String, String> responseHeaders,
    required Map<String, dynamic> envelope,
    required List<int> bodyBytes,
    required Map<String, String> requestHeaders,
  }) {
    if (!_wantsHttpTrace) return;
    final trace = IrohHttpTrace.fromEnvelope(
      method: method,
      path: path,
      tunnelProfile: tunnelProfile,
      statusCode: statusCode,
      responseHeaders: responseHeaders,
      envelope: envelope,
      bodyBytes: bodyBytes,
      requestHeadersForTrace: _headersSafeForTrace(requestHeaders),
    );
    onHttpTrace?.call(trace);
    if (debugLogHttpTrace ||
        Platform.environment[kIrohFlutterTraceHttpEnv] == '1') {
      developer.log(trace.toReport(), name: 'iroh_flutter_client');
    }
  }

  /// Initialize the iroh endpoint
  ///
  /// Must be called before making requests
  Future<bool> initialize() async {
    if (_endpointId != null) {
      return true;
    }
    final existing = _initializeFuture;
    if (existing != null) {
      return existing;
    }

    final future = _initialize();
    _initializeFuture = future;
    try {
      return await future;
    } finally {
      _initializeFuture = null;
    }
  }

  Future<bool> _initialize() async {
    final secretKey = config.secretKey ??
        (config.secretKeyEnv != null
            ? Platform.environment[config.secretKeyEnv!]
            : null);

    developer.log(
      '[NasClient] createEndpoint start relay=${config.relayUrl} '
      'remote=${_maskEndpoint(config.endpointId)} '
      'secretKeyProvided=${secretKey != null && secretKey.trim().isNotEmpty}',
      name: 'iroh_flutter_client',
    );
    _endpointId = IrohFFI.createEndpoint(config.relayUrl, secretKey: secretKey);
    developer.log(
      '[NasClient] createEndpoint returned handle=${_endpointId ?? -999}',
      name: 'iroh_flutter_client',
    );

    return _endpointId != null && _endpointId! >= 0;
  }

  /// Establish and cache a long-lived iroh connection to the remote endpoint.
  ///
  /// Call this once during app startup to match the "single connection reused
  /// by all HTTP" model. Subsequent requests will reuse the cached connection.
  Future<void> connect() async {
    if (_endpointId == null) {
      final initialized = await initialize();
      if (!initialized) {
        throw Exception('Failed to initialize iroh endpoint');
      }
    }

    final respJson = IrohFFI.connect(
      endpointId: _endpointId!,
      remoteEndpointId: config.endpointId,
      remoteAddrs: config.addrs,
    );
    if (respJson == null) {
      throw Exception('Failed to connect via iroh');
    }

    final data = jsonDecode(respJson) as Map<String, dynamic>;
    if (data.containsKey('error')) {
      final error = data['error'];
      if (error is Map<String, dynamic>) {
        final stage = error['stage'] ?? 'unknown';
        final message = error['message'] ?? 'unknown error';
        throw Exception('Iroh connect failed at $stage: $message');
      }
      throw Exception('Iroh connect failed: $error');
    }
  }

  /// Make a GET request to the nas listener
  ///
  /// [tunnelProfile] 为 `null` 时按 Content-Type、Accept、请求体大小与路径扩展名自动选择
  /// `api` / `file`；也可设为 `'api'`、`'file'`、`'media'` 或 `'video'`。
  /// `media` / `video` 是 file 通道上的语义子类型，不会创建独立 ALPN。
  Future<http.Response> get(
    String path, {
    Map<String, String>? headers,
    String? tunnelProfile,
  }) async {
    return await _request(
      'GET',
      path,
      headers: headers,
      tunnelProfile: tunnelProfile,
    );
  }

  /// Make a POST request to the nas listener
  Future<http.Response> post(
    String path, {
    Map<String, String>? headers,
    Object? body,
    String? tunnelProfile,
  }) async {
    return await _request(
      'POST',
      path,
      headers: headers,
      body: body,
      tunnelProfile: tunnelProfile,
    );
  }

  /// Make a PUT request to the nas listener
  Future<http.Response> put(
    String path, {
    Map<String, String>? headers,
    Object? body,
    String? tunnelProfile,
  }) async {
    return await _request(
      'PUT',
      path,
      headers: headers,
      body: body,
      tunnelProfile: tunnelProfile,
    );
  }

  /// Make a DELETE request to the nas listener
  Future<http.Response> delete(
    String path, {
    Map<String, String>? headers,
    String? tunnelProfile,
  }) async {
    return await _request(
      'DELETE',
      path,
      headers: headers,
      tunnelProfile: tunnelProfile,
    );
  }

  /// Make a PATCH request to the nas listener
  Future<http.Response> patch(
    String path, {
    Map<String, String>? headers,
    Object? body,
    String? tunnelProfile,
  }) async {
    return await _request(
      'PATCH',
      path,
      headers: headers,
      body: body,
      tunnelProfile: tunnelProfile,
    );
  }

  /// Make a custom request to the nas listener
  Future<http.Response> request(
    String method,
    String path, {
    Map<String, String>? headers,
    Object? body,
    String? tunnelProfile,
  }) async {
    return await _request(
      method,
      path,
      headers: headers,
      body: body,
      tunnelProfile: tunnelProfile,
    );
  }

  /// 仅用于本客户端：在 [headers] 里设 `X-Iroh-Tunnel-Profile: api|file|media|video` 可强制隧道 profile，
  /// 该头会在发往 NAS 前移除，不污染业务 HTTP。
  static const String irohTunnelProfileHeader = 'X-Iroh-Tunnel-Profile';

  Future<http.Response> _request(
    String method,
    String path, {
    Map<String, String>? headers,
    Object? body,
    String? tunnelProfile,
  }) async {
    if (_endpointId == null) {
      final initialized = await initialize();
      if (!initialized) {
        throw Exception('Failed to initialize iroh endpoint');
      }
    }

    // Convert body to bytes
    List<int>? bodyBytes;
    if (body != null) {
      if (body is String) {
        bodyBytes = utf8.encode(body);
      } else if (body is List<int>) {
        bodyBytes = body;
      } else {
        bodyBytes = utf8.encode(body.toString());
      }
    }

    // Set Content-Type if not provided
    final requestHeaders = Map<String, String>.from(headers ?? {});
    if (bodyBytes != null) {
      final hasContentType = requestHeaders.keys.any(
        (k) => k.toLowerCase() == 'content-type',
      );
      if (!hasContentType) {
        requestHeaders['Content-Type'] = 'application/octet-stream';
      }
    }

    // Add authentication header based on configured method
    _addAuthHeader(requestHeaders, method, path);

    // 与 NAS listener 约定：`api` 与 `file` 为不同 ALPN。大体积 multipart、上传/下载
    // 若仍走 `api`，对端或中间层可能提前关连接，Dart 侧常表现为 IO 异常且信息含 "close"。
    final resolvedProfile = _resolveTunnelProfile(
      explicit: tunnelProfile,
      headers: requestHeaders,
      method: method,
      path: path,
      bodyBytes: bodyBytes,
    );

    // Keep this synchronous at the FFI boundary. The app already calls NasClient
    // from a worker isolate; the async FFI callback can outlive hot reload and
    // crash the Dart VM when Rust/Tokio calls back into stale metadata.
    final responseJson = IrohFFI.sendRequestWithProfile(
      endpointId: _endpointId!,
      remoteEndpointId: config.endpointId,
      remoteAddrs: config.addrs,
      method: method,
      path: path,
      headers: requestHeaders,
      body: bodyBytes,
      profile: resolvedProfile,
    );

    if (responseJson == null) {
      throw Exception('Failed to send request via iroh');
    }

    final responseData = jsonDecode(responseJson) as Map<String, dynamic>;
    // If Rust 返回的是错误 JSON，优先把详细错误抛给上层
    if (responseData.containsKey('error')) {
      final error = responseData['error'];
      if (error is Map<String, dynamic>) {
        final stage = error['stage'] ?? 'unknown';
        final message = error['message'] ?? 'unknown error';
        throw Exception('Iroh request failed at $stage: $message');
      } else {
        throw Exception('Iroh request failed: $error');
      }
    }

    final statusCode = _parseStatusCode(responseData['status_code'] ?? '200');
    final responseBodyBytes = _httpBodyBytesFromEnvelope(responseData);

    final rawHeaders = responseData['headers'];
    final headersOut = <String, String>{};
    if (rawHeaders is Map) {
      rawHeaders.forEach((k, v) {
        if (k == null || v == null) return;
        headersOut[k.toString()] = v.toString();
      });
    }

    _emitHttpTraceIfNeeded(
      method: method,
      path: path,
      tunnelProfile: resolvedProfile,
      statusCode: statusCode,
      responseHeaders: headersOut,
      envelope: responseData,
      bodyBytes: responseBodyBytes,
      requestHeaders: requestHeaders,
    );

    // 始终用 bytes 构造响应，与真实 HTTP 一致；避免 body 在 Rust 侧被二次 json 编码成 String 时
    // 与「已解析的 JSON 对象」混用导致 Dio 解析异常。
    return http.Response.bytes(
      responseBodyBytes,
      statusCode,
      headers: headersOut,
    );
  }

  static int _parseStatusCode(dynamic v) {
    if (v is int) return v;
    if (v is String) return int.tryParse(v) ?? 200;
    return 200;
  }

  /// 解析隧道 profile：显式参数 > 内部头 > 根据头与 body 推断。
  static String _resolveTunnelProfile({
    String? explicit,
    required Map<String, String> headers,
    required String method,
    required String path,
    List<int>? bodyBytes,
  }) {
    if (explicit != null) {
      final v = explicit.trim().toLowerCase();
      final normalized = _normalizeTunnelProfile(v);
      if (normalized != null) return normalized;
    }

    String? fromHeader;
    final keysToRemove = <String>[];
    for (final e in headers.entries) {
      if (e.key.toLowerCase() == irohTunnelProfileHeader.toLowerCase()) {
        final v = e.value.trim().toLowerCase();
        fromHeader = _normalizeTunnelProfile(v) ?? fromHeader;
        keysToRemove.add(e.key);
      }
    }
    for (final k in keysToRemove) {
      headers.remove(k);
    }
    if (fromHeader != null) return fromHeader;

    return _inferTunnelProfile(
      method: method,
      path: path,
      headers: headers,
      bodyBytes: bodyBytes,
    );
  }

  static String? _normalizeTunnelProfile(String v) {
    if (v == 'api') return 'api';
    if (v == 'file' || v == 'data' || v == 'media' || v == 'video') {
      return 'file';
    }
    return null;
  }

  /// 按「请求语义」推断 iroh profile（Rust 侧 `api` / `file`），不依赖固定 URL 前缀。
  ///
  /// 依据：请求 [Content-Type]、[Accept]、body 大小、路径扩展名；NAS 已知路由名作为弱兜底。
  static String _inferTunnelProfile({
    required String method,
    required String path,
    required Map<String, String> headers,
    List<int>? bodyBytes,
  }) {
    final contentType = _headerFirst(headers, 'content-type')?.toLowerCase();
    if (contentType != null) {
      if (contentType.contains('multipart/')) return 'file';
      if (contentType.contains('application/octet-stream')) return 'file';
      if (contentType.startsWith('image/') ||
          contentType.startsWith('video/') ||
          contentType.startsWith('audio/')) {
        return 'file';
      }
    }

    final accept = _headerFirst(headers, 'accept')?.toLowerCase();
    if (accept != null && _acceptSuggestsBinaryResponse(accept)) {
      return 'file';
    }

    const largeBodyBytes = 256 * 1024;
    if (bodyBytes != null && bodyBytes.length >= largeBodyBytes) {
      return 'file';
    }

    if (_pathLooksLikeKnownBinaryRoute(path)) return 'file';
    if (_pathLastSegmentLooksLikeBinaryFile(path)) return 'file';

    return 'api';
  }

  static String? _headerFirst(Map<String, String> headers, String name) {
    final want = name.toLowerCase();
    for (final e in headers.entries) {
      if (e.key.toLowerCase() == want) return e.value;
    }
    return null;
  }

  /// [Accept] 中含 image/video/audio/octet-stream 等时，多为拉取二进制（如图）。
  static bool _acceptSuggestsBinaryResponse(String accept) {
    for (final part in accept.split(',')) {
      final t = part.trim().split(';').first.trim().toLowerCase();
      if (t.isEmpty || t == '*/*') continue;
      if (t.startsWith('image/') ||
          t.startsWith('video/') ||
          t.startsWith('audio/') ||
          t == 'application/octet-stream' ||
          t == 'application/pdf') {
        return true;
      }
    }
    return false;
  }

  /// 无扩展名时的弱兜底（与业务路径前缀无关，仅匹配常见资源段名）。
  static bool _pathLooksLikeKnownBinaryRoute(String path) {
    final p = path.toLowerCase();
    return p.contains('/fs/upload') ||
        p.contains('/fs/download') ||
        p.contains('/download');
  }

  /// 路径最后一段带常见二进制扩展名时，视为下载类请求（如 `.../image_xxx.png`）。
  static bool _pathLastSegmentLooksLikeBinaryFile(String path) {
    final seg = path.split('?').first.split('/').last.toLowerCase();
    if (seg.isEmpty) return false;
    const exts = {
      '.png',
      '.jpg',
      '.jpeg',
      '.jpe',
      '.gif',
      '.webp',
      '.bmp',
      '.ico',
      '.heic',
      '.heif',
      '.avif',
      '.mp4',
      '.m4v',
      '.mov',
      '.webm',
      '.mkv',
      '.mp3',
      '.m4a',
      '.flac',
      '.wav',
      '.ogg',
      '.pdf',
      '.zip',
      '.gz',
      '.7z',
      '.bin',
    };
    for (final e in exts) {
      if (seg.endsWith(e)) return true;
    }
    return false;
  }

  /// Rust 信封里 `body` 可能是：UTF-8 文本、JSON 字符串字面量（再包一层引号）、
  /// 已解析的 Map/List、或 u8 数组；**二进制**由 `iroh_flutter_ffi` 使用 `body_b64` 传输。
  static List<int> _httpBodyBytesFromEnvelope(Map<String, dynamic> envelope) {
    final b64 = envelope['body_b64'] ?? envelope['body_base64'];
    if (b64 is String && b64.isNotEmpty) {
      return base64Decode(b64);
    }
    return _coerceBodyToUtf8Bytes(envelope['body']);
  }

  /// 将 Rust 信封里的 `body` 还原为字节。
  ///
  /// **重要**：二进制响应若为 JSON `List` 且任一元素不是 0–255 的整数，旧逻辑会走
  /// `utf8.encode(jsonEncode(raw))`，得到的是 ASCII 形式的 `"[137,80,78,...]"`，
  /// 不是 PNG 字节流，Flutter 会报 `Invalid image data`。
  static List<int> _coerceBodyToUtf8Bytes(dynamic raw) {
    if (raw == null) return const [];
    if (raw is String) {
      var s = raw;
      final t = s.trimLeft();
      if (t.startsWith('"') && t.endsWith('"') && t.length >= 2) {
        try {
          final inner = jsonDecode(s);
          if (inner is String) s = inner;
        } catch (_) {}
      }
      // 对端把 u8 序列 json.encode 成字符串 "[137,80,78,...]" 放进 body（常见错误）；
      // 若直接 utf8.encode(s) 得到的是 ASCII 方括号与数字，不是 PNG 字节。
      final st = s.trimLeft();
      if (st.startsWith('[')) {
        try {
          final parsed = jsonDecode(s);
          if (parsed is List) {
            final bytes = _tryCoerceU8List(parsed);
            if (bytes != null) return bytes;
          }
        } catch (_) {}
      }
      // 整段为 base64（对端把文件放进 JSON 字符串但未设 body_b64 时）
      final compact = s.trim().replaceAll(RegExp(r'\s'), '');
      if (compact.length >= 32 &&
          RegExp(r'^[A-Za-z0-9+/]+=*$').hasMatch(compact)) {
        try {
          final decoded = base64Decode(compact);
          if (decoded.isNotEmpty) return decoded;
        } catch (_) {}
      }
      return utf8.encode(s);
    }
    if (raw is List) {
      final list = raw;
      if (list.isEmpty) return const [];
      final asBytes = _tryCoerceU8List(list);
      if (asBytes != null) return asBytes;
      // 长列表绝不 jsonEncode：会把二进制变成文本垃圾
      if (list.length > 256) {
        throw StateError(
          'iroh 响应 body 为 List（长度 ${list.length}）但无法解释为 u8 数组；'
          '下载类响应应使用 body_b64 或保证每项为 0–255 整数',
        );
      }
      return utf8.encode(jsonEncode(raw));
    }
    if (raw is Map) {
      return utf8.encode(jsonEncode(raw));
    }
    return utf8.encode(raw.toString());
  }

  /// 每项为可无损落在 0–255 的 [num] 时视为原始字节。
  static List<int>? _tryCoerceU8List(List<dynamic> list) {
    final out = List<int>.filled(list.length, 0);
    for (var i = 0; i < list.length; i++) {
      final e = list[i];
      if (e is! num) return null;
      if (e < 0 || e > 255) return null;
      if (e is double && e != e.roundToDouble()) return null;
      out[i] = e.toInt();
    }
    return out;
  }

  /// Add authentication header to request headers
  void _addAuthHeader(Map<String, String> headers, String method, String path) {
    switch (config.authMethod) {
      case AuthMethod.none:
        // No authentication
        break;
      case AuthMethod.hmacToken:
        if (config.sharedSecret != null) {
          final token = IrohAuth.generateToken(
            sharedSecret: config.sharedSecret!,
            endpointId: config.endpointId,
            method: method,
            path: path,
          );
          headers['X-Iroh-Auth'] = token;
        }
        break;
      case AuthMethod.apiKey:
        if (config.apiKey != null) {
          headers['Authorization'] = IrohAuth.generateApiKeyHeader(
            config.apiKey!,
          );
        }
        break;
    }
  }

  Future<IrohWebSocket> openWebSocket(
    String path, {
    Map<String, String>? headers,
    String tunnelProfile = 'api',
  }) async {
    if (_endpointId == null) {
      final initialized = await initialize();
      if (!initialized) {
        throw Exception('Failed to initialize iroh endpoint');
      }
    }

    final requestHeaders = Map<String, String>.from(headers ?? {});
    _addAuthHeader(requestHeaders, 'GET', path);
    final resp = IrohFFI.wsOpen(
      endpointId: _endpointId!,
      remoteEndpointId: config.endpointId,
      remoteAddrs: config.addrs,
      path: path,
      headers: requestHeaders,
      profile: tunnelProfile,
    );
    if (resp == null) {
      throw Exception('Failed to open websocket via iroh');
    }
    final data = jsonDecode(resp) as Map<String, dynamic>;
    if (data.containsKey('error')) {
      throw Exception('Iroh websocket open failed: ${data['error']}');
    }
    final sid = data['session_id'];
    if (sid is! int) {
      throw Exception('Iroh websocket open response missing session_id');
    }
    return IrohWebSocket(sid);
  }

  Future<IrohSseSession> openSse(
    String path, {
    Map<String, String>? headers,
    String tunnelProfile = 'api',
  }) async {
    if (_endpointId == null) {
      final initialized = await initialize();
      if (!initialized) {
        throw Exception('Failed to initialize iroh endpoint');
      }
    }

    final requestHeaders = Map<String, String>.from(headers ?? {});
    _addAuthHeader(requestHeaders, 'GET', path);
    final resp = IrohFFI.sseOpen(
      endpointId: _endpointId!,
      remoteEndpointId: config.endpointId,
      remoteAddrs: config.addrs,
      path: path,
      headers: requestHeaders,
      profile: tunnelProfile,
    );
    if (resp == null) {
      throw Exception('Failed to open SSE via iroh');
    }
    final data = jsonDecode(resp) as Map<String, dynamic>;
    if (data.containsKey('error')) {
      throw Exception('Iroh SSE open failed: ${data['error']}');
    }
    final sid = data['session_id'];
    if (sid is! int) {
      throw Exception('Iroh SSE open response missing session_id');
    }
    return IrohSseSession(sid);
  }

  Future<IrohSseSession> openSseRequest(
    String method,
    String path, {
    Map<String, String>? headers,
    Object? body,
    String tunnelProfile = 'api',
  }) async {
    if (_endpointId == null) {
      final initialized = await initialize();
      if (!initialized) {
        throw Exception('Failed to initialize iroh endpoint');
      }
    }

    List<int>? bodyBytes;
    if (body != null) {
      if (body is String) {
        bodyBytes = utf8.encode(body);
      } else if (body is List<int>) {
        bodyBytes = body;
      } else {
        bodyBytes = utf8.encode(body.toString());
      }
    }

    final requestHeaders = Map<String, String>.from(headers ?? {});
    _addAuthHeader(requestHeaders, method, path);
    final resp = IrohFFI.sseOpenRequest(
      endpointId: _endpointId!,
      remoteEndpointId: config.endpointId,
      remoteAddrs: config.addrs,
      method: method,
      path: path,
      headers: requestHeaders,
      body: bodyBytes,
      profile: tunnelProfile,
    );
    if (resp == null) {
      throw Exception('Failed to open SSE request via iroh');
    }
    final data = jsonDecode(resp) as Map<String, dynamic>;
    if (data.containsKey('error')) {
      throw Exception('Iroh SSE request open failed: ${data['error']}');
    }
    final sid = data['session_id'];
    if (sid is! int) {
      throw Exception('Iroh SSE request response missing session_id');
    }
    return IrohSseSession(sid);
  }

  /// Backward-compatible streaming API used by older callers.
  ///
  /// Yields SSE `data` payloads as strings. Timeout frames are skipped.
  Stream<String> sseRequest({
    required String method,
    required String path,
    Map<String, String>? headers,
    Object? body,
    String profile = 'api',
    int timeoutMs = 30000,
  }) async* {
    final session = await openSseRequest(
      method,
      path,
      headers: headers,
      body: body,
      tunnelProfile: profile,
    );
    try {
      while (true) {
        final ev = await session.readNext(timeoutMs: timeoutMs);
        if (ev == null) {
          // timeout or stream closed
          continue;
        }
        if (ev.type == 'eof' || ev.type == 'closed') {
          break;
        }
        final payload = ev.data;
        if (payload != null) {
          yield payload;
        }
      }
    } finally {
      try {
        await session.close();
      } catch (_) {}
    }
  }

  /// Close the client and release resources
  void close() {
    if (_endpointId != null) {
      IrohFFI.closeEndpoint(_endpointId!);
      _endpointId = null;
    }
  }
}
