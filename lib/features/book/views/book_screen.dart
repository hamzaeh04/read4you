import 'package:ebook_learning/features/book/controller/book_controller.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:page_flip/page_flip.dart';
import 'package:sizer/sizer.dart';

import '../data/sample_book.dart';
import 'book_page_view.dart';

const _bgDeep = Color(0xFF0A0E1F);
const _bgMid = Color(0xFF161233);
const _bgWarm = Color(0xFF1D0F30);
const _accentCyan = Color(0xFF22D3EE);
const _accentBlue = Color(0xFF3B82F6);
const _accentPink = Color(0xFFFF3B6B);
const _accentViolet = Color(0xFFA855F7);
const _accentAmber = Color(0xFFF59E0B);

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
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [_bgDeep, _bgMid, _bgWarm],
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              /// BOOK
              Expanded(
                child: PageFlipWidget(
                  key: _pageFlipKey,
                  backgroundColor: _bgDeep,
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
              /// Wrapped in GetBuilder because listening/checking state
              /// changes from a background chunk-recording loop in the
              /// controller, not only right after an awaited call here.
              GetBuilder<BookController>(
                builder: (controller) {
                  return Padding(
                    padding: EdgeInsets.only(
                      top: 1.h,
                      bottom: 2.h,
                    ),
                    child: _MicOrb(
                      isListening: controller.isListening,
                      isChecking: controller.isChecking,
                      onTap: toggleMicrophone,
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Glowing, gently pulsing microphone button. Purely presentational — the
/// pulse plays while [isListening] is true, and [onTap] is the same toggle
/// callback as before. While [isChecking] is true (a just-recorded chunk is
/// being uploaded and graded) the button shows a spinner instead of the mic
/// icon and switches to a distinct amber gradient, so that in-flight grading
/// reads as "checking" rather than looking identical to plain listening.
class _MicOrb extends StatefulWidget {
  const _MicOrb({
    required this.isListening,
    required this.isChecking,
    required this.onTap,
  });

  final bool isListening;
  final bool isChecking;
  final VoidCallback onTap;

  @override
  State<_MicOrb> createState() => _MicOrbState();
}

class _MicOrbState extends State<_MicOrb> with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  )..repeat();

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = widget.isChecking
        ? const [_accentAmber, _accentPink]
        : widget.isListening
            ? const [_accentPink, _accentViolet]
            : const [_accentCyan, _accentBlue];

    return GestureDetector(
      onTap: widget.onTap,
      child: SizedBox(
        width: 11.h,
        height: 11.h,
        child: Stack(
          alignment: Alignment.center,
          children: [
            if (widget.isListening)
              AnimatedBuilder(
                animation: _pulseController,
                builder: (context, child) {
                  final t = _pulseController.value;
                  return Container(
                    width: 7.h + (3.5.h * t),
                    height: 7.h + (3.5.h * t),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: colors.first.withOpacity((1 - t) * 0.35),
                    ),
                  );
                },
              ),
            AnimatedContainer(
              duration: const Duration(milliseconds: 280),
              width: 7.h,
              height: 7.h,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: colors,
                ),
                border: Border.all(
                  color: Colors.white.withOpacity(0.18),
                  width: 1.5,
                ),
                boxShadow: [
                  BoxShadow(
                    color: colors.first.withOpacity(0.55),
                    blurRadius: 24,
                    spreadRadius: 1,
                  ),
                ],
              ),
              child: Center(
                child: widget.isChecking
                    ? Padding(
                        padding: EdgeInsets.all(1.8.h),
                        child: const CircularProgressIndicator(
                          strokeWidth: 2,
                          valueColor: AlwaysStoppedAnimation(Colors.white),
                        ),
                      )
                    : Icon(
                        widget.isListening
                            ? Icons.mic_rounded
                            : Icons.mic_none_rounded,
                        size: 3.5.h,
                        color: Colors.white,
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
