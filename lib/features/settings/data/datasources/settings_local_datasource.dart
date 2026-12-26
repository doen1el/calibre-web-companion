import 'dart:io';

import 'package:calibre_web_companion/core/utils/app_locale.dart';
import 'package:calibre_web_companion/core/utils/book_drop.dart';
import 'package:calibre_web_companion/features/download_service/data/downloader_request_headers.dart';
import 'package:calibre_web_companion/features/settings/data/models/book_details_action.dart';
import 'package:calibre_web_companion/features/settings/data/models/book_details_section.dart';
import 'package:calibre_web_companion/features/settings/data/models/discover_layout_config.dart';
import 'package:calibre_web_companion/features/settings/data/models/download_path_template.dart';
import 'package:calibre_web_companion/features/settings/data/models/download_schema.dart';
import 'package:calibre_web_companion/features/settings/data/models/settings_model.dart';
import 'package:calibre_web_companion/features/settings/data/models/theme_source.dart';
import 'package:flutter/material.dart';
import 'package:logger/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

class SettingsLocalDataSource {
  final SharedPreferences sharedPreferences;
  final Logger logger;

  SettingsLocalDataSource({
    required this.sharedPreferences,
    required this.logger,
  });

  Future<SettingsModel> getSettings() async {
    try {
      return SettingsModel.fromJson({
        'theme_mode': sharedPreferences.getInt('theme_mode') ?? 0,
        'theme_source': sharedPreferences.getInt('theme_source') ?? 0,
        'theme_color_key':
            sharedPreferences.getString('theme_color_key') ?? 'lightGreen',
        // Shelfmark is not offered on iOS (App Store guideline 5.2.3).
        'downloader_enabled':
            !Platform.isIOS &&
            (sharedPreferences.getBool('downloader_enabled') ?? false),
        'downloader_url': sharedPreferences.getString('downloader_url') ?? '',
        'downloader_username':
            sharedPreferences.getString('downloader_username') ?? '',
        'downloader_password':
            sharedPreferences.getString('downloader_password') ?? '',
        'downloader_use_sso_session':
            sharedPreferences.getBool(downloaderUseSsoSessionKey) ?? false,
        'is_sso_session': sharedPreferences.getBool('is_sso_session') ?? false,
        'send2ereader_enabled':
            sharedPreferences.getBool('send2ereader_enabled') ?? false,
        'send2ereader_url': migrateBookDropUrl(
          sharedPreferences.getString('send2ereader_url'),
        ),
        'default_download_path':
            sharedPreferences.getString('default_download_path') ?? '',
        'download_schema': sharedPreferences.getInt('download_schema') ?? 0,
        'download_path_template':
            sharedPreferences.getString('download_path_template') ??
            DownloadPathTemplate.defaultTemplate,
        'language_code':
            sharedPreferences.getString('language_code') ?? systemLanguageCode,
        'preferred_reader_format':
            sharedPreferences.getString('preferred_reader_format') ?? '',
        'show_read_now_button':
            sharedPreferences.getBool('show_read_now_button') ?? false,
        'show_send_to_ereader_button':
            sharedPreferences.getBool('show_send_to_ereader_button') ?? true,
        'store_read_now_send_to_ereader_on_device':
            sharedPreferences.getBool(
              'store_read_now_send_to_ereader_on_device',
            ) ??
            false,
        'webdav_url': sharedPreferences.getString('webdav_url') ?? '',
        'webdav_username': sharedPreferences.getString('webdav_username') ?? '',
        'webdav_password': sharedPreferences.getString('webdav_password') ?? '',
        'webdav_enabled': sharedPreferences.getBool('webdav_enabled') ?? false,
        'kosync_enabled': sharedPreferences.getBool('kosync_enabled') ?? false,
        'epub_scroll_direction':
            sharedPreferences.getString('epub_scroll_direction') ?? 'vertical',
        'is_eink_mode': sharedPreferences.getBool('is_eink_mode') ?? false,
        'text_scale': sharedPreferences.getDouble('text_scale') ?? 1.0,
        'book_actions_order':
            sharedPreferences.getStringList('book_actions_order') ??
            BookDetailsActionConfig.defaultOrder,
        'enabled_book_actions':
            sharedPreferences.getStringList('enabled_book_actions') ??
            BookDetailsActionConfig.defaultOrder,
        'book_details_sections_order':
            sharedPreferences.getStringList('book_details_sections_order') ??
            BookDetailsSectionConfig.defaultOrder,
        'enabled_book_details_sections':
            await _loadEnabledBookDetailsSections(),
        'discover_main_sections_order':
            sharedPreferences.getStringList('discover_main_sections_order') ??
            DiscoverLayoutConfig.defaultMainSectionsOrder,
        'enabled_discover_main_sections':
            sharedPreferences.getStringList('enabled_discover_main_sections') ??
            DiscoverLayoutConfig.defaultMainSectionsOrder,
        'discover_items_order':
            sharedPreferences.getStringList('discover_items_order') ??
            DiscoverLayoutConfig.defaultDiscoverItemsOrder,
        'enabled_discover_items':
            sharedPreferences.getStringList('enabled_discover_items') ??
            DiscoverLayoutConfig.defaultDiscoverItemsOrder,
        'category_items_order':
            sharedPreferences.getStringList('category_items_order') ??
            DiscoverLayoutConfig.defaultCategoryItemsOrder,
        'enabled_category_items':
            sharedPreferences.getStringList('enabled_category_items') ??
            DiscoverLayoutConfig.defaultCategoryItemsOrder,
      });
    } catch (e) {
      logger.e('Error getting settings: $e');
      throw Exception('Failed to get settings: $e');
    }
  }

