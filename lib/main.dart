import 'package:ebook_learning/core/bindings/init_binding.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:get/get.dart';
import 'package:sizer/sizer.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'constants/color_constants.dart';
import 'core/routes/App_Routing.dart';


void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  Get.put<SharedPreferences>(prefs, permanent: true);
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  // This widget is the root of your application.
  @override
  Widget build(BuildContext context) {

    return Sizer(
        builder: (context, orientation, deviceType) {
          return GetMaterialApp(
            // 1. Keep this for global services
            initialBinding: Binding(),

            // 2. This must match the 'name' in your App Routes
            initialRoute: '/',

            // 3. REMOVE 'home: SplashScreen()'.
            // Having 'home' here can bypass the Binding attached to the '/' route.

            getPages: AppRoutes.routes,
            builder: EasyLoading.init(),
            title: 'EBook Learning',
            debugShowCheckedModeBanner: false,
            theme: ThemeData(
              // scaffoldBackgroundColor: backgroundColor,
              colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
            ),
          );
        }
    );
  }
}

