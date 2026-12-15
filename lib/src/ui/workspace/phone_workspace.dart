import 'package:flutter/material.dart';
import '../../localization/app_strings.dart';
import '../../models/app_route.dart';
import '../../state/reader_controller.dart';
import '../views/add_source_view.dart';
import '../widgets/article_list_panel.dart';
import '../widgets/source_panel.dart';
import 'compact_reader_deck.dart';
import 'keep_alive_phone_page.dart';

class PhoneWorkspace extends StatelessWidget {
  const PhoneWorkspace({
    super.key,
    required this.controller,
    required this.homeScroll,
    required this.bookmarksScroll,
    required this.filterExpanded,
    required this.onFilterChanged,
    required this.searchResults,
    required this.pageController,
    required this.onPageChanged,
    required this.settingsPage,
  });

  final ReaderController controller;
  final ScrollController homeScroll;
  final ScrollController bookmarksScroll;
  final bool filterExpanded;
  final ValueChanged<bool> onFilterChanged;
  final Widget? searchResults;
  final PageController pageController;
  final ValueChanged<int> onPageChanged;
  final Widget settingsPage;

  @override
  Widget build(BuildContext context) {
    return PageView(
      controller: pageController,
      physics: const PageScrollPhysics(parent: BouncingScrollPhysics()),
      onPageChanged: onPageChanged,
      children: <Widget>[
        KeepAlivePhonePage(child: _home(context)),
        KeepAlivePhonePage(child: _bookmarks(context)),
        KeepAlivePhonePage(child: AddSourceView(controller: controller)),
        KeepAlivePhonePage(child: settingsPage),
      ],
    );
  }

  Widget _home(BuildContext context) {
    if (controller.currentRoute == AppRouteId.allArticles &&
        searchResults != null) {
      return searchResults!;
    }
    return CompactReaderDeck(
      showReader: false,
      list: ArticleListPanel(
        controller: controller,
        compact: true,
        mobileRestyled: true,
        scrollController: homeScroll,
        routeOverride: AppRouteId.allArticles,
        articlesOverride: controller.visibleArticlesForRoute(
          AppRouteId.allArticles,
        ),
        routeTitleOverride: context.strings.routeTitle(AppRouteId.allArticles),
        topContent: CompactSourceFilterHeader(
          controller: controller,
          mobileRestyled: true,
          expanded: filterExpanded,
          onExpandedChanged: onFilterChanged,
        ),
      ),
      reader: const SizedBox.shrink(),
    );
  }

  Widget _bookmarks(BuildContext context) {
    if (controller.currentRoute == AppRouteId.bookmarks &&
        searchResults != null) {
      return searchResults!;
    }
    return ArticleListPanel(
      controller: controller,
      compact: true,
      mobileRestyled: true,
      routeOverride: AppRouteId.bookmarks,
      articlesOverride: controller.visibleArticlesForRoute(
        AppRouteId.bookmarks,
      ),
      routeTitleOverride: context.strings.routeTitle(
        AppRouteId.bookmarks,
        bookmarkFilter: controller.bookmarkFilter,
      ),
      topContent: CompactBookmarkFilterHeader(controller: controller),
      scrollController: bookmarksScroll,
    );
  }
}
