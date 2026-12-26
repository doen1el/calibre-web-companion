import 'package:calibre_web_companion/shared/utils/book_grid_delegate.dart';
import 'package:calibre_web_companion/shared/widgets/adaptive_navigation_scaffold.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('automatic columns follow the width, a chosen count wins', () {
    expect(BookGridDelegate.columnsFor(328, 0), 2);
    expect(BookGridDelegate.columnsFor(398, 0), 2);
    expect(BookGridDelegate.columnsFor(568, 0), 2);
    expect(BookGridDelegate.columnsFor(920, 0), 4);
    expect(BookGridDelegate.columnsFor(920, 3), 3);
  });

  testWidgets('rail on wide screens, bar on phones, page state survives', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    int? tapped;
    final app = MaterialApp(
      home: AdaptiveNavigationScaffold(
        items: const [
          (icon: Icons.book, label: 'Books'),
          (icon: Icons.search, label: 'Discover'),
          (icon: Icons.person, label: 'Me'),
          (icon: Icons.download, label: 'Download'),
        ],
        selectedIndex: 0,
        onSelected: (index) => tapped = index,
        body: const TextField(),
      ),
    );

    tester.view.physicalSize = const Size(400, 850);
    await tester.pumpWidget(app);
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
    await tester.enterText(find.byType(TextField), 'kept');

    tester.view.physicalSize = const Size(850, 340);
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.text('kept'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Discover'));
    expect(tapped, 1);
  });
}
