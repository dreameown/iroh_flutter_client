# 安全指南 - 防止未授权访问

## 问题说明

默认情况下，**任何人只要知道 `endpointId` 就可以连接到你的 iroh endpoint**。这是因为：

1. `endpointId` 是公开的（从 `SecretKey` 派生，但一旦泄露，任何人都可以连接）
2. iroh 本身只提供传输层安全（TLS），不提供应用层认证
3. 没有机制验证连接者是否有权限访问你的服务

## 解决方案

### 方案 1: HMAC Token 认证（推荐）

使用共享密钥生成带时间戳的签名 token，服务端验证签名和时间戳。

**客户端配置：**

```dart
final config = ConnectConfig(
  endpointId: 'your-endpoint-id',
  relayUrl: 'https://relay.example.com/',
  authMethod: AuthMethod.hmacToken,
  sharedSecret: 'your-shared-secret-key-keep-it-secret', // 与服务端共享
);

final client = NasClient(config: config);
```

**服务端验证（示例）：**

```rust
// 在 nas-client-agent 的 listen 端添加验证
fn verify_auth_token(
    headers: &HashMap<String, String>,
    endpoint_id: &str,
    method: &str,
    path: &str,
    shared_secret: &str,
) -> bool {
    let token = headers.get("X-Iroh-Auth")?;
    IrohAuth::verify_token(
        token: token,
        shared_secret: shared_secret,
        endpoint_id: endpoint_id,
        method: method,
        path: path,
    )
}
```

**优点：**
- ✅ 每次请求都有唯一签名，防止重放攻击
- ✅ 时间戳验证防止过期 token
- ✅ 不需要存储 token，无状态验证

### 方案 2: API Key 认证（简单）

使用静态 API key，适合简单的访问控制。

**客户端配置：**

```dart
final config = ConnectConfig(
  endpointId: 'your-endpoint-id',
  relayUrl: 'https://relay.example.com/',
  authMethod: AuthMethod.apiKey,
  apiKey: 'your-api-key-here',
);

final client = NasClient(config: config);
```

**服务端验证：**

```rust
// 验证 Authorization header
fn verify_api_key(headers: &HashMap<String, String>, expected_key: &str) -> bool {
    let auth_header = headers.get("Authorization")?;
    let key = IrohAuth::extract_api_key(auth_header)?;
    key == expected_key
}
```

**优点：**
- ✅ 实现简单
- ✅ 适合内部服务

**缺点：**
- ⚠️ 如果 key 泄露，需要更换所有客户端
- ⚠️ 没有时间戳，无法防止重放攻击

### 方案 3: 自定义 ALPN（额外保护层）

使用不同的 ALPN 标识符来区分不同的应用，增加一层保护。

**修改 ALPN：**

```rust
// 在 rust/src/lib.rs 中
const ALPN: &[u8] = b"your-app/secure-tunnel/1"; // 使用唯一的 ALPN
```

**优点：**
- ✅ 即使知道 endpointId，如果 ALPN 不匹配也无法连接
- ✅ 可以区分不同的应用协议

**缺点：**
- ⚠️ ALPN 不是真正的安全机制，只是协议标识
- ⚠️ 需要客户端和服务端同时修改

### 方案 4: 白名单机制（服务端）

在服务端维护允许连接的 endpointId 白名单。

**实现示例：**

```rust
// 在服务端连接处理中
fn is_authorized_endpoint(endpoint_id: &EndpointId) -> bool {
    let whitelist = vec![
        EndpointId::from_str("authorized-id-1").unwrap(),
        EndpointId::from_str("authorized-id-2").unwrap(),
    ];
    whitelist.contains(endpoint_id)
}

// 在接受连接时检查
if !is_authorized_endpoint(&conn.remote_id()) {
    return Err("Unauthorized endpoint");
}
```

## 最佳实践

### 1. 多层防护

结合使用多种方案：

```dart
final config = ConnectConfig(
  endpointId: 'your-endpoint-id',
  relayUrl: 'https://relay.example.com/',
  authMethod: AuthMethod.hmacToken,  // 应用层认证
  sharedSecret: loadSecretFromSecureStorage(), // 从安全存储加载
);
```

### 2. 密钥管理

- ✅ **永远不要**在代码中硬编码密钥
- ✅ 使用环境变量或安全存储（如 Keychain/Keystore）
- ✅ 定期轮换密钥
- ✅ 不同环境使用不同密钥

### 3. 服务端验证

**必须在服务端验证所有请求：**

```rust
// 伪代码示例
async fn handle_request(req: HttpRequest) -> Result<HttpResponse> {
    // 1. 验证认证 token
    if !verify_auth_token(&req.headers, &req.endpoint_id, &req.method, &req.path) {
        return Err(HttpError::Unauthorized);
    }
    
    // 2. 可选：验证 endpointId 白名单
    if !is_authorized_endpoint(&req.endpoint_id) {
        return Err(HttpError::Forbidden);
    }
    
    // 3. 处理请求
    handle_authorized_request(req).await
}
```

### 4. 监控和日志

- 记录所有连接尝试
- 监控失败的认证尝试
- 设置异常连接告警

## 安全级别对比

| 方案 | 安全性 | 实现复杂度 | 推荐场景 |
|------|--------|-----------|---------|
| 无认证 | ⚠️ 低 | ✅ 简单 | 仅开发/测试 |
| API Key |⭐ 中 | ✅ 简单 | 内部服务 |
| HMAC Token | ⭐⭐⭐⭐ 高 | ⭐⭐ 中等 | 生产环境 |
| 白名单 + HMAC | ⭐⭐⭐⭐⭐ 很高 | ⭐⭐⭐ 复杂 | 高安全要求 |

## 总结

**生产环境必须使用认证机制！** 推荐使用 **HMAC Token 认证**，它提供了良好的安全性和实现复杂度平衡。

记住：**安全是一个多层次的问题，不要依赖单一机制。**
