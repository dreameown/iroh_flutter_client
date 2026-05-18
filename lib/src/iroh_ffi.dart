import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:convert';
import 'package:ffi/ffi.dart';

typedef _AsyncRequestCallbackNative = Void Function(
    Int64 requestId, Pointer<Utf8> resultJson);

/// FFI bindings for iroh Rust library
class IrohFFI {
  static DynamicLibrary? _lib;
  static bool _loggingInitialized = false;
  static int _nextAsyncRequestId = 0;
  static final _asyncRequestCompleters = <int, Completer<String?>>{};
  static late final NativeCallable<_AsyncRequestCallbackNative>
      _asyncRequestCallback =
      NativeCallable<_AsyncRequestCallbackNative>.listener(
    _handleAsyncRequestComplete,
  );

  static DynamicLibrary get lib {
    if (_lib != null) return _lib!;

    if (Platform.isAndroid) {
      _lib = DynamicLibrary.open('libiroh_flutter_ffi.so');
    } else if (Platform.isIOS) {
      _lib = DynamicLibrary.process();
    } else if (Platform.isLinux) {
      _lib = DynamicLibrary.open('libiroh_flutter_ffi.so');
    } else if (Platform.isMacOS) {
      _lib = DynamicLibrary.open('libiroh_flutter_ffi.dylib');
    } else if (Platform.isWindows) {
      _lib = DynamicLibrary.open('iroh_flutter_ffi.dll');
    } else {
      throw UnsupportedError('Platform not supported');
    }

    return _lib!;
  }

  // Function signatures
  static final _createEndpoint = lib.lookupFunction<
      Int64 Function(Pointer<Utf8> relayUrl, Pointer<Utf8> secretKey),
      int Function(Pointer<Utf8> relayUrl,
          Pointer<Utf8> secretKey)>('iroh_create_endpoint');

  static final _sendRequestWithProfile = lib.lookupFunction<
      Pointer<Utf8> Function(
        Int64 endpointId,
        Pointer<Utf8> remoteEndpointId,
        Pointer<Utf8> remoteAddrsJson,
        Pointer<Utf8> method,
        Pointer<Utf8> path,
        Pointer<Utf8> headersJson,
        Pointer<Uint8> body,
        IntPtr bodyLen,
        Pointer<Utf8> profile,
      ),
      Pointer<Utf8> Function(
        int endpointId,
        Pointer<Utf8> remoteEndpointId,
        Pointer<Utf8> remoteAddrsJson,
        Pointer<Utf8> method,
        Pointer<Utf8> path,
        Pointer<Utf8> headersJson,
        Pointer<Uint8> body,
        int bodyLen,
        Pointer<Utf8> profile,
      )>('iroh_send_request_with_profile');

  static final _sendRequestWithProfileAsync = lib.lookupFunction<
      Int32 Function(
        Int64 requestId,
        Int64 endpointId,
        Pointer<Utf8> remoteEndpointId,
        Pointer<Utf8> remoteAddrsJson,
        Pointer<Utf8> method,
        Pointer<Utf8> path,
        Pointer<Utf8> headersJson,
        Pointer<Uint8> body,
        IntPtr bodyLen,
        Pointer<Utf8> profile,
        Pointer<NativeFunction<_AsyncRequestCallbackNative>> callback,
      ),
      int Function(
        int requestId,
        int endpointId,
        Pointer<Utf8> remoteEndpointId,
        Pointer<Utf8> remoteAddrsJson,
        Pointer<Utf8> method,
        Pointer<Utf8> path,
        Pointer<Utf8> headersJson,
        Pointer<Uint8> body,
        int bodyLen,
        Pointer<Utf8> profile,
        Pointer<NativeFunction<_AsyncRequestCallbackNative>> callback,
      )>('iroh_send_request_with_profile_async');

  static final _connectWithProfile = lib.lookupFunction<
      Pointer<Utf8> Function(
        Int64 endpointId,
        Pointer<Utf8> remoteEndpointId,
        Pointer<Utf8> remoteAddrsJson,
        Pointer<Utf8> profile,
      ),
      Pointer<Utf8> Function(
        int endpointId,
        Pointer<Utf8> remoteEndpointId,
        Pointer<Utf8> remoteAddrsJson,
        Pointer<Utf8> profile,
      )>('iroh_connect_with_profile');

