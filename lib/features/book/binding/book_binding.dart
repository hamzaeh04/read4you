import 'package:get/get.dart';

import '../../../core/services/speech/pronunciation_check_service.dart';
import '../controller/book_controller.dart';


class BookBinding extends Bindings{
  @override
  void dependencies(){
   Get.lazyPut<PronunciationCheckService>(() => PronunciationCheckService());
   Get.lazyPut<BookController>(() => BookController(Get.find<PronunciationCheckService>()));
  }
}
