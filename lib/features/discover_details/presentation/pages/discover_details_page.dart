import 'package:calibre_web_companion/core/services/app_transition.dart';
import 'package:calibre_web_companion/core/services/snackbar.dart';
import 'package:calibre_web_companion/core/utils/friendly_error.dart';
import 'package:calibre_web_companion/features/book_details/data/models/book_details_model.dart';
import 'package:calibre_web_companion/features/book_details/presentation/pages/book_details_page.dart';
import 'package:calibre_web_companion/features/book_view/bloc/book_view_bloc.dart';
import 'package:calibre_web_companion/features/discover/blocs/discover_event.dart';
import 'package:calibre_web_companion/features/discover_details/bloc/discover_details_bloc.dart';
import 'package:calibre_web_companion/features/discover_details/bloc/discover_details_event.dart';
import 'package:calibre_web_companion/features/discover_details/bloc/discover_details_state.dart';
import 'package:calibre_web_companion/features/discover_details/data/models/category_feed_model.dart';
import 'package:calibre_web_companion/features/discover_details/data/models/category_model.dart';
import 'package:calibre_web_companion/features/discover_details/data/models/discover_details_model.dart';
import 'package:calibre_web_companion/features/discover_details/data/models/discover_feed_model.dart';
import 'package:calibre_web_companion/features/discover_details/presentation/widgets/category_list_item_skeleton_widget.dart';
import 'package:calibre_web_companion/features/discover_details/presentation/widgets/category_list_item_widget.dart';
import 'package:calibre_web_companion/l10n/app_localizations.dart';
import 'package:calibre_web_companion/main.dart';
import 'package:calibre_web_companion/shared/utils/book_grid_delegate.dart';
import 'package:calibre_web_companion/shared/utils/status_colors.dart';
import 'package:calibre_web_companion/shared/widgets/book_card_skeleton_widget.dart';
import 'package:calibre_web_companion/shared/widgets/book_card_widget.dart';
import 'package:calibre_web_companion/shared/widgets/book_cover_widget.dart';
import 'package:calibre_web_companion/shared/widgets/book_view_mode_selector.dart';
import 'package:calibre_web_companion/shared/widgets/downloaded_badge.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

class DiscoverDetailsPage extends StatelessWidget {
  final DiscoverType? discoverType;
  final CategoryType? categoryType;
  final String? subPath;
  final String? fullPath;
  final String title;

  const DiscoverDetailsPage({
    super.key,
    this.discoverType,
    this.categoryType,
    this.subPath,
    this.fullPath,
    required this.title,
  }) : assert(
         discoverType != null || categoryType != null || fullPath != null,
         'Either discoverType, categoryType, or fullPath must be provided',
       );

  @override
  Widget build(BuildContext context) {
    final localizations = AppLocalizations.of(context)!;

    return BlocProvider(
      create: (context) {
        final bloc = getIt<DiscoverDetailsBloc>();

        if (fullPath != null) {
          bloc.add(LoadBooksFromPath(fullPath!));
        } else if (discoverType != null) {
          bloc.add(LoadBooks(discoverType!, subPath: subPath));
        } else if (categoryType != null) {
          bloc.add(LoadCategories(categoryType!, subPath: subPath));
        }

        return bloc;
      },
      child: BlocConsumer<DiscoverDetailsBloc, DiscoverDetailsState>(
        listener: (context, state) {
          if (state.status == DiscoverDetailsStatus.error &&
              !state.isNotFound) {
            context.showErrorSnackBar(
              state.errorMessage,
              fallback: localizations.errorLoadingData,
            );
          }
        },
        builder: (context, state) {
          return Scaffold(
            appBar: AppBar(
              title: _buildAppBarTitle(context, title, categoryType),
              actions:
                  state.isShowingBooks ? const [BookViewModeSelector()] : null,
            ),
            body: _buildBody(context, state, localizations),
          );
        },
      ),
    );
  }

  Widget _buildAppBarTitle(
    BuildContext context,
    String title,
    CategoryType? categoryType,
  ) {
    final double ratingValue = _isRatingValue(title);

    if (ratingValue == -1) {
      return Text(title);
    } else {
      return _buildStarRating(context, ratingValue);
    }
  }

  double _isRatingValue(String title) {
    final parts = title.split(' ');
    for (final part in parts) {
      if (double.tryParse(part) != null) {
        return double.parse(part);
      }
    }
    return -1;
  }

