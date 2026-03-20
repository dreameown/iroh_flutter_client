# Flutter Client for NAS Listener

This Flutter client provides direct iroh integration for connecting to a nas listener via iroh relay server, without requiring external processes.

## Features

- Direct iroh integration via FFI (no external proxy process needed)
- HTTP client wrapper for easy request handling
- Full iroh endpoint management

## Architecture

The client consists of:
- **Rust FFI Library** (`rust/`): Provides C-compatible FFI bindings for iroh
- **Dart FFI Bindings** (`lib/src/iroh_ffi.dart`): Dart wrapper for the Rust FFI
- **Flutter Client** (`lib/flutter_client.dart`): High-level API for making requests

## Building

### Build Rust FFI Library

```bash
cd flutter-client/rust
cargo build --release
```

The library will be built as:
- Linux: `target/release/libiroh_flutter_ffi.so`
- macOS: `target/release/libiroh_flutter_ffi.dylib`
- Windows: `target/release/iroh_flutter_ffi.dll`
- Android/iOS: Platform-specific libraries

### Flutter Integration

1. Copy the built library to your Flutter project's platform-specific directories:
   - Android: `android/app/src/main/jniLibs/<abi>/libiroh_flutter_ffi.so`
   - iOS: Add to Xcode project and link
   - Desktop: Place in appropriate location

2. Add dependencies to `pubspec.yaml`:
   ```yaml
   dependencies:
     flutter_client:
       path: ../flutter-client
   ```

## Usage

### Basic Usage

```dart
import 'package:flutter_client/flutter_client.dart';

// Create configuration
final config = ConnectConfig(
  endpointId: 'YOUR_ENDPOINT_ID',
  relayUrl: 'https://YOUR_RELAY_DOMAIN',
);

// Create client
final client = NasClient(config: config);

// Initialize the endpoint
await client.initialize();

// Make requests
final response = await client.get('/api/data');
print('Response: ${response.body}');

// Clean up
client.close();
```

### Making Requests

The `NasClient` class provides methods for all HTTP methods:

- `get(path, {headers})` - GET request
- `post(path, {headers, body})` - POST request
- `put(path, {headers, body})` - PUT request
- `delete(path, {headers})` - DELETE request
- `patch(path, {headers, body})` - PATCH request
- `request(method, path, {headers, body})` - Custom request

### Configuration Options

```dart
final config = ConnectConfig(
  endpointId: 'YOUR_ENDPOINT_ID',
  relayUrl: 'https://YOUR_RELAY_DOMAIN',
  addrs: ['1.2.3.4:3100'], // Optional: direct addresses for P2P
  secretKey: 'hex_string', // Optional: secret key as hex
  secretKeyEnv: 'IROH_SECRET_KEY', // Optional: env var name
);
```

## Requirements

- Rust toolchain (for building FFI library)
- Flutter SDK
- Access to the nas listener endpoint ID and relay URL

## FFI API

The Rust FFI library exposes the following functions:

- `iroh_create_endpoint(relay_url, secret_key)` - Create endpoint
- `iroh_send_request(...)` - Send HTTP request
- `iroh_close_endpoint(endpoint_id)` - Close endpoint
- `iroh_free_string(ptr)` - Free returned string

## Notes

- The endpoint is automatically initialized on first request if not explicitly initialized
- Make sure to call `close()` when done to free resources
- The FFI library handles all iroh connection management internally
