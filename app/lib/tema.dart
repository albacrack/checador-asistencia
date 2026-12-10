import 'package:material_ui/material_ui.dart';

/// Colores de marca Mezcal Amarás.
class Marca {
  static const cafe = Color(0xFF704C1C);
  static const cafeOscuro = Color(0xFF4A3212);
  static const crema = Color(0xFFF3E9D2);
  static const cremaClaro = Color(0xFFFBF6EA);
  static const tinta = Color(0xFF2B2118);
  static const verde = Color(0xFF4F6B3A);
  static const ambar = Color(0xFFB7791F);
  static const rojo = Color(0xFFA4372B);
}

ThemeData temaAmaras() {
  final esquema = ColorScheme.fromSeed(
    seedColor: Marca.cafe,
    primary: Marca.cafe,
    onPrimary: Marca.crema,
    surface: Marca.cremaClaro,
    onSurface: Marca.tinta,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: esquema,
    scaffoldBackgroundColor: Marca.crema,
    appBarTheme: const AppBarTheme(
      backgroundColor: Marca.crema,
      foregroundColor: Marca.tinta,
      elevation: 0,
      centerTitle: true,
      titleTextStyle: TextStyle(
        color: Marca.tinta,
        fontSize: 16,
        fontWeight: FontWeight.w800,
        letterSpacing: 2,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: Marca.cafe,
        foregroundColor: Marca.crema,
        minimumSize: const Size.fromHeight(56),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        textStyle: const TextStyle(
            fontSize: 16, fontWeight: FontWeight.w800, letterSpacing: 1.5),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: Marca.cafe,
        minimumSize: const Size.fromHeight(52),
        side: const BorderSide(color: Marca.cafe, width: 1.5),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        textStyle: const TextStyle(
            fontSize: 15, fontWeight: FontWeight.w700, letterSpacing: 1.2),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Marca.cremaClaro,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(6),
        borderSide: const BorderSide(color: Marca.cafe, width: 2),
      ),
    ),
    cardTheme: CardThemeData(
      color: Marca.cremaClaro,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: Marca.cafe.withValues(alpha: 0.25)),
      ),
    ),
  );
}