  Future<void> saveThemeMode(ThemeMode mode) async {
    try {
      await sharedPreferences.setInt('theme_mode', mode.index);
    } catch (e) {
      logger.e('Error saving theme mode: $e');
      throw Exception('Failed to save theme mode: $e');
    }
  }

  Future<void> saveThemeSource(ThemeSource source) async {
    try {
      await sharedPreferences.setInt('theme_source', source.index);
    } catch (e) {
      logger.e('Error saving theme source: $e');
      throw Exception('Failed to save theme source: $e');
    }
  }

  Future<void> saveSelectedColor(String colorKey) async {
    try {
      await sharedPreferences.setString('theme_color_key', colorKey);
    } catch (e) {
      logger.e('Error saving selected color: $e');
      throw Exception('Failed to save selected color: $e');
    }
  }

  Future<void> saveDownloaderEnabled(bool enabled) async {
    try {
      await sharedPreferences.setBool('downloader_enabled', enabled);
    } catch (e) {
      logger.e('Error saving downloader enabled: $e');
      throw Exception('Failed to save downloader enabled: $e');
    }
  }

  Future<void> saveDownloaderUrl(String url) async {
    try {
      await sharedPreferences.setString('downloader_url', url);
    } catch (e) {
      logger.e('Error saving downloader URL: $e');
      throw Exception('Failed to save downloader URL: $e');
    }
  }

  Future<void> saveDownloaderCredentials(
    String username,
    String password,
  ) async {
    try {
      await sharedPreferences.setString('downloader_username', username);
      await sharedPreferences.setString('downloader_password', password);
    } catch (e) {
      logger.e('Error saving downloader credentials: $e');
      throw Exception('Failed to save downloader credentials: $e');
    }
  }

  Future<void> saveDownloaderUseSsoSession(bool enabled) async {
    try {
      await sharedPreferences.setBool(downloaderUseSsoSessionKey, enabled);
    } catch (e) {
      logger.e('Error saving downloader SSO session setting: $e');
      throw Exception('Failed to save downloader SSO session setting: $e');
    }
  }

  Future<void> saveDownloaderCookie(String cookie) async {
    await sharedPreferences.setString('downloader_cookie', cookie);
  }

  String? getDownloaderCookie() {
    return sharedPreferences.getString('downloader_cookie');
  }

  Future<void> saveSend2ereaderEnabled(bool enabled) async {
    try {
      await sharedPreferences.setBool('send2ereader_enabled', enabled);
    } catch (e) {
      logger.e('Error saving Send2Ereader enabled: $e');
      throw Exception('Failed to save Send2Ereader enabled: $e');
    }
  }

  Future<void> saveSend2ereaderUrl(String url) async {
    try {
      await sharedPreferences.setString('send2ereader_url', url);
    } catch (e) {
      logger.e('Error saving Send2Ereader URL: $e');
      throw Exception('Failed to save Send2Ereader URL: $e');
    }
  }

  Future<void> saveDefaultDownloadPath(String path) async {
    try {
      await sharedPreferences.setString('default_download_path', path);
    } catch (e) {
      logger.e('Error saving default download path: $e');
      throw Exception('Failed to save default download path: $e');
    }
  }

  Future<void> saveDownloadSchema(DownloadSchema schema) async {
    try {
      await sharedPreferences.setInt('download_schema', schema.index);
    } catch (e) {
      logger.e('Error saving download schema: $e');
      throw Exception('Failed to save download schema: $e');
    }
  }

