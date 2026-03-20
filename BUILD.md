# Building Flutter Client with iroh FFI

## Prerequisites

- Rust toolchain (install from https://rustup.rs/)
- Flutter SDK
- Platform-specific build tools

## Building the Rust FFI Library

### For Desktop (Linux/macOS/Windows)

```bash
cd flutter-client/rust
cargo build --release
```

The library will be built as:
- Linux: `target/release/libiroh_flutter_ffi.so`
- macOS: `target/release/libiroh_flutter_ffi.dylib`
- Windows: `target/release/iroh_flutter_ffi.dll`

### For Android

```bash
cd flutter-client/rust

# Install Android targets
rustup target add aarch64-linux-android
rustup target add armv7-linux-androideabi
rustup target add x86_64-linux-android
rustup target add i686-linux-android

# Build for Android
cargo build --release --target aarch64-linux-android
cargo build --release --target armv7-linux-androideabi
cargo build --release --target x86_64-linux-android
cargo build --release --target i686-linux-android
```

Copy the `.so` files to your Flutter Android project:
```
android/app/src/main/jniLibs/
├── arm64-v8a/libiroh_flutter_ffi.so
├── armeabi-v7a/libiroh_flutter_ffi.so
├── x86_64/libiroh_flutter_ffi.so
└── x86/libiroh_flutter_ffi.so
```

### For iOS

```bash
cd flutter-client/rust

# Install iOS targets
rustup target add aarch64-apple-ios
rustup target add x86_64-apple-ios  # For simulator

# Build for iOS
cargo build --release --target aarch64-apple-ios
cargo build --release --target x86_64-apple-ios  # For simulator
```

Add the library to your Xcode project and configure linking.

## Flutter Integration

1. Copy the built library to your Flutter project
2. Update `pubspec.yaml` to include the dependency
3. Use the `NasClient` class in your Flutter code

## Testing

```bash
cd flutter-client
flutter test
```
