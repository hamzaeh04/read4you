import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:sizer/sizer.dart';

import '../controller/book_controller.dart';
import '../model/book_model.dart';

class BookPageView extends StatelessWidget {
  final BookPage page;
  final int pageIndex;

  const BookPageView({
    super.key,
    required this.page,
    required this.pageIndex,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: EdgeInsets.symmetric(
        horizontal: 4.w,
        vertical: 2.h,
      ),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFDF5),
        borderRadius: BorderRadius.circular(8),
        boxShadow: const [
          BoxShadow(
            blurRadius: 20,
            offset: Offset(0, 8),
            color: Colors.black26,
          ),
        ],
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: 5.w,
          vertical: 2.5.h,
        ),
        child: Column(
          children: [
            /// BOOK TITLE
            Text(
              page.title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 3.h,
                fontWeight: FontWeight.bold,
              ),
            ),

            SizedBox(height: 1.5.h),

            /// BOOK CONTENT
            Expanded(
              child: GetBuilder<BookController>(
                builder: (controller) {
                  final tracked = controller.currentPageIndex == pageIndex;

                  // Precompute each paragraph's starting index into
                  // controller.words (words are joined across paragraphs)
                  // before building any widgets, so word coloring never
                  // depends on widget build/mount order.
                  final paragraphWordLists = <List<String>>[];
                  final paragraphStartIndices = <int>[];
                  var wordOffset = 0;

                  for (final paragraph in page.paragraphs) {
                    final paragraphWords = paragraph
                        .split(RegExp(r'\s+'))
                        .where((w) => w.trim().isNotEmpty)
                        .toList();

                    paragraphWordLists.add(paragraphWords);
                    paragraphStartIndices.add(wordOffset);
                    wordOffset += paragraphWords.length;
                  }

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisAlignment: MainAxisAlignment.start,
                    children: [
                      for (var p = 0; p < page.paragraphs.length; p++)
                        Padding(
                          padding: EdgeInsets.only(
                            bottom: 1.2.h,
                          ),
                          child: !tracked
                              ? Text(
                                  page.paragraphs[p],
                                  textAlign: TextAlign.left,
                                  style: TextStyle(
                                    fontSize: 1.8.h,
                                    height: 1.3,
                                  ),
                                )
                              : RichText(
                                  textAlign: TextAlign.left,
                                  text: TextSpan(
                                    style: TextStyle(
                                      fontSize: 1.8.h,
                                      height: 1.3,
                                      color: Colors.black87,
                                    ),
                                    children: [
                                      for (var i = 0;
                                          i < paragraphWordLists[p].length;
                                          i++)
                                        TextSpan(
                                          text: i ==
                                                  paragraphWordLists[p]
                                                          .length -
                                                      1
                                              ? paragraphWordLists[p][i]
                                              : '${paragraphWordLists[p][i]} ',
                                          style: TextStyle(
                                            color: _wordColor(
                                              controller,
                                              paragraphStartIndices[p] + i,
                                            ),
                                            fontWeight: controller.wrongWords
                                                    .contains(
                                                        paragraphStartIndices[
                                                                p] +
                                                            i)
                                                ? FontWeight.bold
                                                : FontWeight.normal,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                        ),
                    ],
                  );
                },
              ),
            ),

            /// PAGE NUMBER
            Text(
              '${page.pageNumber}',
              style: TextStyle(
                fontSize: 1.6.h,
                color: Colors.grey,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Color _wordColor(BookController controller, int wordIndex) {
    if (controller.correctWords.contains(wordIndex)) {
      return Colors.green.shade700;
    }

    if (controller.wrongWords.contains(wordIndex)) {
      return Colors.red.shade700;
    }

    return Colors.black87;
  }
}
