import 'package:calibre_web_companion/core/utils/app_locale.dart';
import 'package:calibre_web_companion/core/utils/book_drop.dart';
import 'package:calibre_web_companion/features/settings/data/models/download_path_template.dart';
import 'package:calibre_web_companion/features/settings/data/models/download_schema.dart';
import 'package:calibre_web_companion/features/settings/data/models/predefined_colors.dart';
import 'package:calibre_web_companion/features/settings/data/models/theme_source.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter/material.dart';

enum SettingsStatus { initial, loading, loaded, error }

enum SettingsFeedbackStatus { initial, loading, success, error }

enum ConnectionTestStatus { initial, loading, success, error }

class SettingsState extends Equatable {
  final SettingsStatus status;
  final SettingsFeedbackStatus feedbackStatus;
  final ThemeMode themeMode;
  final ThemeSource themeSource;
  final String selectedColorKey;
  final bool isDownloaderEnabled;
  final String downloaderUrl;
  final String downloaderUsername;
  final String downloaderPassword;
  final bool useSsoSessionForDownloader;
  final bool isSsoSession;
  final bool isSend2ereaderEnabled;
  final String send2ereaderUrl;
  final String defaultDownloadPath;
  final DownloadSchema downloadSchema;
  final String downloadPathTemplate;
  final String? errorMessage;
  final String? appVersion;
  final String? buildNumber;
  final String? languageCode;

  /// Lower-cased format, or empty to ask every time.
  final String preferredReaderFormat;
  final bool showReadNowButton;
  final bool showSendToEReaderButton;
  final bool storeReadNowAndSendToEReaderOnDevice;
  final bool isWebDavSyncEnabled;
  final bool isKoSyncEnabled;
  final String webDavUrl;
  final String webDavUsername;
  final String webDavPassword;
  final bool isEInkMode;
  final double textScale;
  final List<String> bookActionsOrder;
  final List<String> enabledBookActions;
  final List<String> bookDetailsSectionsOrder;
  final List<String> enabledBookDetailsSections;
  final List<String> discoverMainSectionsOrder;
  final List<String> enabledDiscoverMainSections;
  final List<String> discoverItemsOrder;
  final List<String> enabledDiscoverItems;
  final List<String> categoryItemsOrder;
  final List<String> enabledCategoryItems;

  final ConnectionTestStatus downloaderTestStatus;
  final ConnectionTestStatus webDavTestStatus;
  final ConnectionTestStatus koSyncTestStatus;
  final String? koSyncTestMessage;
  final String? testErrorMessage;

  const SettingsState({
    this.status = SettingsStatus.initial,
    this.feedbackStatus = SettingsFeedbackStatus.initial,
    this.themeMode = ThemeMode.system,
    this.themeSource = ThemeSource.custom,
    this.selectedColorKey = 'lightGreen',
    this.isDownloaderEnabled = false,
    this.downloaderUrl = '',
    this.downloaderUsername = '',
    this.downloaderPassword = '',
    this.useSsoSessionForDownloader = false,
    this.isSsoSession = false,
    this.isSend2ereaderEnabled = false,
    this.send2ereaderUrl = defaultBookDropUrl,
    this.defaultDownloadPath = '',
    this.downloadSchema = DownloadSchema.flat,
    this.downloadPathTemplate = DownloadPathTemplate.defaultTemplate,
    this.errorMessage,
    this.appVersion,
    this.buildNumber,
    this.languageCode = systemLanguageCode,
    this.preferredReaderFormat = '',
    this.showReadNowButton = false,
    this.showSendToEReaderButton = true,
    this.storeReadNowAndSendToEReaderOnDevice = false,
    this.isWebDavSyncEnabled = false,
    this.isKoSyncEnabled = false,
    this.webDavUrl = '',
    this.webDavUsername = '',
    this.webDavPassword = '',
    this.isEInkMode = false,
    this.textScale = 1.0,
    this.bookActionsOrder = const [],
    this.enabledBookActions = const [],
    this.bookDetailsSectionsOrder = const [],
    this.enabledBookDetailsSections = const [],
    this.discoverMainSectionsOrder = const [],
    this.enabledDiscoverMainSections = const [],
    this.discoverItemsOrder = const [],
    this.enabledDiscoverItems = const [],
    this.categoryItemsOrder = const [],
    this.enabledCategoryItems = const [],
    this.downloaderTestStatus = ConnectionTestStatus.initial,
    this.webDavTestStatus = ConnectionTestStatus.initial,
    this.koSyncTestStatus = ConnectionTestStatus.initial,
    this.koSyncTestMessage,
    this.testErrorMessage,
  });

