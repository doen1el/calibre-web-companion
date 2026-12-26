import 'dart:math' as math;

import 'package:flutter/rendering.dart';

/// Grid for book covers. [columnCount] 0 means automatic: two columns on a
/// phone, more as the grid gets wider.
class BookGridDelegate extends SliverGridDelegate {
  const BookGridDelegate(this.columnCount);

  final int columnCount;

  static const double _spacing = 16;
  static const double _targetWidth = 190;

  static int columnsFor(double width, int columnCount) =>
      columnCount > 0 ? columnCount : math.max(2, width ~/ _targetWidth);

  @override
  SliverGridLayout getLayout(SliverConstraints constraints) {
    final width = constraints.crossAxisExtent;
    final columns = columnsFor(width, columnCount);
    final cardWidth = (width - _spacing * (columns - 1)) / columns;
    return SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: columns,
      childAspectRatio: cardWidth >= 130 ? 0.7 : 0.9,
      crossAxisSpacing: _spacing,
      mainAxisSpacing: _spacing,
    ).getLayout(constraints);
  }

  @override
  bool shouldRelayout(BookGridDelegate oldDelegate) =>
      oldDelegate.columnCount != columnCount;
}
