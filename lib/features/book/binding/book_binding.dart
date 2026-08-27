import 'package:get/get.dart';

import '../../../core/services/speech/azure_pronunciation_service.dart';
import '../../../core/services/tts/tts_service.dart';
import '../controller/book_controller.dart';


class BookBinding extends Bindings{
  @override
  void dependencies(){
   Get.lazyPut<AzurePronunciationService>(() => AzurePronunciationService());
   Get.lazyPut<TtsService>(() => TtsService());
   Get.lazyPut<BookController>(() => BookController(Get.find<AzurePronunciationService>()));
  }
}