  Future<void> saveDownloadPathTemplate(String template) async {
    try {
      await sharedPreferences.setString('download_path_template', template);
    } catch (e) {
      logger.e('Error saving download path template: $e');
      throw Exception('Failed to save download path template: $e');
    }
  }

  Future<void> submitFeedback(String title, String description) async {
    try {
      logger.i('Submitting feedback: $title');

      const owner = 'doen1el';
      const repo = 'calibre-web-companion';
      const issueUrl = 'https://github.com/$owner/$repo/issues/new';

      final queryParams = {
        'title': Uri.encodeComponent(title),
        'body': Uri.encodeComponent(description),
      };

      final urlWithParams =
          '$issueUrl?title=${queryParams['title']}&body=${queryParams['body']}';

      final Uri url = Uri.parse(urlWithParams);

      if (!await launchUrl(url, mode: LaunchMode.externalApplication)) {
        throw Exception('Could not launch GitHub issue form');
      }

      logger.i('Opened GitHub issue form in browser');
    } catch (e) {
      logger.e('Error submitting feedback: $e');
      throw Exception('Failed to submit feedback: $e');
    }
  }

  Future<void> saveLanguage(String language) async {
    try {
      await sharedPreferences.setString('language_code', language);
    } catch (e) {
      logger.e('Error saving language: $e');
      throw Exception('Failed to save language: $e');
    }
  }

  Future<String> getLanguage() async {
    try {
      return sharedPreferences.getString('language_code') ?? systemLanguageCode;
    } catch (e) {
      logger.e('Error getting language: $e');
      throw Exception('Failed to get language: $e');
    }
  }

  Future<void> buyMeACoffe() async {
    try {
      final Uri url = Uri.parse('https://buymeacoffee.com/doen1el');

      if (!await launchUrl(url)) {
        throw Exception('Could not launch $url');
      }

      logger.i('Opened in browser: $url');
    } catch (e) {
      logger.e('Error opening buy me a coffe page: $e');
      throw Exception('Error opening buy me a coffe page: $e');
    }
  }

  Future<void> savePreferredReaderFormat(String format) async {
    try {
      await sharedPreferences.setString('preferred_reader_format', format);
    } catch (e) {
      logger.e('Error saving preferred reader format: $e');
      throw Exception('Failed to save preferred reader format: $e');
    }
  }

  Future<void> saveShowReadNowButton(bool enabled) async {
    try {
      await sharedPreferences.setBool('show_read_now_button', enabled);
    } catch (e) {
      logger.e('Error saving show read now button: $e');
      throw Exception('Failed to save show read now button: $e');
    }
  }

  Future<void> saveStoreReadNowAndSendToEReaderOnDevice(bool enabled) async {
    try {
      await sharedPreferences.setBool(
        'store_read_now_send_to_ereader_on_device',
        enabled,
      );
    } catch (e) {
      logger.e('Error saving device storage mode for reader actions: $e');
      throw Exception(
        'Failed to save device storage mode for reader actions: $e',
      );
    }
  }

  Future<void> saveWebDavSyncEnabled(bool enabled) async {
    try {
      await sharedPreferences.setBool('webdav_enabled', enabled);
    } catch (e) {
      logger.e('Error saving WebDav sync enabled: $e');
      throw Exception('Failed to save WebDav sync enabled: $e');
    }
  }

  Future<void> saveKoSyncEnabled(bool enabled) async {
    try {
      await sharedPreferences.setBool('kosync_enabled', enabled);
    } catch (e) {
      logger.e('Error saving KOReader sync enabled: $e');
      throw Exception('Failed to save KOReader sync enabled: $e');
    }
  }

  Future<void> saveWebDavUrl(String url) async {
    try {
      await sharedPreferences.setString('webdav_url', url);
    } catch (e) {
      logger.e('Error saving WebDav URL: $e');
      throw Exception('Failed to save WebDav URL: $e');
    }
  }

  Future<void> saveWebDavCredentials(String username, String password) async {
    try {
      await sharedPreferences.setString('webdav_username', username);
      await sharedPreferences.setString('webdav_password', password);
    } catch (e) {
      logger.e('Error saving WebDav credentials: $e');
      throw Exception('Failed to save WebDav credentials: $e');
    }
  }

  Future<void> saveShowSendToEReaderButton(bool enabled) async {
    try {
      await sharedPreferences.setBool('show_send_to_ereader_button', enabled);
    } catch (e) {
      logger.e('Error saving SendToEReader button visibility: $e');
      throw Exception('Failed to save SendToEReader button visibility: $e');
    }
  }

