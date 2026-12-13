import 'package:material_ui/material_ui.dart';
import 'screens/home_screen.dart';

class BlindNavApp extends StatelessWidget {
  const BlindNavApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'BlindNav Open',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
            colorScheme: ColorScheme.fromSeed(
                seedColor: const Color(0xff176b68),
                brightness: Brightness.light),
            useMaterial3: true,
            scaffoldBackgroundColor: const Color(0xfff4f7f6)),
        home: const HomeScreen(),
      );
}
