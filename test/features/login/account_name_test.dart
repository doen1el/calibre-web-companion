import 'dart:convert';

import 'package:calibre_web_companion/core/services/api_service.dart';
import 'package:calibre_web_companion/features/login/data/datasources/login_remote_datasource.dart';
import 'package:calibre_web_companion/features/login/data/models/login_credentials.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const home = LoginCredentials(
    username: 'anna',
    password: 'pw',
    baseUrl: 'http://10.0.0.2:8083',
    serverType: 'calibreWeb',
  );

  LoginRemoteDataSource dataSource() => LoginRemoteDataSource(
    apiService: ApiService(),
    logger: Logger(level: Level.off),
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'saved_accounts': [
        jsonEncode(home.toJson()),
        jsonEncode(
          const LoginCredentials(
            username: 'anna',
            password: 'pw',
            baseUrl: 'https://books.example.org',
          ).toJson(),
        ),
      ],
    });
  });

  test('renaming names only the matching account', () async {
    await dataSource().renameAccount(home, '  Home library ');
    final accounts = await dataSource().getSavedAccounts();
    expect(accounts[0].name, 'Home library');
    expect(accounts[0].password, 'pw');
    expect(accounts[1].hasName, isFalse);
  });

  test('an empty name removes the name again', () async {
    await dataSource().renameAccount(home, 'Home');
    await dataSource().renameAccount(home, '   ');
    final accounts = await dataSource().getSavedAccounts();
    expect(accounts[0].hasName, isFalse);
    expect(
      jsonDecode(
        (await SharedPreferences.getInstance()).getStringList(
          'saved_accounts',
        )![0],
      ),
      isNot(contains('name')),
    );
  });

  test('entries saved before names existed still load', () {
    final legacy = LoginCredentials.fromJson(const {
      'username': 'u',
      'password': 'p',
      'baseUrl': 'http://x',
    });
    expect(legacy.hasName, isFalse);
    expect(legacy.toJson().containsKey('name'), isFalse);
  });
}
