import 'package:calibre_web_companion/core/services/server_capabilities.dart';
import 'package:calibre_web_companion/features/book_view/bloc/book_view_bloc.dart';
import 'package:calibre_web_companion/features/book_view/bloc/book_view_event.dart';
import 'package:calibre_web_companion/features/book_view/data/models/book_view_model.dart';
import 'package:calibre_web_companion/features/book_view/data/repositories/book_view_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart';

class _FakeRepository implements BookViewRepository {
  _FakeRepository({this.sortOption, this.bookCount = 0, this.serverType});

  String? sortOption;
  final int bookCount;
  final String? serverType;
  final fetchedSorts = <String>[];

  @override
  String? getSortOption() => sortOption;

  @override
  Future<void> setSortOption(String option) async => sortOption = option;

  @override
  ServerCapabilities getCapabilities() =>
      ServerCapabilities.fromServerType(serverType);

  @override
  bool getIsOpds() => false;

  @override
  Future<List<BookViewModel>> fetchBooks({
    required int offset,
    required int limit,
    String? searchQuery,
    String sortBy = '',
    String sortOrder = '',
    bool complete = false,
  }) async {
    fetchedSorts.add('$sortBy:$sortOrder');
    final count = (bookCount - offset).clamp(0, limit);
    return List.generate(
      count,
      (i) => BookViewModel(
        id: offset + i + 1,
        uuid: 'uuid-${offset + i}',
        title: 'Book ${offset + i}',
        authors: 'Author',
      ),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

BookViewBloc _bloc(_FakeRepository repository) =>
    BookViewBloc(repository: repository, logger: Logger(level: Level.off));

Future<void> _settle(BookViewBloc bloc) =>
    bloc.stream.firstWhere((s) => !s.isLoading && s.books.isNotEmpty);

void main() {
  group('sort option (#245)', () {
    test('starts with the saved sort, so the first load uses it', () async {
      final repository = _FakeRepository(sortOption: 'title:asc', bookCount: 3);
      final bloc = _bloc(repository);

      expect(bloc.state.sortBy, 'title');
      expect(bloc.state.sortOrder, 'asc');

      bloc.add(const LoadBooks());
      await _settle(bloc);
      expect(repository.fetchedSorts, ['title:asc']);
      await bloc.close();
    });

    test('changing the sort saves it', () async {
      final repository = _FakeRepository(bookCount: 3);
      final bloc = _bloc(repository);

      bloc.add(const ChangeSort(sortBy: 'authors', sortOrder: 'desc'));
      await _settle(bloc);

      expect(repository.sortOption, 'authors:desc');
      await bloc.close();
    });

    test('series folders are restored where the server supports them', () {
      final calibreWeb = _bloc(
        _FakeRepository(sortOption: 'series:folders', serverType: 'calibreWeb'),
      );
      expect(calibreWeb.state.seriesFolderMode, isTrue);

      final opds = _bloc(
        _FakeRepository(sortOption: 'series:folders', serverType: 'opds'),
      );
      expect(opds.state.seriesFolderMode, isFalse);
      expect(opds.state.sortBy, 'series');
    });
  });

  group('placeholder card (#244)', () {
    test('a first page shorter than the limit has no more books', () async {
      final bloc = _bloc(_FakeRepository(bookCount: 5));
      bloc.add(const LoadBooks());
      await _settle(bloc);

      expect(bloc.state.books, hasLength(5));
      expect(bloc.state.hasMoreBooks, isFalse);
      await bloc.close();
    });

    test('a full page still offers more books', () async {
      final bloc = _bloc(_FakeRepository(bookCount: 45));
      bloc.add(const LoadBooks());
      await _settle(bloc);

      expect(bloc.state.books, hasLength(bloc.state.limit));
      expect(bloc.state.hasMoreBooks, isTrue);
      await bloc.close();
    });
  });
}
