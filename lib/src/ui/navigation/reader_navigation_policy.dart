import '../../models/app_route.dart';

const _phoneRoutes = [
  AppRouteId.allArticles,
  AppRouteId.bookmarks,
  AppRouteId.discoverAddSource,
  AppRouteId.settings,
];

AppRouteId phoneNavigationRouteForIndex(int index) {
  if (index < 0 || index >= _phoneRoutes.length) return AppRouteId.allArticles;
  return _phoneRoutes[index];
}

int phoneNavigationIndexFor(AppRouteId route) {
  final index = _phoneRoutes.indexOf(route);
  return index < 0 ? 0 : index;
}

bool shouldShowPhoneBottomNavigation({
  required bool phoneLayout,
  required AppRouteId route,
  required bool readerOpen,
}) => phoneLayout && !(route == AppRouteId.readerDetail && readerOpen);
