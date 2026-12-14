import 'package:flutter_test/flutter_test.dart';
import 'package:rsstool/src/models/app_route.dart';
import 'package:rsstool/src/models/reader_settings.dart';
import 'package:rsstool/src/ui/navigation/reader_back_policy.dart';
import 'package:rsstool/src/ui/navigation/reader_navigation_policy.dart';
import 'package:rsstool/src/ui/workspace/reader_layout_policy.dart';

void main() {
  test('workspace preferences respect platform, route and size', () {
    ReaderLayout layout(
      double width, {
      bool mobile = true,
      bool portrait = true,
      AppRouteId route = AppRouteId.allArticles,
      MobileSidebarMode sidebar = MobileSidebarMode.adaptive,
      MobileWorkspaceMode workspace = MobileWorkspaceMode.singlePane,
    }) => ReaderLayout(
      width: width,
      nativeMobile: mobile,
      portrait: portrait,
      route: route,
      settings: ReaderSettings.defaults.copyWith(
        mobileSidebarMode: sidebar,
        mobileWorkspaceMode: workspace,
        desktopWorkspaceMode: DesktopWorkspaceMode.focusedReader,
      ),
    );
    expect(layout(390, mobile: false).phone, isFalse);
    expect(layout(390, mobile: false).drawer, isTrue);
    expect(layout(599, portrait: false).mobileRestyled, isTrue);
    expect(layout(600, portrait: false).mobileRestyled, isFalse);
    expect(layout(600, sidebar: MobileSidebarMode.rail).rail, isTrue);
    expect(layout(800, sidebar: MobileSidebarMode.drawer).drawer, isTrue);
    expect(layout(980, sidebar: MobileSidebarMode.drawer).drawer, isFalse);
    expect(layout(980).focusedReader, isTrue);
    expect(layout(980, route: AppRouteId.sources).focusedReader, isFalse);
    expect(
      layout(979, workspace: MobileWorkspaceMode.multiPane).multiPane,
      isTrue,
    );
    expect(
      layout(
        979,
        route: AppRouteId.readerDetail,
        workspace: MobileWorkspaceMode.multiPane,
      ).multiPane,
      isFalse,
    );
    expect(
      layout(800).transitionSignature,
      layout(800, route: AppRouteId.readerDetail).transitionSignature,
    );
    expect(
      layout(800).transitionSignature,
      isNot(layout(800, route: AppRouteId.bookmarks).transitionSignature),
    );
  });

  test('phone routes round trip and secondary pages select home', () {
    for (final (index, route) in [
      AppRouteId.allArticles,
      AppRouteId.bookmarks,
      AppRouteId.discoverAddSource,
      AppRouteId.settings,
    ].indexed) {
      expect(phoneNavigationIndexFor(route), index);
      expect(phoneNavigationRouteForIndex(index), route);
    }
    for (final route in [
      AppRouteId.sources,
      AppRouteId.sourceDetail,
      AppRouteId.readerDetail,
    ]) {
      expect(phoneNavigationIndexFor(route), 0);
    }
    expect(phoneNavigationRouteForIndex(-1), AppRouteId.allArticles);
    expect(phoneNavigationRouteForIndex(4), AppRouteId.allArticles);
    expect(
      shouldShowPhoneBottomNavigation(
        phoneLayout: true,
        route: AppRouteId.readerDetail,
        readerOpen: true,
      ),
      isFalse,
    );
    expect(
      shouldShowPhoneBottomNavigation(
        phoneLayout: true,
        route: AppRouteId.readerDetail,
        readerOpen: false,
      ),
      isTrue,
    );
  });

  test('compact back dismisses only the highest priority active layer', () {
    ReaderBackAction action(
      AppRouteId route, {
      bool drawer = false,
      bool search = false,
      bool filter = false,
      bool settings = false,
      bool source = false,
      bool unread = false,
    }) => resolveReaderBack(
      route: route,
      drawerOpen: drawer,
      searchActive: search,
      filterExpanded: filter,
      readerOpen: true,
      settingsSubPage: settings,
      sourceSelected: source,
      unreadOnly: unread,
    );
    const home = AppRouteId.allArticles;
    expect(
      action(home, drawer: true, search: true),
      ReaderBackAction.closeDrawer,
    );
    expect(
      action(home, search: true, filter: true),
      ReaderBackAction.closeSearch,
    );
    expect(
      action(AppRouteId.bookmarks, search: true),
      ReaderBackAction.closeSearch,
    );
    expect(
      action(home, filter: true, source: true),
      ReaderBackAction.collapseFilter,
    );
    expect(
      action(AppRouteId.readerDetail, search: true, filter: true),
      ReaderBackAction.closeReader,
    );
    expect(
      action(AppRouteId.settings, settings: true),
      ReaderBackAction.settingsCategories,
    );
    expect(action(AppRouteId.settings, source: true), ReaderBackAction.home);
    expect(
      action(home, source: true, unread: true),
      ReaderBackAction.clearSource,
    );
    expect(action(home, unread: true), ReaderBackAction.clearUnread);
    expect(action(home), ReaderBackAction.system);
  });
}
