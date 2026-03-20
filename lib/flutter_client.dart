library iroh_flutter_client;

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
      throw ArgumentError('sharedSecret is required when using hmacToken authentication');
    }
    if (authMethod == AuthMethod.apiKey && apiKey == null) {
      throw ArgumentError('apiKey is required when using apiKey authentication');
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

    final secretKey = config.secretKey ?? 
        (config.secretKeyEnv != null ? Platform.environment[config.secretKeyEnv!] : null);

    _endpointId = IrohFFI.createEndpoint(
      config.relayUrl,
      secretKey: secretKey,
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
  Future<http.Response> delete(String path, {Map<String, String>? headers}) async {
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

    final responseJson = IrohFFI.sendRequest(
      endpointId: _endpointId!,
      remoteEndpointId: config.endpointId,
      remoteAddrs: config.addrs,
      method: method,
      path: path,
      headers: requestHeaders,
      body: bodyBytes,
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

    final statusCode =
        int.parse(responseData['status_code'] as String? ?? '200');
    final responseBody = responseData['body'] as String? ?? '';

    final rawHeaders = responseData['headers'];
    final headersOut = <String, String>{};
    if (rawHeaders is Map) {
      rawHeaders.forEach((k, v) {
        if (k == null || v == null) return;
        headersOut[k.toString()] = v.toString();
      });
    }

    return http.Response(
      responseBody,
      statusCode,
      headers: headersOut,
    );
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
          headers['Authorization'] = IrohAuth.generateApiKeyHeader(config.apiKey!);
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