  Future<void> saveEInkMode(bool enabled) async {
    try {
      await sharedPreferences.setBool('is_eink_mode', enabled);
    } catch (e) {
      logger.e('Error saving E-Ink mode: $e');
      throw Exception('Failed to save E-Ink mode: $e');
    }
  }

  Future<void> saveTextScale(double scale) async {
    try {
      await sharedPreferences.setDouble('text_scale', scale);
    } catch (e) {
      logger.e('Error saving text scale: $e');
      throw Exception('Failed to save text scale: $e');
    }
  }

  Future<void> saveBookActionsOrder(List<String> actionKeys) async {
    try {
      await sharedPreferences.setStringList('book_actions_order', actionKeys);
    } catch (e) {
      logger.e('Error saving book actions order: $e');
      throw Exception('Failed to save book actions order: $e');
    }
  }

  Future<void> saveEnabledBookActions(List<String> actionKeys) async {
    try {
      await sharedPreferences.setStringList('enabled_book_actions', actionKeys);
    } catch (e) {
      logger.e('Error saving enabled book actions: $e');
      throw Exception('Failed to save enabled book actions: $e');
    }
  }

  Future<void> saveBookDetailsSectionsOrder(List<String> sectionKeys) async {
    try {
      await sharedPreferences.setStringList(
        'book_details_sections_order',
        sectionKeys,
      );
    } catch (e) {
      logger.e('Error saving book details sections order: $e');
      throw Exception('Failed to save book details sections order: $e');
    }
  }

  Future<List<String>> _loadEnabledBookDetailsSections() async {
    final enabled = sharedPreferences.getStringList(
      'enabled_book_details_sections',
    );
    if (enabled == null) return BookDetailsSectionConfig.defaultOrder;

    final known =
        sharedPreferences.getStringList('known_book_details_sections') ??
        BookDetailsSectionConfig.legacySections;
    final migrated = BookDetailsSectionConfig.addNewSections(enabled, known);

    if (!known.toSet().containsAll(BookDetailsSectionConfig.defaultOrder)) {
      await saveEnabledBookDetailsSections(migrated);
    }
    return migrated;
  }

  Future<void> saveEnabledBookDetailsSections(List<String> sectionKeys) async {
    try {
      await sharedPreferences.setStringList(
        'enabled_book_details_sections',
        sectionKeys,
      );
      await sharedPreferences.setStringList(
        'known_book_details_sections',
        BookDetailsSectionConfig.defaultOrder,
      );
    } catch (e) {
      logger.e('Error saving enabled book details sections: $e');
      throw Exception('Failed to save enabled book details sections: $e');
    }
  }

  Future<void> saveDiscoverMainSectionsOrder(List<String> sectionKeys) async {
    try {
      await sharedPreferences.setStringList(
        'discover_main_sections_order',
        sectionKeys,
      );
    } catch (e) {
      logger.e('Error saving discover main sections order: $e');
      throw Exception('Failed to save discover main sections order: $e');
    }
  }

  Future<void> saveEnabledDiscoverMainSections(List<String> sectionKeys) async {
    try {
      await sharedPreferences.setStringList(
        'enabled_discover_main_sections',
        sectionKeys,
      );
    } catch (e) {
      logger.e('Error saving enabled discover main sections: $e');
      throw Exception('Failed to save enabled discover main sections: $e');
    }
  }

  Future<void> saveDiscoverItemsOrder(List<String> itemKeys) async {
    try {
      await sharedPreferences.setStringList('discover_items_order', itemKeys);
    } catch (e) {
      logger.e('Error saving discover items order: $e');
      throw Exception('Failed to save discover items order: $e');
    }
  }

  Future<void> saveEnabledDiscoverItems(List<String> itemKeys) async {
    try {
      await sharedPreferences.setStringList('enabled_discover_items', itemKeys);
    } catch (e) {
      logger.e('Error saving enabled discover items: $e');
      throw Exception('Failed to save enabled discover items: $e');
    }
  }

  Future<void> saveCategoryItemsOrder(List<String> itemKeys) async {
    try {
      await sharedPreferences.setStringList('category_items_order', itemKeys);
    } catch (e) {
      logger.e('Error saving category items order: $e');
      throw Exception('Failed to save category items order: $e');
    }
  }

  Future<void> saveEnabledCategoryItems(List<String> itemKeys) async {
    try {
      await sharedPreferences.setStringList('enabled_category_items', itemKeys);
    } catch (e) {
      logger.e('Error saving enabled category items: $e');
      throw Exception('Failed to save enabled category items: $e');
    }
  }
}
