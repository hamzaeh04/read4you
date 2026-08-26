
import 'package:ebook_learning/features/book/binding/book_binding.dart';
import 'package:ebook_learning/features/book/model/book_model.dart';
import 'package:ebook_learning/features/book/views/book_screen.dart';
import 'package:get/get.dart';
import '../../features/book/views/book_page_view.dart';

class AppRoutes {
  static List<GetPage<dynamic>> routes = [
    GetPage(name: '/', page: () => BookScreen(),binding: BookBinding()),

  ];
}