  static final _wsOpen = lib.lookupFunction<
      Pointer<Utf8> Function(
        Int64 endpointId,
        Pointer<Utf8> remoteEndpointId,
        Pointer<Utf8> remoteAddrsJson,
        Pointer<Utf8> path,
        Pointer<Utf8> headersJson,
        Pointer<Utf8> profile,
      ),
      Pointer<Utf8> Function(
        int endpointId,
        Pointer<Utf8> remoteEndpointId,
        Pointer<Utf8> remoteAddrsJson,
        Pointer<Utf8> path,
        Pointer<Utf8> headersJson,
        Pointer<Utf8> profile,
      )>('iroh_ws_open');

  static final _wsSend = lib.lookupFunction<
      Pointer<Utf8> Function(
        Int64 sessionId,
        Int32 isBinary,
        Pointer<Uint8> data,
        IntPtr dataLen,
      ),
      Pointer<Utf8> Function(
        int sessionId,
        int isBinary,
        Pointer<Uint8> data,
        int dataLen,
      )>('iroh_ws_send');

  static final _wsRead = lib.lookupFunction<
      Pointer<Utf8> Function(Int64 sessionId, Int64 timeoutMs),
      Pointer<Utf8> Function(int sessionId, int timeoutMs)>('iroh_ws_read');

  static final _wsClose = lib.lookupFunction<
      Pointer<Utf8> Function(
        Int64 sessionId,
        Int32 code,
        Pointer<Utf8> reason,
      ),
      Pointer<Utf8> Function(
        int sessionId,
        int code,
        Pointer<Utf8> reason,
      )>('iroh_ws_close');

  static final _sseOpen = lib.lookupFunction<
      Pointer<Utf8> Function(
        Int64 endpointId,
        Pointer<Utf8> remoteEndpointId,
        Pointer<Utf8> remoteAddrsJson,
        Pointer<Utf8> path,
        Pointer<Utf8> headersJson,
        Pointer<Utf8> profile,
      ),
      Pointer<Utf8> Function(
        int endpointId,
        Pointer<Utf8> remoteEndpointId,
        Pointer<Utf8> remoteAddrsJson,
        Pointer<Utf8> path,
        Pointer<Utf8> headersJson,
        Pointer<Utf8> profile,
      )>('iroh_sse_open');

  static final _sseOpenRequest = lib.lookupFunction<
      Pointer<Utf8> Function(
        Int64 endpointId,
        Pointer<Utf8> remoteEndpointId,
        Pointer<Utf8> remoteAddrsJson,
        Pointer<Utf8> method,
        Pointer<Utf8> path,
        Pointer<Utf8> headersJson,
        Pointer<Uint8> body,
        IntPtr bodyLen,
        Pointer<Utf8> profile,
      ),
      Pointer<Utf8> Function(
        int endpointId,
        Pointer<Utf8> remoteEndpointId,
        Pointer<Utf8> remoteAddrsJson,
        Pointer<Utf8> method,
        Pointer<Utf8> path,
        Pointer<Utf8> headersJson,
        Pointer<Uint8> body,
        int bodyLen,
        Pointer<Utf8> profile,
      )>('iroh_sse_open_request');

  static final _sseRead = lib.lookupFunction<
      Pointer<Utf8> Function(Int64 sessionId, Int64 timeoutMs),
      Pointer<Utf8> Function(int sessionId, int timeoutMs)>('iroh_sse_read');

  static final _sseClose = lib.lookupFunction<
      Pointer<Utf8> Function(Int64 sessionId),
      Pointer<Utf8> Function(int sessionId)>('iroh_sse_close');

  static final _freeString = lib.lookupFunction<
      Void Function(Pointer<Utf8> ptr),
      void Function(Pointer<Utf8> ptr)>('iroh_free_string');

