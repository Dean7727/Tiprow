import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'screens/splash_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const TermailApp());
}

class TermailApp extends StatelessWidget {
  const TermailApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Tiprow',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        primaryColor: Colors.blue.shade400,
        scaffoldBackgroundColor: const Color(0xFF1E1E2E),
        textTheme: GoogleFonts.notoSansTcTextTheme(
          ThemeData.dark().textTheme,
        ),
        colorScheme: ColorScheme.dark(
          primary: Colors.blue.shade400,
          secondary: Colors.blue.shade400,
        ),
      ),
      home: const SplashScreen(),
    );
  }
}
