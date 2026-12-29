import 'package:calibre_web_companion/core/services/api_service.dart';
import 'package:calibre_web_companion/core/services/cwa_api_v1.dart';
import 'package:calibre_web_companion/features/shelf_details/data/models/shelf_details_model.dart';
import 'package:logger/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ShelfDetailsRemoteDataSource {
  final ApiService apiService;
  final Logger logger;
  final SharedPreferences preferences;

  ShelfDetailsRemoteDataSource({
    required this.apiService,
    required this.logger,
    required this.preferences,
  });

  CwaApiV1 get _apiV1 => CwaApiV1(api: apiService, logger: logger);

  Future<ShelfDetailsModel> getShelfDetails(
    String shelfId, {
    int offset = 0,
    bool isMagic = false,
  }) async {
    try {
      final serverType = preferences.getString('server_type');

      if (!isMagic &&
          (serverType == 'opds' ||
              serverType == 'grimmory' ||
              serverType == 'booklore')) {
        return await _getOpdsShelfDetails(shelfId);
      }

      return await apiService.opdsOrApiV1(
        () async => ShelfDetailsModel.fromFeedJson(
          await apiService.getXmlAsJson(
            endpoint: '/opds/${isMagic ? 'magicshelf' : 'shelf'}/$shelfId',
            authMethod: AuthMethod.auto,
            queryParams: offset > 0 ? {'offset': '$offset'} : const {},
          ),
        ),
        () => _apiV1.shelfDetails(shelfId, offset: offset, isMagic: isMagic),
      );
    } catch (e) {
      logger.e('Error fetching shelf details: $e');
      throw Exception('Failed to load shelf details: $e');
    }
  }

  Future<ShelfDetailsModel> _getOpdsShelfDetails(String shelfId) async {
    final response = await apiService.getXmlAsJson(
      endpoint: '/catalog',
      authMethod: AuthMethod.basic,
      queryParams: {'shelfId': shelfId},
    );

    return ShelfDetailsModel.fromFeedJson(response);
  }

  Future<bool> removeFromShelf(String shelfId, String bookId) async {
    try {
      if (await apiService.usesApiV1()) {
        await _apiV1.removeFromShelf(shelfId, bookId);
        return true;
      }

      final response = await apiService.post(
        endpoint: '/shelf/remove/$shelfId/$bookId',
        authMethod: AuthMethod.cookie,
        useCsrf: true,
        csrfTokenUrl: '/me',
        contentType: 'application/x-www-form-urlencoded',
      );

      return response.statusCode == 200 ||
          response.statusCode == 204 ||
          response.statusCode == 302;
    } catch (e) {
      logger.e('Error removing from shelf: $e');
      throw Exception('Failed to remove from shelf: $e');
    }
  }

  Future<bool> editShelf(
    String shelfId,
    String newShelfName, {
    bool isPublic = false,
  }) async {
    try {
      if (await apiService.usesApiV1()) {
        await _apiV1.editShelf(shelfId, newShelfName, isPublic: isPublic);
        return true;
      }

      final response = await apiService.post(
        endpoint: '/shelf/edit/$shelfId',
        authMethod: AuthMethod.cookie,
        body: {'title': newShelfName, if (isPublic) 'is_public': 'on'},
        useCsrf: true,
        contentType: 'application/x-www-form-urlencoded',
      );

      return response.statusCode == 302;
    } catch (e) {
      logger.e('Error editing shelf: $e');
      throw Exception('Failed to edit shelf: $e');
    }
  }

  Future<bool> deleteShelf(String shelfId) async {
    try {
      if (await apiService.usesApiV1()) {
        await _apiV1.deleteShelf(shelfId);
        return true;
      }

      final response = await apiService.post(
        endpoint: '/shelf/delete/$shelfId',
        authMethod: AuthMethod.cookie,
        useCsrf: true,
        csrfTokenUrl: '/me',
        contentType: 'application/x-www-form-urlencoded',
      );

      return response.statusCode == 302;
    } catch (e) {
      logger.e('Error deleting shelf: $e');
      throw Exception('Failed to delete shelf: $e');
    }
  }

  bool getIsOpds() {
    return preferences.getString('server_type') == 'opds' ||
        preferences.getString('server_type') == 'grimmory' ||
        preferences.getString('server_type') == 'booklore';
  }
}