  Widget _buildStarRating(BuildContext context, double ratingValue) {
    final int fullStars = ratingValue.floor();
    final double remainder = ratingValue - fullStars;

    final color = StatusColors.rating(context);
    final List<Widget> stars = [];

    for (int i = 0; i < fullStars; i++) {
      stars.add(Icon(Icons.star, color: color, size: 24));
    }

    if (remainder >= 0.25 && remainder < 0.75) {
      stars.add(Icon(Icons.star_half, color: color, size: 24));
    } else if (remainder >= 0.75) {
      stars.add(Icon(Icons.star, color: color, size: 24));
    }

    while (stars.length < 5) {
      stars.add(Icon(Icons.star_border, color: color, size: 24));
    }

    final formattedRating = ratingValue.toStringAsFixed(1);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ...stars,
        const SizedBox(width: 8),
        Text('($formattedRating)'),
      ],
    );
  }

  Widget _buildBody(
    BuildContext context,
    DiscoverDetailsState state,
    AppLocalizations localizations,
  ) {
    if (state.status == DiscoverDetailsStatus.loading) {
      return state.isShowingCategories
          ? _buildCategoryListSkeletons()
          : _buildBookGridSkeletons();
    }

    if (state.status == DiscoverDetailsStatus.error) {
      if (state.isNotFound) {
        return _buildNotFoundWidget(context, localizations);
      }
      return _buildErrorWidget(context, state, localizations);
    }

    if (state.isShowingBooks &&
        state.bookFeed != null &&
        state.bookFeed!.books.isNotEmpty) {
      return _buildBookGrid(context, state, state.bookFeed!, localizations);
    }

    if (state.isShowingCategories &&
        state.categoryFeed != null &&
        state.categoryFeed!.categories.isNotEmpty) {
      return _buildCategoryList(
        context,
        state,
        state.categoryFeed!,
        localizations,
      );
    }

    return _buildEmptyState(context, localizations);
  }

  Widget _buildNotFoundWidget(
    BuildContext context,
    AppLocalizations localizations,
  ) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.visibility_off_outlined,
              size: 80,
              color: Theme.of(
                context,
              ).colorScheme.secondary.withValues(alpha: 0.5),
            ),
            const SizedBox(height: 24),
            Text(
              localizations.sectionDisabledOrNotFound,
              style: Theme.of(
                context,
              ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            Text(
              localizations.sectionDisabledDescription,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 32),
            FilledButton.icon(
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.arrow_back),
              label: Text(localizations.goBack),
            ),
          ],
        ),
      ),
    );
  }

  bool get _isSeriesView => fullPath != null && fullPath!.contains('/series/');

  Widget _buildBookGrid(
    BuildContext context,
    DiscoverDetailsState state,
    DiscoverFeedModel feed,
    AppLocalizations localizations,
  ) {
    final viewState = context.watch<BookViewBloc>().state;
    final seriesView = _isSeriesView;

    return _buildPaginatedScrollView(
      context: context,
      state: state,
      localizations: localizations,
      hasMore: state.hasMoreBooks,
      onLoadMore:
          () => context.read<DiscoverDetailsBloc>().add(
            const LoadMoreDiscoverBooks(),
          ),
      sliver: SliverPadding(
        padding: const EdgeInsets.all(16.0),
        sliver:
            viewState.isListView
                ? SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (context, index) => _buildBookListTile(
                      context,
                      feed.books[index],
                      state,
                      seriesNumber: seriesView ? index + 1 : null,
                    ),
                    childCount: feed.books.length,
                  ),
                )
                : SliverGrid(
                  gridDelegate: BookGridDelegate(viewState.columnCount),
                  delegate: SliverChildBuilderDelegate((context, index) {
                    final book = feed.books[index];
                    return BookCard(
                      showDetails: viewState.showCoverDetails,
                      bookId: book.id,
                      uuid: book.uuid,
                      coverUrl: book.coverUrl,
                      title: book.title,
                      authors: book.authors,
                      isLoading: state.loadingBookId == book.id,
                      onTap: () => _openBook(context, book),
                      topLeftBadge: seriesView ? '${index + 1}' : null,
                    );
                  }, childCount: feed.books.length),
                ),
      ),
    );
  }

  /// Scrollable feed that pulls the next page in as the end comes into reach
  Widget _buildPaginatedScrollView({
    required BuildContext context,
    required DiscoverDetailsState state,
    required AppLocalizations localizations,
    required bool hasMore,
    required VoidCallback onLoadMore,
    required Widget sliver,
  }) {
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (hasMore &&
            !state.isLoadingMore &&
            notification.metrics.pixels >=
                notification.metrics.maxScrollExtent - 600) {
          onLoadMore();
        }
        return false;
      },
      child: CustomScrollView(
        slivers: [
          sliver,
          SliverToBoxAdapter(
            child: _buildPaginationFooter(
              context,
              state,
              localizations,
              hasMore: hasMore,
              onLoadMore: onLoadMore,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPaginationFooter(
    BuildContext context,
    DiscoverDetailsState state,
    AppLocalizations localizations, {
    required bool hasMore,
    required VoidCallback onLoadMore,
  }) {
    if (state.isLoadingMore) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (hasMore) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        child: Center(
          child: OutlinedButton.icon(
            onPressed: onLoadMore,
            icon: const Icon(Icons.expand_more_rounded),
            label: Text(localizations.loadMore),
          ),
        ),
      );
    }
    return const SizedBox(height: 16);
  }

  Widget _buildBookListTile(
    BuildContext context,
    DiscoverDetailsModel book,
    DiscoverDetailsState state, {
    int? seriesNumber,
  }) {
    final parsedId = int.tryParse(book.id) ?? 0;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _openBook(context, book),
        onLongPress: () {},
        child: SizedBox(
          height: 140,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AspectRatio(
                aspectRatio: 2 / 3,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: BookCoverWidget(
                        bookId: parsedId,
                        coverUrl: book.coverUrl,
                      ),
                    ),
                    Positioned(
                      top: 4,
                      right: 4,
                      child: DownloadedBadge(
                        uuid: book.uuid,
                        bookId: parsedId,
                        size: 20,
                      ),
                    ),
                    if (seriesNumber != null)
                      Positioned(
                        top: 4,
                        left: 4,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Theme.of(context).colorScheme.primary,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            '$seriesNumber',
                            style: Theme.of(
                              context,
                            ).textTheme.labelSmall?.copyWith(
                              color: Theme.of(context).colorScheme.onPrimary,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(12.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        book.title,
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.bold),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        book.authors,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ),
              if (state.loadingBookId == book.id)
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  void _openBook(BuildContext context, DiscoverDetailsModel book) {
    final int parsedId = int.tryParse(book.id)!;

    Navigator.of(context).push(
      MaterialPageRoute(
        builder:
            (context) => BookDetailsPage(
              bookViewModel: BookDetailsModel(
                id: parsedId,
                uuid: book.uuid,
                title: book.title,
                authors: book.authors,
                cover: book.coverUrl ?? '',
                coverUrl: book.coverUrl,
                comments: book.summary ?? '',
                data: book.summary ?? '',
                tags: book.tags,
                hasCover: book.coverUrl != null,
                path: '',
                pubdate: '',
                series: '',
                seriesIndex: 0,
                rating: 0,
                languages: '',
                publishers: '',
              ),
              bookUuid: book.uuid,
            ),
      ),
    );
  }

  Widget _buildCategoryList(
    BuildContext context,
    DiscoverDetailsState state,
    CategoryFeed feed,
    AppLocalizations localizations,
  ) {
    return _buildPaginatedScrollView(
      context: context,
      state: state,
      localizations: localizations,
      hasMore: state.hasMoreCategories,
      onLoadMore:
          () => context.read<DiscoverDetailsBloc>().add(
            const LoadMoreDiscoverCategories(),
          ),
      sliver: SliverList(
        delegate: SliverChildBuilderDelegate((context, index) {
          final category = feed.categories[index];
          return CategoryListItem(
            category: category,
            type: categoryType ?? CategoryType.category,
            onTap: () => _navigateToCategoryOrBooks(context, category),
          );
        }, childCount: feed.categories.length),
      ),
    );
  }

  Widget _buildBookGridSkeletons() {
    return GridView.builder(
      padding: const EdgeInsets.all(16.0),
      gridDelegate: const BookGridDelegate(0),
      itemCount: 10,
      itemBuilder: (context, index) => const BookCardSkeleton(),
    );
  }

  Widget _buildCategoryListSkeletons() {
    return ListView.builder(
      itemCount: 15,
      itemBuilder: (context, index) => const CategoryListItemSkeleton(),
    );
  }

  Widget _buildErrorWidget(
    BuildContext context,
    DiscoverDetailsState state,
    AppLocalizations localizations,
  ) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            localizations.errorLoadingData,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          Text(friendlyError(localizations, state.errorMessage)),
        ],
      ),
    );
  }

  Widget _buildEmptyState(
    BuildContext context,
    AppLocalizations localizations,
  ) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.search_off,
            size: 64,
            color: Theme.of(context).colorScheme.primary.withValues(alpha: .5),
          ),
          const SizedBox(height: 16),
          Text(
            localizations.noDataFound,
            style: Theme.of(context).textTheme.bodyLarge,
          ),
        ],
      ),
    );
  }

  void _navigateToCategoryOrBooks(
    BuildContext context,
    CategoryModel category,
  ) {
    final String url = category.id;
    if (url.isEmpty) return;

    // FIX: Wenn wir in der Library-Liste sind, immer direkt den Pfad laden!
    // Wir wollen hier keine URL-Analyse machen, da Library-Links oft generisch sind.
    if (categoryType == CategoryType.libraries) {
      _navigateToPage(
        context,
        DiscoverDetailsPage(title: category.title, fullPath: category.id),
      );
      return;
    }

    final pathParts = url.split('/').where((p) => p.isNotEmpty).toList();

    if (url.contains('/letter/')) {
      _navigateToLetterCategory(context, category, pathParts);
    } else if (_isNumericEndpoint(pathParts)) {
      _navigateToBookList(context, category);
    } else if (url.startsWith('/opds/')) {
      _navigateToGenericCategory(context, category, pathParts);
    } else {
      _navigateToPage(
        context,
        DiscoverDetailsPage(title: category.title, fullPath: category.id),
      );
    }
  }

  bool _isNumericEndpoint(List<String> pathParts) {
    if (pathParts.isEmpty) return false;
    return int.tryParse(pathParts.last) != null;
  }

  void _navigateToLetterCategory(
    BuildContext context,
    CategoryModel category,
    List<String> pathParts,
  ) {
    if (pathParts.length < 2) return;

    final categoryTypeMap = {
      'author': CategoryType.author,
      'series': CategoryType.series,
      'category': CategoryType.category,
      'publisher': CategoryType.publisher,
      'language': CategoryType.language,
      'formats': CategoryType.formats,
      'ratings': CategoryType.ratings,
    };

    final categoryType = categoryTypeMap[pathParts[1]];
    if (categoryType == null) return;

    final pathPrefix = '/${pathParts[1]}/';
    final subPathIndex = category.id.indexOf(pathPrefix) + pathPrefix.length;
    final subPath = category.id.substring(subPathIndex);

    _navigateToPage(
      context,
      DiscoverDetailsPage(
        title: category.title,
        categoryType: categoryType,
        subPath: subPath,
      ),
    );
  }

  void _navigateToBookList(BuildContext context, CategoryModel category) {
    _navigateToPage(
      context,
      DiscoverDetailsPage(title: category.title, fullPath: category.id),
    );
  }

  void _navigateToGenericCategory(
    BuildContext context,
    CategoryModel category,
    List<String> pathParts,
  ) {
    if (pathParts.length < 2) return;

    final categoryTypeMap = {
      'author': CategoryType.author,
      'series': CategoryType.series,
      'category': CategoryType.category,
      'publisher': CategoryType.publisher,
      'language': CategoryType.language,
      'formats': CategoryType.formats,
      'ratings': CategoryType.ratings,
    };

    final discoverTypeMap = {
      'hot': DiscoverType.hot,
      'new': DiscoverType.newlyAdded,
      'rated': DiscoverType.rated,
      'discover': DiscoverType.discover,
      'readbooks': DiscoverType.readbooks,
      'unreadbooks': DiscoverType.unreadbooks,
    };

    final categoryType = categoryTypeMap[pathParts[1]];
    final discoverType = discoverTypeMap[pathParts[1]];

    if (categoryType == CategoryType.formats && pathParts.length > 2) {
      _navigateToPage(
        context,
        DiscoverDetailsPage(title: category.title, fullPath: category.id),
      );
    } else if (categoryType != null) {
      final subPath =
          pathParts.length > 2
              ? category.id.split('/${pathParts[1]}/').last
              : null;

      _navigateToPage(
        context,
        DiscoverDetailsPage(
          title: category.title,
          categoryType: categoryType,
          subPath: subPath,
        ),
      );
    } else if (discoverType != null) {
      _navigateToPage(
        context,
        DiscoverDetailsPage(title: category.title, discoverType: discoverType),
      );
    } else {
      _navigateToPage(
        context,
        DiscoverDetailsPage(title: category.title, fullPath: category.id),
      );
    }
  }

  void _navigateToPage(BuildContext context, Widget page) {
    Navigator.push(context, AppTransitions.createSlideRoute(page));
  }
}
