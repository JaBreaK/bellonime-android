import '../../core/constants/app_constants.dart';

enum StartPage {
  portal,
  home;

  String get id => name;

  String get label => switch (this) {
        StartPage.portal => 'Portal',
        StartPage.home => 'Beranda',
      };

  static StartPage fromId(String? value) =>
      value == 'home' ? StartPage.home : StartPage.portal;
}

enum GridDensity {
  auto,
  two,
  three;

  String get id => name;

  String get label => switch (this) {
        GridDensity.auto => 'Auto',
        GridDensity.two => '2 Kolom',
        GridDensity.three => '3 Kolom',
      };

  String get shortLabel => switch (this) {
        GridDensity.auto => 'Auto',
        GridDensity.two => '2',
        GridDensity.three => '3',
      };

  int resolveColumns(double screenWidth) {
    return switch (this) {
      GridDensity.two => screenWidth >= 900 ? 4 : 2,
      GridDensity.three => screenWidth >= 900 ? 5 : 3,
      GridDensity.auto => screenWidth >= 1240
          ? 6
          : (screenWidth >= 900
              ? 5
              : (screenWidth >= 640 ? 4 : (screenWidth >= 420 ? 3 : 2))),
    };
  }

  static GridDensity fromId(String? value) => switch (value) {
        'two' => GridDensity.two,
        'three' => GridDensity.three,
        _ => GridDensity.auto,
      };
}

class AppSettings {
  const AppSettings({
    this.startPage = StartPage.portal,
    this.defaultSource,
    this.gridDensity = GridDensity.auto,
    this.hapticsEnabled = true,
    this.ambientGlowEnabled = true,
    this.wakelockEnabled = true,
    this.adBlockEnabled = true,
    this.autoCheckUpdates = true,
    this.notificationsEnabled = true,
    this.preferredQuality = '1080p',
  });

  final StartPage startPage;

  /// `null` artinya ikuti sumber yang terakhir dibuka user.
  final MediaSource? defaultSource;
  final GridDensity gridDensity;
  final bool hapticsEnabled;
  final bool ambientGlowEnabled;
  final bool wakelockEnabled;
  final bool adBlockEnabled;
  final bool autoCheckUpdates;
  final bool notificationsEnabled;

  /// Kualitas video preferensi (`auto`, `1080p`, `720p`, `480p`, `360p`).
  final String preferredQuality;

  AppSettings copyWith({
    StartPage? startPage,
    MediaSource? defaultSource,
    bool clearDefaultSource = false,
    GridDensity? gridDensity,
    bool? hapticsEnabled,
    bool? ambientGlowEnabled,
    bool? wakelockEnabled,
    bool? adBlockEnabled,
    bool? autoCheckUpdates,
    bool? notificationsEnabled,
    String? preferredQuality,
  }) {
    return AppSettings(
      startPage: startPage ?? this.startPage,
      defaultSource:
          clearDefaultSource ? null : (defaultSource ?? this.defaultSource),
      gridDensity: gridDensity ?? this.gridDensity,
      hapticsEnabled: hapticsEnabled ?? this.hapticsEnabled,
      ambientGlowEnabled: ambientGlowEnabled ?? this.ambientGlowEnabled,
      wakelockEnabled: wakelockEnabled ?? this.wakelockEnabled,
      adBlockEnabled: adBlockEnabled ?? this.adBlockEnabled,
      autoCheckUpdates: autoCheckUpdates ?? this.autoCheckUpdates,
      notificationsEnabled: notificationsEnabled ?? this.notificationsEnabled,
      preferredQuality: preferredQuality ?? this.preferredQuality,
    );
  }

  Map<String, dynamic> toJson() => {
        'startPage': startPage.id,
        'defaultSource': defaultSource?.id,
        'gridDensity': gridDensity.id,
        'hapticsEnabled': hapticsEnabled,
        'ambientGlowEnabled': ambientGlowEnabled,
        'wakelockEnabled': wakelockEnabled,
        'adBlockEnabled': adBlockEnabled,
        'autoCheckUpdates': autoCheckUpdates,
        'notificationsEnabled': notificationsEnabled,
        'preferredQuality': preferredQuality,
      };

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    final prefQ = (json['preferredQuality'] ?? '1080p').toString().trim().toLowerCase();
    return AppSettings(
      startPage: StartPage.fromId(json['startPage']?.toString()),
      defaultSource: MediaSource.fromId(json['defaultSource']?.toString()),
      gridDensity: GridDensity.fromId(json['gridDensity']?.toString()),
      hapticsEnabled: json['hapticsEnabled'] is bool
          ? json['hapticsEnabled'] as bool
          : true,
      ambientGlowEnabled: json['ambientGlowEnabled'] is bool
          ? json['ambientGlowEnabled'] as bool
          : true,
      wakelockEnabled: json['wakelockEnabled'] is bool
          ? json['wakelockEnabled'] as bool
          : true,
      adBlockEnabled: json['adBlockEnabled'] is bool
          ? json['adBlockEnabled'] as bool
          : true,
      autoCheckUpdates: json['autoCheckUpdates'] is bool
          ? json['autoCheckUpdates'] as bool
          : true,
      notificationsEnabled: json['notificationsEnabled'] is bool
          ? json['notificationsEnabled'] as bool
          : true,
      preferredQuality: prefQ.isNotEmpty ? prefQ : '1080p',
    );
  }
}