  MaterialColor get selectedColor =>
      PredefinedColors.predefinedColors[selectedColorKey] ?? Colors.lightGreen;

  SettingsState copyWith({
    SettingsStatus? status,
    SettingsFeedbackStatus? feedbackStatus,
    ThemeMode? themeMode,
    ThemeSource? themeSource,
    String? selectedColorKey,
    bool? isDownloaderEnabled,
    String? downloaderUrl,
    String? downloaderUsername,
    String? downloaderPassword,
    bool? useSsoSessionForDownloader,
    bool? isSsoSession,
    bool? isSend2ereaderEnabled,
    String? send2ereaderUrl,
    String? defaultDownloadPath,
    DownloadSchema? downloadSchema,
    String? downloadPathTemplate,
    String? errorMessage,
    String? appVersion,
    String? buildNumber,
    String? languageCode,
    String? preferredReaderFormat,
    bool? showReadNowButton,
    bool? showSendToEReaderButton,
    bool? storeReadNowAndSendToEReaderOnDevice,
    bool? isWebDavSyncEnabled,
    bool? isKoSyncEnabled,
    String? webDavUrl,
    String? webDavUsername,
    String? webDavPassword,
    bool? isEInkMode,
    double? textScale,
    List<String>? bookActionsOrder,
    List<String>? enabledBookActions,
    List<String>? bookDetailsSectionsOrder,
    List<String>? enabledBookDetailsSections,
    List<String>? discoverMainSectionsOrder,
    List<String>? enabledDiscoverMainSections,
    List<String>? discoverItemsOrder,
    List<String>? enabledDiscoverItems,
    List<String>? categoryItemsOrder,
    List<String>? enabledCategoryItems,
    ConnectionTestStatus? downloaderTestStatus,
    ConnectionTestStatus? webDavTestStatus,
    ConnectionTestStatus? koSyncTestStatus,
    String? koSyncTestMessage,
    String? testErrorMessage,
  }) {
    return SettingsState(
      status: status ?? this.status,
      feedbackStatus: feedbackStatus ?? this.feedbackStatus,
      themeMode: themeMode ?? this.themeMode,
      themeSource: themeSource ?? this.themeSource,
      selectedColorKey: selectedColorKey ?? this.selectedColorKey,
      isDownloaderEnabled: isDownloaderEnabled ?? this.isDownloaderEnabled,
      downloaderUrl: downloaderUrl ?? this.downloaderUrl,
      downloaderUsername: downloaderUsername ?? this.downloaderUsername,
      downloaderPassword: downloaderPassword ?? this.downloaderPassword,
      useSsoSessionForDownloader:
          useSsoSessionForDownloader ?? this.useSsoSessionForDownloader,
      isSsoSession: isSsoSession ?? this.isSsoSession,
      isSend2ereaderEnabled:
          isSend2ereaderEnabled ?? this.isSend2ereaderEnabled,
      send2ereaderUrl: send2ereaderUrl ?? this.send2ereaderUrl,
      defaultDownloadPath: defaultDownloadPath ?? this.defaultDownloadPath,
      downloadSchema: downloadSchema ?? this.downloadSchema,
      downloadPathTemplate: downloadPathTemplate ?? this.downloadPathTemplate,
      errorMessage: errorMessage,
      appVersion: appVersion ?? this.appVersion,
      buildNumber: buildNumber ?? this.buildNumber,
      languageCode: languageCode ?? this.languageCode,
      preferredReaderFormat:
          preferredReaderFormat ?? this.preferredReaderFormat,
      showReadNowButton: showReadNowButton ?? this.showReadNowButton,
      showSendToEReaderButton:
          showSendToEReaderButton ?? this.showSendToEReaderButton,
      storeReadNowAndSendToEReaderOnDevice:
          storeReadNowAndSendToEReaderOnDevice ??
          this.storeReadNowAndSendToEReaderOnDevice,
      isWebDavSyncEnabled: isWebDavSyncEnabled ?? this.isWebDavSyncEnabled,
      isKoSyncEnabled: isKoSyncEnabled ?? this.isKoSyncEnabled,
      webDavUrl: webDavUrl ?? this.webDavUrl,
      webDavUsername: webDavUsername ?? this.webDavUsername,
      webDavPassword: webDavPassword ?? this.webDavPassword,
      isEInkMode: isEInkMode ?? this.isEInkMode,
      textScale: textScale ?? this.textScale,
      bookActionsOrder: bookActionsOrder ?? this.bookActionsOrder,
      enabledBookActions: enabledBookActions ?? this.enabledBookActions,
      bookDetailsSectionsOrder:
          bookDetailsSectionsOrder ?? this.bookDetailsSectionsOrder,
      enabledBookDetailsSections:
          enabledBookDetailsSections ?? this.enabledBookDetailsSections,
      discoverMainSectionsOrder:
          discoverMainSectionsOrder ?? this.discoverMainSectionsOrder,
      enabledDiscoverMainSections:
          enabledDiscoverMainSections ?? this.enabledDiscoverMainSections,
      discoverItemsOrder: discoverItemsOrder ?? this.discoverItemsOrder,
      enabledDiscoverItems: enabledDiscoverItems ?? this.enabledDiscoverItems,
      categoryItemsOrder: categoryItemsOrder ?? this.categoryItemsOrder,
      enabledCategoryItems: enabledCategoryItems ?? this.enabledCategoryItems,
      downloaderTestStatus: downloaderTestStatus ?? this.downloaderTestStatus,
      webDavTestStatus: webDavTestStatus ?? this.webDavTestStatus,
      koSyncTestStatus: koSyncTestStatus ?? this.koSyncTestStatus,
      koSyncTestMessage: koSyncTestMessage ?? this.koSyncTestMessage,
      testErrorMessage: testErrorMessage,
    );
  }

