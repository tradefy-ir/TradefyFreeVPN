class AppConfig {
  AppConfig._();

  static const String appName = 'TradefyVPN';
  static const String nodeDisplayName = 'Server-';
  static const String specialNodeDisplayName = 'Server-';
  static const String specialServersTitle = 'Special Servers';

  /// Fixed Xray subscription URLs. Add more entries here as needed.
  static const List<String> subscriptionUrls = [
    'https://panel-silence3.musin-zwunn2.workers.dev/sub?token=bcbb536ecbab2cdd0ccd',
    'https://panel-silence3.musin-zwunn2.workers.dev/sub?token=f3c3d5610e47a00f7ef8',
  ];

  static const String specialSubscriptionUrl =
      '';

  static const String adConfigUrl = 'https://tradefy.ir/vpn-ad.json';
  static const Duration adDuration = Duration(seconds: 5);
  static const Duration sessionLimit = Duration(hours: 6);
  static const Duration subscriptionRefreshInterval = Duration(hours: 1);
  static const Duration pingTimeout = Duration(seconds: 12);
  static const Duration tcpProbeTimeout = Duration(seconds: 1);
  static const int pingConcurrency = 16;
  static const int delayFailureMs = -1;

  static const String delayTestUrl = 'https://www.gstatic.com/generate_204';
  static const String userAgent = 'v2rayNG/1.10.11';
  static const String websiteUrl = 'https://www.tradefy.ir/fa';
  static const Duration brandSplashDuration = Duration(seconds: 2);

  static const String assetStart = 'images/startApp.png';
  static const String assetLogo = 'images/AppLogo.png';
  static const String assetBanner = 'images/banner.png';
}
