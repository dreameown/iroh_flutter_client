library flutter_client;

import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'src/iroh_ffi.dart';
import 'src/auth.dart';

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

  /// Create a new NasClient
  NasClient({required this.config});

  /// Initialize the iroh endpoint
  ///
  /// Must be called before making requests
  Future<bool> initialize() async {
    if (_endpointId != null) {
      return true;
    }

    final secretKey =
        config.secretKey ??
        (config.secretKeyEnv != null
            ? Platform.environment[config.secretKeyEnv!]
            : null);

    _endpointId = IrohFFI.createEndpoint(config.relayUrl, secretKey: secretKey);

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
  Future<http.Response> get(String path, {Map<String, String>? headers}) async {
    return await _request('GET', path, headers: headers);
  }

  /// Make a POST request to the nas listener
  Future<http.Response> post(
    String path, {
    Map<String, String>? headers,
    Object? body,
  }) async {
    return await _request('POST', path, headers: headers, body: body);
  }

  /// Make a PUT request to the nas listener
  Future<http.Response> put(
    String path, {
    Map<String, String>? headers,
    Object? body,
  }) async {
    return await _request('PUT', path, headers: headers, body: body);
  }

  /// Make a DELETE request to the nas listener
  Future<http.Response> delete(
    String path, {
    Map<String, String>? headers,
  }) async {
    return await _request('DELETE', path, headers: headers);
  }

  /// Make a PATCH request to the nas listener
  Future<http.Response> patch(
    String path, {
    Map<String, String>? headers,
    Object? body,
  }) async {
    return await _request('PATCH', path, headers: headers, body: body);
  }

  /// Make a custom request to the nas listener
  Future<http.Response> request(
    String method,
    String path, {
    Map<String, String>? headers,
    Object? body,
  }) async {
    return await _request(method, path, headers: headers, body: body);
  }

  Future<http.Response> _request(
    String method,
    String path, {
    Map<String, String>? headers,
    Object? body,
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
    final tunnelProfile = _irohTunnelProfileForRequest(
      method: method,
      path: path,
      headers: requestHeaders,
      bodyBytes: bodyBytes,
    );

    final responseJson = IrohFFI.sendRequest(
      endpointId: _endpointId!,
      remoteEndpointId: config.endpointId,
      remoteAddrs: config.addrs,
      method: method,
      path: path,
      headers: requestHeaders,
      body: bodyBytes,
      profile: tunnelProfile,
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

  /// 为单次请求选择 iroh 隧道 profile（Rust 侧 `api` / `file`）。
  static String _irohTunnelProfileForRequest({
    required String method,
    required String path,
    required Map<String, String> headers,
    List<int>? bodyBytes,
  }) {
    final p = path.toLowerCase();
    if (p.contains('/fs/upload')) return 'file';
    if (p.contains('/fs/download')) return 'file';

    String? contentType;
    for (final e in headers.entries) {
      if (e.key.toLowerCase() == 'content-type') {
        contentType = e.value.toLowerCase();
        break;
      }
    }
    if (contentType != null && contentType.contains('multipart/form-data')) {
      return 'file';
    }

    const largeBodyBytes = 256 * 1024;
    if (bodyBytes != null && bodyBytes.length >= largeBodyBytes) {
      return 'file';
    }

    return 'api';
  }

  /// Rust 信封里 `body` 可能是：UTF-8 文本、JSON 字符串字面量（再包一层引号）、
  /// 已解析的 Map/List、或 u8 数组；也可能用 `body_b64` 传二进制。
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

  /// Close the client and release resources
  void close() {
    if (_endpointId != null) {
      IrohFFI.closeEndpoint(_endpointId!);
      _endpointId = null;
    }
  }
}
