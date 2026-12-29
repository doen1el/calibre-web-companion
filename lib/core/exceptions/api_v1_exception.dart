import 'dart:convert';

/// An error answer of `/api/v1`: `{"error": {"code": ..., "message": ...}}`.
class ApiV1Exception implements Exception {
  final int statusCode;
  final String code;
  final String message;

  const ApiV1Exception(this.statusCode, this.code, this.message);

  factory ApiV1Exception.fromResponse(int statusCode, String body) {
    try {
      final decoded = jsonDecode(body);
      final error = decoded is Map ? decoded['error'] : null;
      if (error is Map) {
        return ApiV1Exception(
          statusCode,
          error['code']?.toString() ?? '',
          error['message']?.toString() ?? 'Request failed',
        );
      }
    } on FormatException {
      // Not from the API, e.g. a proxy's error page.
    }
    return ApiV1Exception(statusCode, '', 'Request failed');
  }

  @override
  String toString() => '$message ($statusCode)';
}
