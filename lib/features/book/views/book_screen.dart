import 'dart:async';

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

/// Safety cap on the very-first-tap "getting ready" wait. The wait itself
/// ends as soon as the native side's `sessionStarted` event confirms
/// recognition is genuinely live — this timeout only exists so a signal
/// that never arrives (permission denied, no network, etc.) can't leave
/// the reader staring at a "connecting" indicator forever; past this point
/// the mic is just let through as-is, whatever state it's actually in.
const _firstStartTimeout = Duration(seconds: 12);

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

  /// Seconds elapsed while waiting for the first tap's session to
  /// actually start, or null when not waiting (including every tap after
  /// the first). Counts up rather than down since there's no fixed
  /// duration to count down from — see [toggleMicrophone].
  int? _countdownSeconds;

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
    _readingController.onStarted = null;
    _readingController.stopListening();
    super.dispose();
  }

  /// Toggles the mic. On the very first start in this reading session,
  /// Azure needs to load its native SDK for the first time and complete a
  /// TLS/auth handshake before recognition is actually live — on a slower
  /// device this can genuinely take longer than any fixed guess (a plain
  /// timer here previously let the reader start talking before the native
  /// side had actually finished connecting, so nothing they said got
  /// captured). So the actual start is kicked off right away in the
  /// background, and this waits for the native side's own confirmation
  /// that a session has genuinely begun ([BookController.onStarted], fed
  /// by the SDK's `sessionStarted` event) before letting the reader
  /// proceed — capped by [_firstStartTimeout] so a signal that never
  /// arrives can't leave them stuck. Every tap after that first one starts
  /// immediately, on the assumption that the native SDK is already loaded
  /// and the network warm enough not to need this wait again.
  Future<void> toggleMicrophone() async {
    if (_readingController.isListening) {
      await _readingController.stopListening();
      return;
    }

    if (_countdownSeconds != null) return;

    final isFirstStart = !_readingController.hasListenedBefore;
    unawaited(_readingController.startListening());

    if (!isFirstStart) return;

    final ready = Completer<void>();
    _readingController.onStarted = () {
      if (!ready.isCompleted) ready.complete();
    };

    setState(() => _countdownSeconds = 0);
    final ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _countdownSeconds = (_countdownSeconds ?? 0) + 1);
    });

    await ready.future.timeout(_firstStartTimeout, onTimeout: () {});

    ticker.cancel();
    _readingController.onStarted = null;
    if (mounted) setState(() => _countdownSeconds = null);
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

              /// MICROPHONE + RESET
              /// Wrapped in GetBuilder because listening state changes from
              /// native streaming events in the controller, not only right
              /// after an awaited call here.
              GetBuilder<BookController>(
                builder: (controller) {
                  // Reset is disabled and dimmed for the whole span of an
                  // in-flight start/stop (see
                  // [BookController.isTransitioning]) or the first-tap
                  // countdown — resetting mid-countdown would stop a
                  // session before it's even finished connecting, leaving
                  // the countdown stuck until its own safety timeout.
                  // The mic orb itself doesn't need the same dimming: its
                  // countdown state already reads as "busy" on its own,
                  // and a tap on it mid-transition is already a no-op via
                  // [BookController.startListening]/[stopListening]'s own
                  // guard.
                  final resetBusy =
                      controller.isTransitioning || _countdownSeconds != null;

                  return Padding(
                    padding: EdgeInsets.only(
                      top: 1.h,
                      bottom: 2.h,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        _MicOrb(
                          isListening: controller.isListening,
                          countdown: _countdownSeconds,
                          onTap: toggleMicrophone,
                        ),
                        SizedBox(width: 3.w),
                        IgnorePointer(
                          ignoring: resetBusy,
                          child: AnimatedOpacity(
                            duration: const Duration(milliseconds: 150),
                            opacity: resetBusy ? 0.4 : 1,
                            child: _ResetButton(
                              onTap: () => _readingController.resetPage(),
                            ),
                          ),
                        ),
                      ],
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
/// pulse plays while [isListening] is true or [countdown] is running, and
/// [onTap] is the same toggle callback as before. While [countdown] is
/// non-null the button shows the remaining seconds instead of the mic icon
/// and switches to a distinct amber gradient, so the first-start wait
/// reads as "getting ready" rather than looking identical to already
/// listening.
class _MicOrb extends StatefulWidget {
  const _MicOrb({
    required this.isListening,
    required this.countdown,
    required this.onTap,
  });

  final bool isListening;
  final int? countdown;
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
    final isCountingDown = widget.countdown != null;
    final colors = isCountingDown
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
            if (widget.isListening || isCountingDown)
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
                child: isCountingDown
                    ? Text(
                        '${widget.countdown}',
                        style: TextStyle(
                          fontSize: 3.h,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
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

/// Smaller, secondary button next to the mic orb that clears the current
/// page's reading progress so it can be read again from the start —
/// separate from the mic itself, which only ever starts/stops listening.
class _ResetButton extends StatelessWidget {
  const _ResetButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      shape: const CircleBorder(),
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Container(
          width: 5.h,
          height: 5.h,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.white.withOpacity(0.08),
            border: Border.all(
              color: Colors.white.withOpacity(0.18),
              width: 1.5,
            ),
          ),
          child: Icon(
            Icons.refresh_rounded,
            size: 2.6.h,
            color: Colors.white70,
          ),
        ),
      ),
    );
  }
}
