import 'dart:async';

import 'package:ebook_learning/features/book/controller/book_controller.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:page_flip/page_flip.dart';
import 'package:sizer/sizer.dart';

import '../data/sample_book.dart';
import 'book_page_view.dart';

/// Safety cap on the "connecting" wait shown on the mic button — the wait
/// itself ends as soon as the server's own `ready` message confirms the
/// stream is genuinely live; this only exists so a signal that never
/// arrives (dropped connection, server down) can't leave the button
/// stuck counting forever.
const _connectTimeout = Duration(seconds: 10);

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

  /// Seconds elapsed while waiting for the stream connection to actually
  /// go live, or null when not waiting. Counts up rather than down since
  /// there's no fixed duration to count down from — see [toggleMicrophone].
  int? _countdownSeconds;

  /// True for a brief moment right after the connection goes live, so the
  /// button reads "Started" instead of jumping straight from a countdown
  /// number to the plain mic icon.
  bool _justStarted = false;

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
    _readingController.onStreamReady = null;
    _readingController.stopListening();
    super.dispose();
  }

  /// Toggles the mic. Tapping to start doesn't wait for the connection
  /// itself to resolve before showing something — [BookController] flips
  /// [BookController.isListening] on immediately for that. What this waits
  /// for is the server's own confirmation ([BookController.onStreamReady],
  /// fed
  /// by the `ready` message) that the stream is genuinely live, so the
  /// button can count up through that gap instead of sitting there looking
  /// like nothing happened, then read "Started" for a moment once it
  /// actually is — capped by [_connectTimeout] so a signal that never
  /// arrives can't leave it stuck counting forever.
  Future<void> toggleMicrophone() async {
    if (_readingController.isListening) {
      await _readingController.stopListening();
      return;
    }

    if (_countdownSeconds != null) return;

    final ready = Completer<void>();
    _readingController.onStreamReady = () {
      if (!ready.isCompleted) ready.complete();
    };

    final startFuture = _readingController.startListening();

    setState(() => _countdownSeconds = 0);
    final ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _countdownSeconds = (_countdownSeconds ?? 0) + 1);
    });

    // Whichever comes first: the server's own ready signal, or
    // startListening() finishing without ever actually going live — a
    // permission denial or an instant connection failure means no ready
    // message is ever coming, so there's no point waiting out the rest of
    // the timeout for one.
    await Future.any<void>([
      ready.future,
      startFuture.then((_) {
        if (!_readingController.isListening && !ready.isCompleted) {
          ready.complete();
        }
      }),
    ]).timeout(_connectTimeout, onTimeout: () {});

    ticker.cancel();
    _readingController.onStreamReady = null;
    if (!mounted) return;

    setState(() {
      _countdownSeconds = null;
      _justStarted = true;
    });
    Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _justStarted = false);
    });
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
              /// Wrapped in GetBuilder because listening/checking state
              /// changes from a background chunk-recording loop in the
              /// controller, not only right after an awaited call here.
              GetBuilder<BookController>(
                builder: (controller) {
                  // Reset is disabled and dimmed while a session is active,
                  // still connecting, or winding down — resetting mid-flight
                  // would clear progress that an already in-flight segment
                  // result is about to repopulate anyway, via
                  // [BookController]'s own guard in [resetPage].
                  final resetBusy = controller.isListening ||
                      controller.isChecking ||
                      _countdownSeconds != null;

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
                          isChecking: controller.isChecking,
                          countdown: _countdownSeconds,
                          justStarted: _justStarted,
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
/// pulse plays while [isListening] is true, and [onTap] is the same toggle
/// callback as before. While [isChecking] is true (a just-recorded chunk is
/// being uploaded and graded) the button shows a spinner instead of the mic
/// icon and switches to a distinct amber gradient, so that in-flight grading
/// reads as "checking" rather than looking identical to plain listening.
///
/// While [countdown] is non-null the button shows the elapsed seconds
/// instead of the mic icon and switches to the same amber gradient, so the
/// connecting wait reads as "getting ready" rather than looking broken;
/// [justStarted] then briefly shows "Started" once the connection actually
/// goes live, before settling into the normal listening look.
class _MicOrb extends StatefulWidget {
  const _MicOrb({
    required this.isListening,
    required this.isChecking,
    required this.countdown,
    required this.justStarted,
    required this.onTap,
  });

  final bool isListening;
  final bool isChecking;
  final int? countdown;
  final bool justStarted;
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
    final isConnecting = widget.countdown != null;
    final colors = (isConnecting || widget.isChecking)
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
            if (widget.isListening || isConnecting)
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
                child: isConnecting
                    ? Text(
                        '${widget.countdown}',
                        style: TextStyle(
                          fontSize: 3.h,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      )
                    : widget.justStarted
                        ? Text(
                            'Started',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 1.3.h,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          )
                        : widget.isChecking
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
