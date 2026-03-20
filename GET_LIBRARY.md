# 如何获取 .so / .dylib 库文件

## 快速开始

### macOS

```bash
cd flutter-client/rust
cargo build --release
```

库文件位置：`target/release/libiroh_flutter_ffi.dylib`

### Linux

```bash
cd flutter-client/rust
cargo build --release
```

库文件位置：`target/release/libiroh_flutter_ffi.so`

### Windows

```bash
cd flutter-client\rust
cargo build --release
```

库文件位置：`target\release\iroh_flutter_ffi.dll`

## 详细步骤

### 1. 确保 Rust 已安装

```bash
rustc --version
cargo --version
```

如果没有安装，访问 https://rustup.rs/

### 2. 进入 Rust 项目目录

```bash
cd flutter-client/rust
```

### 3. 构建库文件

#### macOS / Linux / Windows (桌面平台)

```bash
cargo build --release
```

构建完成后，库文件会在：
- **macOS**: `target/release/libiroh_flutter_ffi.dylib`
- **Linux**: `target/release/libiroh_flutter_ffi.so`  
- **Windows**: `target/release/iroh_flutter_ffi.dll`

#### Android

首先安装 Android 目标：

```bash
rustup target add aarch64-linux-android
rustup target add armv7-linux-androideabi
rustup target add x86_64-linux-android
rustup target add i686-linux-android
```

然后构建：

```bash
cargo build --release --target aarch64-linux-android
cargo build --release --target armv7-linux-androideabi
cargo build --release --target x86_64-linux-android
cargo build --release --target i686-linux-android
```

库文件位置：
- `target/aarch64-linux-android/release/libiroh_flutter_ffi.so`
- `target/armv7-linux-androideabi/release/libiroh_flutter_ffi.so`
- `target/x86_64-linux-android/release/libiroh_flutter_ffi.so`
- `target/i686-linux-android/release/libiroh_flutter_ffi.so`

#### iOS

首先安装 iOS 目标：

```bash
rustup target add aarch64-apple-ios      # iOS 设备
rustup target add x86_64-apple-ios       # iOS 模拟器
```

然后构建：

```bash
cargo build --release --target aarch64-apple-ios
cargo build --release --target x86_64-apple-ios
```

库文件位置：
- `target/aarch64-apple-ios/release/libiroh_flutter_ffi.a` (静态库)
- `target/x86_64-apple-ios/release/libiroh_flutter_ffi.a` (静态库)

**注意**: iOS 使用静态库 `.a` 文件，不是动态库。

## 使用构建脚本

我们提供了便捷的构建脚本：

### macOS / Linux

```bash
cd flutter-client/rust
./build.sh
```

### Android

```bash
cd flutter-client/rust
./build-android.sh
```

### iOS

```bash
cd flutter-client/rust
./build-ios.sh
```

## 验证库文件

构建完成后，可以验证库文件：

```bash
# macOS/Linux - 查看文件信息
file target/release/libiroh_flutter_ffi.*

# macOS/Linux - 查看导出的符号
nm target/release/libiroh_flutter_ffi.* | grep iroh

# Android - 检查架构
file target/aarch64-linux-android/release/libiroh_flutter_ffi.so
```

## 在 Flutter 项目中使用

### macOS

将 `.dylib` 文件复制到：
```
your_flutter_app/macos/Frameworks/libiroh_flutter_ffi.dylib
```

### Linux

将 `.so` 文件复制到：
```
your_flutter_app/linux/libiroh_flutter_ffi.so
```

### Android

将 `.so` 文件复制到对应的 ABI 目录：
```
your_flutter_app/android/app/src/main/jniLibs/
├── arm64-v8a/libiroh_flutter_ffi.so
├── armeabi-v7a/libiroh_flutter_ffi.so
├── x86_64/libiroh_flutter_ffi.so
└── x86/libiroh_flutter_ffi.so
```

### iOS

1. 在 Xcode 中打开你的 Flutter iOS 项目
2. 将 `.a` 文件添加到项目中
3. 在 Build Phases → Link Binary With Libraries 中添加库

## 常见问题

### 问题：找不到 iroh crate

**解决**: 确保在项目根目录运行构建，或者使用绝对路径引用 iroh：

```toml
iroh = { path = "../../iroh" }
```

### 问题：Android 构建失败

**解决**: 
1. 确保已安装 Android NDK
2. 设置环境变量：
   ```bash
   export ANDROID_NDK_HOME=/path/to/android-ndk
   ```

### 问题：iOS 构建失败

**解决**: 
1. 确保已安装 Xcode
2. 安装命令行工具：
   ```bash
   xcode-select --install
   ```

### 问题：网络错误（下载依赖失败）

**解决**: 
1. 检查网络连接
2. 使用国内镜像（如果在中国）：
   ```bash
   export RUSTUP_DIST_SERVER=https://mirrors.ustc.edu.cn/rust-static
   export RUSTUP_UPDATE_ROOT=https://mirrors.ustc.edu.cn/rust-static/rustup
   ```

## 完整示例

### macOS 完整流程

```bash
# 1. 进入目录
cd flutter-client/rust

# 2. 构建
cargo build --release

# 3. 验证
ls -lh target/release/libiroh_flutter_ffi.dylib
file target/release/libiroh_flutter_ffi.dylib

# 4. 复制到 Flutter 项目（示例）
cp target/release/libiroh_flutter_ffi.dylib ../your_flutter_app/macos/Frameworks/
```

### Android 完整流程

```bash
# 1. 进入目录
cd flutter-client/rust

# 2. 安装目标
rustup target add aarch64-linux-android armv7-linux-androideabi x86_64-linux-android i686-linux-android

# 3. 构建所有架构
cargo build --release --target aarch64-linux-android
cargo build --release --target armv7-linux-androideabi
cargo build --release --target x86_64-linux-android
cargo build --release --target i686-linux-android

# 4. 复制到 Flutter 项目（示例）
mkdir -p ../your_flutter_app/android/app/src/main/jniLibs/arm64-v8a
cp target/aarch64-linux-android/release/libiroh_flutter_ffi.so \
   ../your_flutter_app/android/app/src/main/jniLibs/arm64-v8a/
```