  @override
  List<Object?> get props => [
    status,
    feedbackStatus,
    themeMode,
    themeSource,
    selectedColorKey,
    isDownloaderEnabled,
    downloaderUrl,
    downloaderUsername,
    downloaderPassword,
    useSsoSessionForDownloader,
    isSsoSession,
    isSend2ereaderEnabled,
    send2ereaderUrl,
    defaultDownloadPath,
    downloadSchema,
    downloadPathTemplate,
    errorMessage,
    appVersion,
    buildNumber,
    languageCode,
    preferredReaderFormat,
    showReadNowButton,
    showSendToEReaderButton,
    storeReadNowAndSendToEReaderOnDevice,
    isWebDavSyncEnabled,
    isKoSyncEnabled,
    webDavUrl,
    webDavUsername,
    webDavPassword,
    isEInkMode,
    textScale,
    bookActionsOrder,
    enabledBookActions,
    bookDetailsSectionsOrder,
    enabledBookDetailsSections,
    discoverMainSectionsOrder,
    enabledDiscoverMainSections,
    discoverItemsOrder,
    enabledDiscoverItems,
    categoryItemsOrder,
    enabledCategoryItems,
    downloaderTestStatus,
    webDavTestStatus,
    koSyncTestStatus,
    koSyncTestMessage,
    testErrorMessage,
  ];
}
