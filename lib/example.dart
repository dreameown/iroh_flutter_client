import 'package:flutter_client/flutter_client.dart';
import 'dart:io';

/// Example usage of the Flutter client for connecting to nas listener
void main() async {
  // Create connect configuration with authentication
  final config = ConnectConfig(
    endpointId: '9bc781ed13785e1f50c390bf172005d91614d79c7539e34883bcb77dacc51a33',
    relayUrl: 'https://relay.nexusgen.net/',
    secretKey: '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
    // Optional: add direct addresses for P2P connection
    // addrs: ['1.2.3.4:3100'],
    
    // IMPORTANT: Enable authentication to prevent unauthorized access
    // Option 1: HMAC Token authentication (recommended)
    authMethod: AuthMethod.hmacToken,
    sharedSecret: Platform.environment['IROH_SHARED_SECRET'] ?? 
                  'your-shared-secret-key-change-this',
    
    // Option 2: Simple API key authentication
    // authMethod: AuthMethod.apiKey,
    // apiKey: Platform.environment['IROH_API_KEY'] ?? 'your-api-key',
    
    // Option 3: No authentication (NOT recommended for production)
    // authMethod: AuthMethod.none,
  );

  // Create client (uses iroh FFI directly)
  final client = NasClient(config: config);

  try {
    // Initialize the endpoint
    print('Initializing iroh endpoint...');
    final initialized = await client.initialize();
    if (!initialized) {
      print('Failed to initialize endpoint');
      return;
    }

    print('Endpoint initialized successfully');

    // Make a GET request to the nas listener
    print('Making GET request to nas listener...');
    final response = await client.get('/');
    print('Response status: ${response.statusCode}');
    print('Response body: ${response.body}');

    // Make a POST request
    print('Making POST request...');
    final postResponse = await client.post(
      '/api/data',
      headers: {'Content-Type': 'application/json'},
      body: '{"key": "value"}',
    );
    print('POST Response status: ${postResponse.statusCode}');
    print('POST Response body: ${postResponse.body}');
  } catch (e) {
    print('Error making request: $e');
  } finally {
    // Clean up
    client.close();
    print('Client closed');
  }
}