  static final _closeEndpoint = lib.lookupFunction<
      Int32 Function(Int64 endpointId),
      int Function(int endpointId)>('iroh_close_endpoint');

  /// Initialize Rust logging and forward logs to Dart.
  ///
  /// Call this once during app startup (e.g., in main()).
  static void initLogging() {
    // Intentionally no-op. Pointer.fromFunction callbacks are only safe on
    // Dart-owned threads; async iroh work runs on Tokio native threads.
    _loggingInitialized = true;
  }

  /// Create a new iroh endpoint
  ///
  /// Returns endpoint handle ID, or -1 on error
  static int createEndpoint(String relayUrl, {String? secretKey}) {
    // Keep this hook for API compatibility; Rust logs are no longer forwarded
    // across native threads into Dart.
    if (!_loggingInitialized) {
      initLogging();
    }
    final relayUrlPtr = relayUrl.toNativeUtf8();
    final secretKeyPtr = secretKey?.toNativeUtf8() ?? nullptr;

    try {
      return _createEndpoint(relayUrlPtr, secretKeyPtr);
    } finally {
      malloc.free(relayUrlPtr);
      if (secretKey != null) {
        malloc.free(secretKeyPtr);
      }
    }
  }

  /// Send an HTTP request via iroh
  ///
  /// Returns a JSON string with response, or null on error
  static String? sendRequest({
    required int endpointId,
    required String remoteEndpointId,
    List<String>? remoteAddrs,
    required String method,
    required String path,
    Map<String, String>? headers,
    List<int>? body,
    String profile = 'api',
  }) {
    // Backward-compatible entrypoint; now delegates to profile-aware variant.
    return sendRequestWithProfile(
      endpointId: endpointId,
      remoteEndpointId: remoteEndpointId,
      remoteAddrs: remoteAddrs,
      method: method,
      path: path,
      profile: profile,
      headers: headers,
      body: body,
    );
  }

  /// Send an HTTP request via iroh using explicit profile (`api`/`file`).
  static String? sendRequestWithProfile({
    required int endpointId,
    required String remoteEndpointId,
    List<String>? remoteAddrs,
    required String method,
    required String path,
    required String profile,
    Map<String, String>? headers,
    List<int>? body,
  }) {
    final remoteEndpointIdPtr = remoteEndpointId.toNativeUtf8();
    final remoteAddrsJsonStr =
        remoteAddrs != null ? jsonEncode(remoteAddrs) : '[]';
    final remoteAddrsJsonPtr = remoteAddrsJsonStr.toNativeUtf8();
    final methodPtr = method.toNativeUtf8();
    final pathPtr = path.toNativeUtf8();
    final headersJsonStr = headers != null ? jsonEncode(headers) : '{}';
    final headersJsonPtr = headersJsonStr.toNativeUtf8();
    final profilePtr = profile.toNativeUtf8();

    Pointer<Uint8>? bodyPtr;
    int bodyLen = 0;
    if (body != null && body.isNotEmpty) {
      bodyPtr = malloc.allocate<Uint8>(body.length);
      final bodyList = bodyPtr.asTypedList(body.length);
      bodyList.setAll(0, body);
      bodyLen = body.length;
    }

    try {
      final resultPtr = _sendRequestWithProfile(
        endpointId,
        remoteEndpointIdPtr,
        remoteAddrsJsonPtr,
        methodPtr,
        pathPtr,
        headersJsonPtr,
        bodyPtr ?? nullptr,
        bodyLen,
        profilePtr,
      );

      if (resultPtr == nullptr) {
        return null;
      }

      final result = resultPtr.toDartString();
      _freeString(resultPtr);
      return result;
    } finally {
      malloc.free(remoteEndpointIdPtr);
      malloc.free(remoteAddrsJsonPtr);
      malloc.free(methodPtr);
      malloc.free(pathPtr);
      malloc.free(headersJsonPtr);
      malloc.free(profilePtr);
      if (bodyPtr != null) {
        malloc.free(bodyPtr);
      }
    }
  }

