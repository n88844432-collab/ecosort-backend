import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class AuthService {
// Purani line: final String baseUrl = "http://10.0.2.2:5000/api/auth";
// Nayi line 👇
  final String baseUrl = "http://192.168.100.5:5000/api/auth";
  final _storage = const FlutterSecureStorage();

  // 1. Traditional Email/Password Login
  Future<bool> loginWithEmail(String email, String password) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrl/login'),
        headers: {"Content-Type": "application/json"},
        body: jsonEncode({"email": email, "password": password}),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        // JWT Token ko phone ki secure storage mein save kar rahe hain
        await _storage.write(key: "token", value: data['token']);
        return true;
      } else {
        print("Login Failed: ${response.body}");
        return false;
      }
    } catch (e) {
      print("Error during login: $e");
      return false;
    }
  }

  // 2. Social Login (Google / Facebook)
  Future<bool> loginWithSocial(String name, String email, String socialId) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrl/social-login'),
        headers: {"Content-Type": "application/json"},
        body: jsonEncode({
          "name": name,
          "email": email,
          "socialId": socialId,
        }),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        await _storage.write(key: "token", value: data['token']);
        return true;
      } else {
        print("Social Login Failed: ${response.body}");
        return false;
      }
    } catch (e) {
      print("Error during social login: $e");
      return false;
    }
  }
}