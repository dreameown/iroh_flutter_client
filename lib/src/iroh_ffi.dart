import 'dart:ffi';
import 'dart:io';
import 'dart:convert';
import 'package:ffi/ffi.dart';

// C signature: void callback(int level, const char* msg);
typedef _LogCallbackNative = Void Function(Int32 level, Pointer<Utf8> msg);
typedef LogCallback = void Function(int level, Pointer<Utf8> msg);

/// FFI bindings for iroh Rust library
class IrohFFI {
  static DynamicLibrary? _lib;
  static bool _loggingInitialized = false;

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
  static final _createEndpoint = lib
      .lookupFunction<
        Int64 Function(Pointer<Utf8> relayUrl, Pointer<Utf8> secretKey),
        int Function(Pointer<Utf8> relayUrl, Pointer<Utf8> secretKey)
      >('iroh_create_endpoint');

  static final _sendRequest = lib
      .lookupFunction<
        Pointer<Utf8> Function(
          Int64 endpointId,
          Pointer<Utf8> remoteEndpointId,
          Pointer<Utf8> remoteAddrsJson,
          Pointer<Utf8> method,
          Pointer<Utf8> path,
          Pointer<Utf8> headersJson,
          Pointer<Uint8> body,
          IntPtr bodyLen,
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
        )
      >('iroh_send_request');

  static final _sendRequestWithProfile = lib
      .lookupFunction<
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
        )
      >('iroh_send_request_with_profile');

  static final _connect = lib
      .lookupFunction<
        Pointer<Utf8> Function(
          Int64 endpointId,
          Pointer<Utf8> remoteEndpointId,
          Pointer<Utf8> remoteAddrsJson,
        ),
        Pointer<Utf8> Function(
          int endpointId,
          Pointer<Utf8> remoteEndpointId,
          Pointer<Utf8> remoteAddrsJson,
        )
      >('iroh_connect');

  static final _connectWithProfile = lib
      .lookupFunction<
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
        )
      >('iroh_connect_with_profile');

  static final _freeString = lib
      .lookupFunction<
        Void Function(Pointer<Utf8> ptr),
        void Function(Pointer<Utf8> ptr)
      >('iroh_free_string');

  static final _closeEndpoint = lib
      .lookupFunction<
        Int32 Function(Int64 endpointId),
        int Function(int endpointId)
      >('iroh_close_endpoint');

  static final _setLogCallback = lib
      .lookupFunction<
        Void Function(Pointer<NativeFunction<_LogCallbackNative>>),
        void Function(Pointer<NativeFunction<_LogCallbackNative>>)
      >('iroh_set_log_callback');

  // Default implementation: print Rust logs to Flutter console.
  static void _defaultLogHandler(int level, Pointer<Utf8> msg) {
    final text = msg.toDartString();
    // You can adjust formatting / mapping of level (0=debug,1=info,2=warn,3=error etc.)
    print('[RUST][$level] $text');
  }

  /// Initialize Rust logging and forward logs to Dart.
  ///
  /// Call this once during app startup (e.g., in main()).
  static void initLogging() {
    final cb = Pointer.fromFunction<_LogCallbackNative>(_defaultLogHandler);
    _setLogCallback(cb);
    _loggingInitialized = true;
  }

  /// Create a new iroh endpoint
  ///
  /// Returns endpoint handle ID, or -1 on error
  static int createEndpoint(String relayUrl, {String? secretKey}) {
    // Ensure we get Rust-side stage logs by default.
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
    final remoteAddrsJsonStr = remoteAddrs != null
        ? jsonEncode(remoteAddrs)
        : '[]';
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
    final remoteAddrsJsonStr = remoteAddrs != null
        ? jsonEncode(remoteAddrs)
        : '[]';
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

  /// Close an endpoint
  static bool closeEndpoint(int endpointId) {
    return _closeEndpoint(endpointId) == 0;
  }
}