  /// Submit an HTTP request through Rust's async FFI entrypoint.
  ///
  /// The native function copies all input buffers before returning, then completes this
  /// future from a Tokio task via `NativeCallable.listener`.
  static Future<String?> sendRequestWithProfileAsync({
    required int endpointId,
    required String remoteEndpointId,
    List<String>? remoteAddrs,
    required String method,
    required String path,
    required String profile,
    Map<String, String>? headers,
    List<int>? body,
  }) {
    final requestId = ++_nextAsyncRequestId;
    final completer = Completer<String?>();
    _asyncRequestCompleters[requestId] = completer;

    final remoteEndpointIdPtr = remoteEndpointId.toNativeUtf8();
    final remoteAddrsJsonStr =
        remoteAddrs != null ? jsonEncode(remoteAddrs) : '[]';
    final remoteAddrsJsonPtr = remoteAddrsJsonStr.toNativeUtf8();
    final methodPtr = method.toNativeUtf8();
    final pathPtr = path.toNativeUtf8();
    final headersJsonStr = headers != null ? jsonEncode(headers) : '{}';
    final headersJsonPtr = headersJsonStr.toNativeUtf8();
    final profilePtr = profile.toNativeUtf8();

    Pointer<Uint8>? bodyPtr;
    int bodyLen = 0;
    if (body != null && body.isNotEmpty) {
      bodyPtr = malloc.allocate<Uint8>(body.length);
      bodyPtr.asTypedList(body.length).setAll(0, body);
      bodyLen = body.length;
    }

    try {
      final rc = _sendRequestWithProfileAsync(
        requestId,
        endpointId,
        remoteEndpointIdPtr,
        remoteAddrsJsonPtr,
        methodPtr,
        pathPtr,
        headersJsonPtr,
        bodyPtr ?? nullptr,
        bodyLen,
        profilePtr,
        _asyncRequestCallback.nativeFunction,
      );
      if (rc != 0) {
        _asyncRequestCompleters.remove(requestId);
        completer
            .completeError(Exception('Failed to submit async iroh request'));
      }
    } catch (e, st) {
      _asyncRequestCompleters.remove(requestId);
      completer.completeError(e, st);
    } finally {
      malloc.free(remoteEndpointIdPtr);
      malloc.free(remoteAddrsJsonPtr);
      malloc.free(methodPtr);
      malloc.free(pathPtr);
      malloc.free(headersJsonPtr);
      malloc.free(profilePtr);
      if (bodyPtr != null) {
        malloc.free(bodyPtr);
      }
    }

    return completer.future;
  }

  static void _handleAsyncRequestComplete(
    int requestId,
    Pointer<Utf8> resultJson,
  ) {
    final completer = _asyncRequestCompleters.remove(requestId);
    if (completer == null || completer.isCompleted) {
      if (resultJson != nullptr) _freeString(resultJson);
      return;
    }
    if (resultJson == nullptr) {
      completer.complete(null);
      return;
    }
    try {
      final result = resultJson.toDartString();
      _freeString(resultJson);
      completer.complete(result);
    } catch (e, st) {
      _freeString(resultJson);
      completer.completeError(e, st);
    }
  }

  /// Establish and cache a connection to a remote endpoint.
  ///
  /// Returns a JSON string: `{ "ok": true }` or `{ "error": {...} }`, or null on FFI failure.
  static String? connect({
    required int endpointId,
    required String remoteEndpointId,
    List<String>? remoteAddrs,
    String profile = 'api',
  }) {
    return connectWithProfile(
      endpointId: endpointId,
      remoteEndpointId: remoteEndpointId,
      remoteAddrs: remoteAddrs,
      profile: profile,
    );
  }

  /// Establish and cache connections for explicit profile (`api`/`file`).
  static String? connectWithProfile({
    required int endpointId,
    required String remoteEndpointId,
    List<String>? remoteAddrs,
    required String profile,
  }) {
    final remoteEndpointIdPtr = remoteEndpointId.toNativeUtf8();
    final remoteAddrsJsonStr =
        remoteAddrs != null ? jsonEncode(remoteAddrs) : '[]';
    final remoteAddrsJsonPtr = remoteAddrsJsonStr.toNativeUtf8();
    final profilePtr = profile.toNativeUtf8();

    try {
      final resultPtr = _connectWithProfile(
        endpointId,
        remoteEndpointIdPtr,
        remoteAddrsJsonPtr,
        profilePtr,
      );

      if (resultPtr == nullptr) {
        return null;
      }

      final result = resultPtr.toDartString();
      _freeString(resultPtr);
      return result;
    } finally {
      malloc.free(remoteEndpointIdPtr);
      malloc.free(remoteAddrsJsonPtr);
      malloc.free(profilePtr);
    }
  }

