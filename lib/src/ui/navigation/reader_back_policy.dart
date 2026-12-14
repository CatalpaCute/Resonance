import '../../models/app_route.dart';

enum ReaderBackAction {
  closeDrawer,
  closeSearch,
  collapseFilter,
  closeReader,
  settingsCategories,
  home,
  clearSource,
  clearUnread,
  system,
}

ReaderBackAction resolveReaderBack({
  required AppRouteId route,
  required bool drawerOpen,
  required bool searchActive,
  required bool filterExpanded,
  required bool readerOpen,
  required bool settingsSubPage,
  required bool sourceSelected,
  required bool unreadOnly,
}) {
  if (drawerOpen) return ReaderBackAction.closeDrawer;
  final home = route == AppRouteId.allArticles;
  if (searchActive && (home || route == AppRouteId.bookmarks)) {
    return ReaderBackAction.closeSearch;
  }
  if (home && filterExpanded) return ReaderBackAction.collapseFilter;
  if (route == AppRouteId.readerDetail && readerOpen) {
    return ReaderBackAction.closeReader;
  }
  if (route == AppRouteId.settings && settingsSubPage) {
    return ReaderBackAction.settingsCategories;
  }
  if (!home) return ReaderBackAction.home;
  if (sourceSelected) return ReaderBackAction.clearSource;
  if (unreadOnly) return ReaderBackAction.clearUnread;
  return ReaderBackAction.system;
}
