import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'backend_service.dart';

class AuthService {
  AuthService._();

  static final instance = AuthService._();

  static const FlutterSecureStorage _storage = FlutterSecureStorage();

  String? email;
  String? name;
  int? userId;
  String? token;
  String? lastError;

  bool get isLoggedIn => token != null && userId != null;

  /// Restores a saved login and validates its token with the backend.
  Future<void> restoreSession() async {
    try {
      final savedToken = await _storage.read(key: 'accessToken');
      final savedUserId = await _storage.read(key: 'userId');
      final savedEmail = await _storage.read(key: 'email');
      final savedName = await _storage.read(key: 'name');

      if (savedToken == null ||
          savedToken.isEmpty ||
          savedUserId == null ||
          int.tryParse(savedUserId) == null) {
        await logout();
        return;
      }

      token = savedToken;
      userId = int.parse(savedUserId);
      email = savedEmail;
      name = savedName;

      // A saved token must still be accepted by the backend.
      await BackendService.instance.fetchProfile(
        userId: userId!,
        token: token!,
      );
    } catch (_) {
      await logout();
    }
  }

  Future<bool> login(String email, String password) async {
    return _authenticate(
      ApiConfig.login,
      {
        'email': email.trim(),
        'password': password,
      },
    );
  }

  Future<bool> register(
    String name,
    String email,
    String password,
  ) async {
    return _authenticate(
      ApiConfig.register,
      {
        'name': name.trim(),
        'email': email.trim(),
        'password': password,
      },
    );
  }

  Future<bool> _authenticate(
    String endpoint,
    Map<String, dynamic> body,
  ) async {
    lastError = null;
    HttpClient? client;

    try {
      client = HttpClient()..connectionTimeout = const Duration(seconds: 10);

      final request = await client
          .postUrl(Uri.parse('${ApiConfig.baseUrl}$endpoint'))
          .timeout(const Duration(seconds: 12));

      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(body));

      final response =
          await request.close().timeout(const Duration(seconds: 15));

      final responseText = await response.transform(utf8.decoder).join();

      final data = responseText.isNotEmpty
          ? jsonDecode(responseText) as Map<String, dynamic>
          : <String, dynamic>{};

      if (response.statusCode != 200 && response.statusCode != 201) {
        lastError = data['message']?.toString() ??
            'Authentication failed (${response.statusCode}).';
        return false;
      }

      final receivedToken = data['accessToken']?.toString();
      final receivedUserId = data['userId'];

      if (receivedToken == null || receivedUserId == null) {
        lastError = 'Invalid authentication response from server.';
        return false;
      }

      token = receivedToken;
      userId = (receivedUserId as num).toInt();
      email = data['email']?.toString();
      name = data['name']?.toString();

      await _storage.write(key: 'accessToken', value: token);
      await _storage.write(key: 'userId', value: userId.toString());
      await _storage.write(key: 'email', value: email ?? '');
      await _storage.write(key: 'name', value: name ?? '');

      return true;
    } on SocketException {
      lastError = 'Cannot connect to NeuroCalm server. '
          'Check Wi-Fi and backend status.';
      return false;
    } on TimeoutException {
      lastError = 'The server took too long to respond.';
      return false;
    } catch (e) {
      lastError = 'Something went wrong: $e';
      return false;
    } finally {
      client?.close(force: true);
    }
  }

  Future<void> logout() async {
    token = null;
    userId = null;
    email = null;
    name = null;

    await _storage.deleteAll();
  }
}