  static String? wsOpen({
    required int endpointId,
    required String remoteEndpointId,
    List<String>? remoteAddrs,
    required String path,
    Map<String, String>? headers,
    String profile = 'api',
  }) {
    final remoteEndpointIdPtr = remoteEndpointId.toNativeUtf8();
    final remoteAddrsJsonStr =
        remoteAddrs != null ? jsonEncode(remoteAddrs) : '[]';
    final remoteAddrsJsonPtr = remoteAddrsJsonStr.toNativeUtf8();
    final pathPtr = path.toNativeUtf8();
    final headersJsonStr = headers != null ? jsonEncode(headers) : '{}';
    final headersJsonPtr = headersJsonStr.toNativeUtf8();
    final profilePtr = profile.toNativeUtf8();
    try {
      final resultPtr = _wsOpen(
        endpointId,
        remoteEndpointIdPtr,
        remoteAddrsJsonPtr,
        pathPtr,
        headersJsonPtr,
        profilePtr,
      );
      if (resultPtr == nullptr) return null;
      final result = resultPtr.toDartString();
      _freeString(resultPtr);
      return result;
    } finally {
      malloc.free(remoteEndpointIdPtr);
      malloc.free(remoteAddrsJsonPtr);
      malloc.free(pathPtr);
      malloc.free(headersJsonPtr);
      malloc.free(profilePtr);
    }
  }

  static String? wsSend({
    required int sessionId,
    required bool isBinary,
    required List<int> data,
  }) {
    Pointer<Uint8>? dataPtr;
    final len = data.length;
    if (len > 0) {
      dataPtr = malloc.allocate<Uint8>(len);
      dataPtr.asTypedList(len).setAll(0, data);
    }
    try {
      final resultPtr = _wsSend(
        sessionId,
        isBinary ? 1 : 0,
        dataPtr ?? nullptr,
        len,
      );
      if (resultPtr == nullptr) return null;
      final result = resultPtr.toDartString();
      _freeString(resultPtr);
      return result;
    } finally {
      if (dataPtr != null) malloc.free(dataPtr);
    }
  }

  static String? wsRead({
    required int sessionId,
    int timeoutMs = 0,
  }) {
    final resultPtr = _wsRead(sessionId, timeoutMs);
    if (resultPtr == nullptr) return null;
    final result = resultPtr.toDartString();
    _freeString(resultPtr);
    return result;
  }

  static String? wsClose({
    required int sessionId,
    int code = 1000,
    String reason = '',
  }) {
    final reasonPtr = reason.toNativeUtf8();
    try {
      final resultPtr = _wsClose(sessionId, code, reasonPtr);
      if (resultPtr == nullptr) return null;
      final result = resultPtr.toDartString();
      _freeString(resultPtr);
      return result;
    } finally {
      malloc.free(reasonPtr);
    }
  }

