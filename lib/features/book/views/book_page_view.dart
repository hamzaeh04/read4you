import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:sizer/sizer.dart';

import '../../../core/services/dictionary/dictionary_service.dart';
import '../../../core/services/tts/tts_service.dart';
import '../controller/book_controller.dart';
import '../model/book_model.dart';

const _accentCyan = Color(0xFF22D3EE);
const _accentIndigo = Color(0xFF6366F1);
const _accentViolet = Color(0xFFA855F7);
const _accentPink = Color(0xFFFF3B6B);
const _panelDeep = Color(0xFF0F1130);
const _panelMid = Color(0xFF1B1440);
const _pageBg = Color(0xFFF8F9FF);
const _correctColor = Color(0xFF10B981);
const _wrongColor = Color(0xFFEF4444);
const _tentativeColor = Color(0xFF6366F1);
const _unattemptedColor = Color(0xFF1E293B);

/// Guards [_speakWord] against a rapid double-tap on the "hear it" speaker
/// button. File-scoped rather than per-widget state because [BookPageView]
/// is stateless and rebuilt often — a plain top-level flag is the simplest
/// thing that reliably survives across those rebuilds for the whole app's
/// single active "hear it" flow.
bool _isSpeakingWord = false;

/// Plays the model pronunciation of [word] through the speaker. The mic
/// stays live on the page for the whole reading session, dialog or no
/// dialog — if it kept listening while this plays, it would pick the
/// device's own speaker output back up and grade *that* as the reader's
/// attempt, "correcting" the word on its own without the reader saying
/// anything. So listening is paused for exactly the duration of playback
/// (TtsService.speak awaits completion) and resumed right after, only if
/// it was actually running before.
///
/// [onPreparing] is told `true` the moment this is invoked and `false` as
/// soon as the TTS engine's own start callback fires — the gap between a
/// tap and sound actually coming out (engine spin-up, voice loading) is
/// real, so [_SpeakerButton] uses this to show a "getting ready" state
/// instead of sitting there looking unresponsive.
///
/// Guarded by [_isSpeakingWord] against a rapid double-tap on the speaker
/// button: without it, a second tap landing while the first call is still
/// mid-flight can read [BookController.isListening] as already false (the
/// first call already paused it) and skip straight to playing the word
/// again, which is how the word ends up spoken twice for one tap.
Future<void> _speakWord(
  String word, {
  required ValueChanged<bool> onPreparing,
}) async {
  if (_isSpeakingWord) return;
  _isSpeakingWord = true;
  onPreparing(true);

  try {
    final controller = Get.find<BookController>();
    final wasListening = controller.isListening;

    if (wasListening) {
      await controller.stopListening();
    }

    await Get.find<TtsService>().speak(
      word,
      onStart: () => onPreparing(false),
    );

    if (wasListening) {
      await controller.startListening();
    }
  } finally {
    _isSpeakingWord = false;
    onPreparing(false);
  }
}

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
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(26),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [_accentCyan, _accentViolet],
        ),
        boxShadow: [
          BoxShadow(
            blurRadius: 30,
            offset: const Offset(0, 12),
            color: _accentViolet.withOpacity(0.35),
          ),
        ],
      ),
      child: Container(
        decoration: BoxDecoration(
          color: _pageBg,
          borderRadius: BorderRadius.circular(24),
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: 5.w,
            vertical: 2.5.h,
          ),
          child: Column(
            children: [
              /// BOOK TITLE
              ShaderMask(
                shaderCallback: (bounds) => const LinearGradient(
                  colors: [_accentIndigo, _accentViolet],
                ).createShader(bounds),
                child: Text(
                  page.title,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 3.h,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                    letterSpacing: 0.4,
                  ),
                ),
              ),
              SizedBox(height: 0.8.h),
              Container(
                width: 7.w,
                height: 3,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(2),
                  gradient: const LinearGradient(
                    colors: [_accentCyan, _accentViolet],
                  ),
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
                                      color: _unattemptedColor,
                                    ),
                                  )
                                : RichText(
                                    textAlign: TextAlign.left,
                                    text: TextSpan(
                                      style: TextStyle(
                                        fontSize: 1.8.h,
                                        height: 1.3,
                                        color: _unattemptedColor,
                                      ),
                                      children: [
                                        for (var i = 0;
                                            i < paragraphWordLists[p].length;
                                            i++)
                                          _wordSpan(
                                            context: context,
                                            word: paragraphWordLists[p][i],
                                            trailingSpace: i !=
                                                paragraphWordLists[p].length -
                                                    1,
                                            wordIndex:
                                                paragraphStartIndices[p] + i,
                                            controller: controller,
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

              SizedBox(height: 1.h),

              /// PAGE NUMBER
              Container(
                padding: EdgeInsets.symmetric(horizontal: 3.5.w, vertical: 0.5.h),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  color: _accentIndigo.withOpacity(0.08),
                  border: Border.all(
                    color: _accentIndigo.withOpacity(0.25),
                  ),
                ),
                child: Text(
                  '${page.pageNumber}',
                  style: TextStyle(
                    fontSize: 1.5.h,
                    fontWeight: FontWeight.w600,
                    color: _accentIndigo,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Builds one word's span. Words not yet attempted keep the paragraph's
  /// default color and aren't tappable. A word the live mic input has
  /// tentatively paced past (but hasn't been graded yet) gets a light,
  /// provisional highlight; a graded-wrong word is red, bold, and
  /// tappable to open a "hear it" dialog. Graded results always win over
  /// a tentative guess for the same word.
  TextSpan _wordSpan({
    required BuildContext context,
    required String word,
    required bool trailingSpace,
    required int wordIndex,
    required BookController controller,
  }) {
    final isCorrect = controller.correctWords.contains(wordIndex);
    final isWrong = controller.wrongWords.contains(wordIndex);
    final isTentative = !isCorrect &&
        !isWrong &&
        controller.tentativeWords.contains(wordIndex);

    return TextSpan(
      text: trailingSpace ? '$word ' : word,
      style: TextStyle(
        color: isCorrect
            ? _correctColor
            : isWrong
                ? _wrongColor
                : isTentative
                    ? _tentativeColor
                    : _unattemptedColor,
        fontWeight: isWrong ? FontWeight.bold : FontWeight.normal,
      ),
      recognizer: isWrong
          ? (TapGestureRecognizer()
            ..onTap = () => _showWrongWordDialog(context, word))
          : null,
    );
  }

  void _showWrongWordDialog(BuildContext context, String word) {
    showDialog(
      context: context,
      barrierColor: Colors.black.withOpacity(0.6),
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: EdgeInsets.symmetric(horizontal: 9.w),
        child: Container(
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(28),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [_accentPink, _accentViolet, _accentCyan],
            ),
            boxShadow: [
              BoxShadow(
                color: _accentViolet.withOpacity(0.45),
                blurRadius: 40,
                spreadRadius: 2,
              ),
            ],
          ),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(26),
              gradient: const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [_panelMid, _panelDeep],
              ),
            ),
            padding: EdgeInsets.symmetric(horizontal: 6.w, vertical: 3.5.h),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: EdgeInsets.symmetric(
                    horizontal: 3.w,
                    vertical: 0.5.h,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(20),
                    color: _accentPink.withOpacity(0.15),
                  ),
                  child: Text(
                    'TRY AGAIN',
                    style: TextStyle(
                      fontSize: 1.3.h,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.6,
                      color: const Color(0xFFFF8FA8),
                    ),
                  ),
                ),
                SizedBox(height: 2.h),
                Text(
                  word,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 3.6.h,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                    letterSpacing: 0.4,
                  ),
                ),
                SizedBox(height: 3.h),
                _SpeakerButton(word: word),
                SizedBox(height: 3.h),
                _MeaningPanel(word: word),
                SizedBox(height: 3.h),
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  style: TextButton.styleFrom(
                    backgroundColor: Colors.white.withOpacity(0.06),
                    padding: EdgeInsets.symmetric(
                      horizontal: 6.w,
                      vertical: 1.3.h,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(30),
                    ),
                  ),
                  child: Text(
                    'Close',
                    style: TextStyle(
                      color: Colors.white70,
                      fontSize: 1.7.h,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Plain-English definition shown under the "hear it" speaker button in the
/// wrong-word dialog, so a reader gets both what the word sounds like and
/// what it means in one place. Looked up fresh per dialog open rather than
/// cached — these are single common words, and a lookup is cheap. Fails
/// silently (collapses to nothing) if the word isn't found or the lookup
/// errors, since a missing definition shouldn't block the rest of the
/// dialog for what's meant to be a lightweight reading aid.
class _MeaningPanel extends StatelessWidget {
  const _MeaningPanel({required this.word});

  final String word;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<String?>(
      future: DictionaryService().getMeaning(word),
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return SizedBox(
            height: 2.2.h,
            width: 2.2.h,
            child: const CircularProgressIndicator(
              strokeWidth: 2,
              valueColor: AlwaysStoppedAnimation(Colors.white38),
            ),
          );
        }

        final meaning = snapshot.data;
        if (meaning == null || meaning.isEmpty) {
          return const SizedBox.shrink();
        }

        return Container(
          padding: EdgeInsets.symmetric(horizontal: 4.w, vertical: 1.5.h),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            color: Colors.white.withOpacity(0.06),
            border: Border.all(color: Colors.white.withOpacity(0.12)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Text(
                  meaning,
                  style: TextStyle(
                    fontSize: 1.6.h,
                    height: 1.4,
                    color: Colors.white70,
                  ),
                ),
              ),
              SizedBox(width: 2.w),
              _MeaningSpeakerIcon(meaning: meaning),
            ],
          ),
        );
      },
    );
  }
}

/// Small icon-only speaker button next to a word's meaning, so the
/// definition can be read aloud the same way the word itself can — reuses
/// [_speakWord] as-is, since it works for any text, not just a single
/// word, including the same mic pause/resume and double-tap guarding.
class _MeaningSpeakerIcon extends StatefulWidget {
  const _MeaningSpeakerIcon({required this.meaning});

  final String meaning;

  @override
  State<_MeaningSpeakerIcon> createState() => _MeaningSpeakerIconState();
}

class _MeaningSpeakerIconState extends State<_MeaningSpeakerIcon> {
  bool _preparing = false;

  void _handleTap() {
    _speakWord(
      widget.meaning,
      onPreparing: (preparing) {
        if (mounted) setState(() => _preparing = preparing);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      shape: const CircleBorder(),
      child: InkWell(
        onTap: _preparing ? null : _handleTap,
        customBorder: const CircleBorder(),
        child: Padding(
          padding: EdgeInsets.all(0.8.h),
          child: _preparing
              ? SizedBox(
                  width: 1.8.h,
                  height: 1.8.h,
                  child: const CircularProgressIndicator(
                    strokeWidth: 2,
                    valueColor: AlwaysStoppedAnimation(Colors.white70),
                  ),
                )
              : Icon(
                  Icons.volume_up_rounded,
                  size: 2.2.h,
                  color: Colors.white70,
                ),
        ),
      ),
    );
  }
}

/// Glowing gradient speaker button used inside the wrong-word dialog. Drives
/// [_speakWord] itself and shows a spinner for the gap between the tap and
/// the TTS engine's own confirmation that sound has actually started, via
/// [_speakWord]'s `onPreparing` — otherwise a tap here looked unresponsive
/// for however long the engine took to spin up.
class _SpeakerButton extends StatefulWidget {
  const _SpeakerButton({required this.word});

  final String word;

  @override
  State<_SpeakerButton> createState() => _SpeakerButtonState();
}

class _SpeakerButtonState extends State<_SpeakerButton> {
  bool _preparing = false;

  void _handleTap() {
    _speakWord(
      widget.word,
      onPreparing: (preparing) {
        if (mounted) setState(() => _preparing = preparing);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      shape: const CircleBorder(),
      child: InkWell(
        onTap: _preparing ? null : _handleTap,
        customBorder: const CircleBorder(),
        child: Container(
          width: 9.h,
          height: 9.h,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [_accentCyan, _accentIndigo],
            ),
            boxShadow: [
              BoxShadow(
                color: _accentCyan.withOpacity(0.5),
                blurRadius: 24,
                spreadRadius: 1,
              ),
            ],
          ),
          child: _preparing
              ? Padding(
                  padding: EdgeInsets.all(2.4.h),
                  child: const CircularProgressIndicator(
                    strokeWidth: 2.5,
                    valueColor: AlwaysStoppedAnimation(Colors.white),
                  ),
                )
              : Icon(
                  Icons.volume_up_rounded,
                  color: Colors.white,
                  size: 4.h,
                ),
        ),
      ),
    );
  }
}
