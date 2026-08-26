import 'package:ebook_learning/features/book/controller/book_controller.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:page_flip/page_flip.dart';
import 'package:sizer/sizer.dart';

import '../data/sample_book.dart';
import 'book_page_view.dart';

class BookScreen extends StatefulWidget {
  const BookScreen({super.key});

  @override
  State<BookScreen> createState() => _BookScreenState();
}

class _BookScreenState extends State<BookScreen> {
  final GlobalKey<PageFlipWidgetState> _pageFlipKey =
  GlobalKey<PageFlipWidgetState>();

  final BookController _readingController =
  Get.find<BookController>();

  @override
  void initState() {
    super.initState();

    /// Load the first page for reading
    _loadPage(0);
  }

  /// Load a page into the reading controller
  void _loadPage(int pageIndex) {
    if (pageIndex < 0 || pageIndex >= sampleBook.length) {
      return;
    }

    final page = sampleBook[pageIndex];

    /// Combine all paragraphs into one reading text
    final pageText = page.paragraphs.join(' ');

    _readingController.loadPage(pageText, pageIndex: pageIndex);

    print('Loaded page ${page.pageNumber}');
    print('Reading text: $pageText');
  }

  @override
  void dispose() {
    _readingController.stopListening();
    super.dispose();
  }

  Future<void> toggleMicrophone() async {
    if (_readingController.isListening) {
      await _readingController.stopListening();
    } else {
      await _readingController.startListening();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF2B2118),

      body: SafeArea(
        child: Column(
          children: [
            /// BOOK
            Expanded(
              child: PageFlipWidget(
                key: _pageFlipKey,
                backgroundColor: const Color(0xFF2B2118),
                children: [
                  for (var i = 0; i < sampleBook.length; i++)
                    BookPageView(
                      page: sampleBook[i],
                      pageIndex: i,
                    ),
                ],
              ),
            ),

            /// MICROPHONE
            /// Wrapped in GetBuilder because listening/checking state now
            /// changes from a background chunk-recording loop in the
            /// controller, not only right after an awaited call here.
            GetBuilder<BookController>(
              builder: (controller) {
                final isListening = controller.isListening;
                final isChecking = controller.isChecking;

                return Padding(
                  padding: EdgeInsets.only(
                    top: 1.h,
                    bottom: 2.h,
                  ),
                  child: GestureDetector(
                    onTap: toggleMicrophone,
                    child: Container(
                      width: 7.h,
                      height: 7.h,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: isListening
                            ? Colors.red
                            : Colors.blue,
                        boxShadow: [
                          BoxShadow(
                            blurRadius: 10,
                            offset: const Offset(0, 4),
                            color: Colors.black.withOpacity(0.2),
                          ),
                        ],
                      ),
                      child: isChecking
                          ? Padding(
                              padding: EdgeInsets.all(1.8.h),
                              child: const CircularProgressIndicator(
                                strokeWidth: 2,
                                valueColor: AlwaysStoppedAnimation(
                                  Colors.white,
                                ),
                              ),
                            )
                          : Icon(
                              isListening
                                  ? Icons.mic
                                  : Icons.mic_none_rounded,
                              size: 3.5.h,
                              color: Colors.white,
                            ),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
