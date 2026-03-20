//! 服务端认证验证示例（Rust）
//! 
//! 这个文件展示了如何在服务端验证客户端的认证 token
//! 需要集成到你的 nas-client-agent listen 端

use std::collections::HashMap;
use std::time::{SystemTime, UNIX_EPOCH, Duration};

/// 验证 HMAC Token
/// 
/// # Arguments
/// * `token` - 客户端发送的 token，格式: "timestamp:signature"
/// * `shared_secret` - 共享密钥
/// * `endpoint_id` - 远程 endpoint ID
/// * `method` - HTTP 方法
/// * `path` - HTTP 路径
/// * `max_age_seconds` - token 最大有效期（秒），默认 300 秒
pub fn verify_hmac_token(
    token: &str,
    shared_secret: &str,
    endpoint_id: &str,
    method: &str,
    path: &str,
    max_age_seconds: u64,
) -> bool {
    let parts: Vec<&str> = token.split(':').collect();
    if parts.len() != 2 {
        return false;
    }
    
    let timestamp_str = parts[0];
    let signature = parts[1];
    
    // 解析时间戳
    let timestamp = match timestamp_str.parse::<u64>() {
        Ok(ts) => ts,
        Err(_) => return false,
    };
    
    // 检查时间戳是否过期
    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_millis() as u64;
    
    if now.saturating_sub(timestamp) > max_age_seconds * 1000 {
        return false; // Token 已过期
    }
    
    // 重新计算签名
    let message = format!("{}:{}:{}:{}", endpoint_id, method, path, timestamp_str);
    let expected_signature = calculate_hmac_sha256(shared_secret, &message);
    
    // 使用常量时间比较防止时序攻击
    constant_time_eq(signature.as_bytes(), expected_signature.as_bytes())
}

/// 验证 API Key
pub fn verify_api_key(auth_header: Option<&str>, expected_key: &str) -> bool {
    let header = match auth_header {
        Some(h) if h.starts_with("Bearer ") => &h[7..],
        _ => return false,
    };
    
    constant_time_eq(header.as_bytes(), expected_key.as_bytes())
}

/// 计算 HMAC-SHA256
fn calculate_hmac_sha256(key: &str, message: &str) -> String {
    use sha2::{Sha256, Hmac, Mac};
    
    let mut mac = Hmac::<Sha256>::new_from_slice(key.as_bytes())
        .expect("HMAC can take key of any size");
    mac.update(message.as_bytes());
    let result = mac.finalize();
    hex::encode(result.into_bytes())
}

/// 常量时间字符串比较（防止时序攻击）
fn constant_time_eq(a: &[u8], b: &[u8]) -> bool {
    if a.len() != b.len() {
        return false;
    }
    
    let mut result = 0u8;
    for (x, y) in a.iter().zip(b.iter()) {
        result |= x ^ y;
    }
    result == 0
}

/// 从 HTTP headers 中提取认证信息并验证
pub fn verify_request_auth(
    headers: &HashMap<String, String>,
    endpoint_id: &str,
    method: &str,
    path: &str,
    shared_secret: Option<&str>,
    api_key: Option<&str>,
) -> bool {
    // 优先使用 HMAC token 认证
    if let Some(secret) = shared_secret {
        if let Some(token) = headers.get("X-Iroh-Auth") {
            return verify_hmac_token(token, secret, endpoint_id, method, path, 300);
        }
    }
    
    // 回退到 API key 认证
    if let Some(expected_key) = api_key {
        if let Some(auth_header) = headers.get("Authorization") {
            return verify_api_key(Some(auth_header), expected_key);
        }
    }
    
    false
}

#[cfg(test)]
mod tests {
    use super::*;
    
    #[test]
    fn test_hmac_token_verification() {
        let shared_secret = "test-secret";
        let endpoint_id = "test-endpoint";
        let method = "GET";
        let path = "/api/data";
        
        // 生成 token（客户端逻辑）
        let timestamp = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_millis() as u64;
        let message = format!("{}:{}:{}:{}", endpoint_id, method, path, timestamp);
        let signature = calculate_hmac_sha256(shared_secret, &message);
        let token = format!("{}:{}", timestamp, signature);
        
        // 验证 token
        assert!(verify_hmac_token(
            &token,
            shared_secret,
            endpoint_id,
            method,
            path,
            300
        ));
        
        // 错误的签名应该失败
        let wrong_token = format!("{}:wrong-signature", timestamp);
        assert!(!verify_hmac_token(
            &wrong_token,
            shared_secret,
            endpoint_id,
            method,
            path,
            300
        ));
    }
    
    #[test]
    fn test_api_key_verification() {
        let expected_key = "my-api-key";
        
        assert!(verify_api_key(Some("Bearer my-api-key"), expected_key));
        assert!(!verify_api_key(Some("Bearer wrong-key"), expected_key));
        assert!(!verify_api_key(Some("Invalid format"), expected_key));
        assert!(!verify_api_key(None, expected_key));
    }
}
