import 'dart:convert';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';

/// Authentication utilities for securing iroh connections
class IrohAuth {
  /// Generate an authentication token using HMAC-SHA256
  /// 
  /// This creates a signed token that can be verified by the server
  /// to ensure the client has the shared secret.
  static String generateToken({
    required String sharedSecret,
    required String endpointId,
    required String method,
    required String path,
    String? timestamp,
  }) {
    timestamp ??= DateTime.now().toUtc().millisecondsSinceEpoch.toString();
    
    // Create a message to sign
    final message = '$endpointId:$method:$path:$timestamp';
    
    // Sign with HMAC-SHA256
    final key = utf8.encode(sharedSecret);
    final bytes = utf8.encode(message);
    final hmac = Hmac(sha256, key);
    final digest = hmac.convert(bytes);
    
    // Return token in format: timestamp:signature
    return '$timestamp:${digest.toString()}';
  }

  /// Verify an authentication token
  static bool verifyToken({
    required String token,
    required String sharedSecret,
    required String endpointId,
    required String method,
    required String path,
    Duration maxAge = const Duration(minutes: 5),
  }) {
    try {
      final parts = token.split(':');
      if (parts.length != 2) return false;
      
      final timestamp = parts[0];
      final signature = parts[1];
      
      // Check timestamp freshness
      final tokenTime = DateTime.fromMillisecondsSinceEpoch(
        int.parse(timestamp),
        isUtc: true,
      );
      final now = DateTime.now().toUtc();
      if (now.difference(tokenTime) > maxAge) {
        return false; // Token expired
      }
      
      // Recreate the message and verify signature
      final message = '$endpointId:$method:$path:$timestamp';
      final key = utf8.encode(sharedSecret);
      final bytes = utf8.encode(message);
      final hmac = Hmac(sha256, key);
      final expectedDigest = hmac.convert(bytes);
      
      return signature == expectedDigest.toString();
    } catch (e) {
      return false;
    }
  }

  /// Generate a simple API key header value
  /// 
  /// For simpler use cases, you can use a static API key
  static String generateApiKeyHeader(String apiKey) {
    return 'Bearer $apiKey';
  }

  /// Extract API key from Authorization header
  static String? extractApiKey(String? authHeader) {
    if (authHeader == null || !authHeader.startsWith('Bearer ')) {
      return null;
    }
    return authHeader.substring(7);
  }
}