  /// Open an SSE (Server-Sent Events) stream over iroh.
  ///
  /// Returns JSON: `{ "session_id": ..., "status_code": "...", "headers": {...} }`
  /// or `{ "error": {...} }`.
  static String? sseOpen({
    required int endpointId,
    required String remoteEndpointId,
    List<String>? remoteAddrs,
    required String path,
    Map<String, String>? headers,
    String profile = 'api',
  }) {
    final remoteEndpointIdPtr = remoteEndpointId.toNativeUtf8();
    final remoteAddrsJsonStr =
        remoteAddrs != null ? jsonEncode(remoteAddrs) : '[]';
    final remoteAddrsJsonPtr = remoteAddrsJsonStr.toNativeUtf8();
    final pathPtr = path.toNativeUtf8();
    final headersJsonStr = headers != null ? jsonEncode(headers) : '{}';
    final headersJsonPtr = headersJsonStr.toNativeUtf8();
    final profilePtr = profile.toNativeUtf8();
    try {
      final resultPtr = _sseOpen(
        endpointId,
        remoteEndpointIdPtr,
        remoteAddrsJsonPtr,
        pathPtr,
        headersJsonPtr,
        profilePtr,
      );
      if (resultPtr == nullptr) return null;
      final result = resultPtr.toDartString();
      _freeString(resultPtr);
      return result;
    } finally {
      malloc.free(remoteEndpointIdPtr);
      malloc.free(remoteAddrsJsonPtr);
      malloc.free(pathPtr);
      malloc.free(headersJsonPtr);
      malloc.free(profilePtr);
    }
  }

  /// Open an SSE stream using an arbitrary HTTP method and optional body.
  ///
  /// Useful for `POST` streaming endpoints (AI chat).
  static String? sseOpenRequest({
    required int endpointId,
    required String remoteEndpointId,
    List<String>? remoteAddrs,
    required String method,
    required String path,
    Map<String, String>? headers,
    List<int>? body,
    String profile = 'api',
  }) {
    final remoteEndpointIdPtr = remoteEndpointId.toNativeUtf8();
    final remoteAddrsJsonStr =
        remoteAddrs != null ? jsonEncode(remoteAddrs) : '[]';
    final remoteAddrsJsonPtr = remoteAddrsJsonStr.toNativeUtf8();
    final methodPtr = method.toNativeUtf8();
    final pathPtr = path.toNativeUtf8();
    final headersJsonStr = headers != null ? jsonEncode(headers) : '{}';
    final headersJsonPtr = headersJsonStr.toNativeUtf8();
    final profilePtr = profile.toNativeUtf8();

    Pointer<Uint8>? bodyPtr;
    int bodyLen = 0;
    if (body != null && body.isNotEmpty) {
      bodyPtr = malloc.allocate<Uint8>(body.length);
      bodyPtr.asTypedList(body.length).setAll(0, body);
      bodyLen = body.length;
    }

    try {
      final resultPtr = _sseOpenRequest(
        endpointId,
        remoteEndpointIdPtr,
        remoteAddrsJsonPtr,
        methodPtr,
        pathPtr,
        headersJsonPtr,
        bodyPtr ?? nullptr,
        bodyLen,
        profilePtr,
      );
      if (resultPtr == nullptr) return null;
      final result = resultPtr.toDartString();
      _freeString(resultPtr);
      return result;
    } finally {
      malloc.free(remoteEndpointIdPtr);
      malloc.free(remoteAddrsJsonPtr);
      malloc.free(methodPtr);
      malloc.free(pathPtr);
      malloc.free(headersJsonPtr);
      malloc.free(profilePtr);
      if (bodyPtr != null) malloc.free(bodyPtr);
    }
  }

  /// Read the next SSE event (or timeout/eof/partial) from an SSE session.
  ///
  /// Returns JSON:
  /// - `{ "type":"event", "event":"message", "data":"...", ... }`
  /// - `{ "type":"timeout" }`
  /// - `{ "type":"eof" }`
  /// - `{ "type":"partial", "bytes_buffered": N }`
  /// - `{ "error": {...} }`
  static String? sseRead({
    required int sessionId,
    int timeoutMs = 30000,
  }) {
    final resultPtr = _sseRead(sessionId, timeoutMs);
    if (resultPtr == nullptr) return null;
    final result = resultPtr.toDartString();
    _freeString(resultPtr);
    return result;
  }

  /// Close an SSE session.
  static String? sseClose({
    required int sessionId,
  }) {
    final resultPtr = _sseClose(sessionId);
    if (resultPtr == nullptr) return null;
    final result = resultPtr.toDartString();
    _freeString(resultPtr);
    return result;
  }

  /// Close an endpoint
  static bool closeEndpoint(int endpointId) {
    return _closeEndpoint(endpointId) == 0;
  }
}
