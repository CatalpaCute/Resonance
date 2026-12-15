import '../../models/app_route.dart';
import '../../models/reader_settings.dart';

class ReaderLayout {
  const ReaderLayout({
    required this.width,
    required this.nativeMobile,
    required this.portrait,
    required this.settings,
    required this.route,
  });
  final double width;
  final bool nativeMobile;
  final bool portrait;
  final ReaderSettings settings;
  final AppRouteId route;

  bool get compact => width < 980;
  bool get phone => nativeMobile && width < 600;
  bool get mobileRestyled => phone || (nativeMobile && compact && portrait);
  bool get drawer =>
      compact &&
      !phone &&
      switch (settings.mobileSidebarMode) {
        MobileSidebarMode.drawer => true,
        MobileSidebarMode.rail => false,
        MobileSidebarMode.adaptive => width < 720,
      };
  bool get rail => compact && !phone && !drawer;
  bool get _articleList =>
      route == AppRouteId.allArticles || route == AppRouteId.bookmarks;
  bool get multiPane =>
      compact &&
      _articleList &&
      settings.mobileWorkspaceMode == MobileWorkspaceMode.multiPane;
  bool get focusedReader =>
      !compact &&
      _articleList &&
      settings.desktopWorkspaceMode == DesktopWorkspaceMode.focusedReader;

  // Home and its overlaid reader share an element so the list keeps its offset.
  String get transitionSignature {
    final String layoutMode = compact
        ? settings.mobileWorkspaceMode.name
        : settings.desktopWorkspaceMode.name;
    final bool compactReaderWorkspace =
        compact &&
        settings.mobileWorkspaceMode == MobileWorkspaceMode.singlePane &&
        (route == AppRouteId.allArticles || route == AppRouteId.readerDetail);
    final String routeKey = compactReaderWorkspace
        ? 'compact_reader_workspace'
        : route.storageValue;
    return <String>[
      routeKey,
      compact ? 'compact' : 'desktop',
      mobileRestyled ? 'mobile_portrait' : 'regular',
      layoutMode,
    ].join('|');
  }
}
