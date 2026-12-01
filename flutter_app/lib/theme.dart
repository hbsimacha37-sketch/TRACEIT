import 'package:flutter/material.dart';

const kBlue  = Color(0xFF0052FF);
const kBlack = Color(0xFF000000);
const kRed   = Color(0xFFFF3B30);
const kGreen = Color(0xFF00C853);

final traceTheme = ThemeData(
  primaryColor: kBlue,
  scaffoldBackgroundColor: Colors.white,
  colorScheme: ColorScheme.fromSeed(seedColor: kBlue),
  appBarTheme: const AppBarTheme(
    backgroundColor: Colors.white,
    elevation: 0,
    titleTextStyle: TextStyle(
        color: kBlack, fontSize: 18, fontWeight: FontWeight.w800),
    iconTheme: IconThemeData(color: kBlack),
  ),
  elevatedButtonTheme: ElevatedButtonThemeData(
    style: ElevatedButton.styleFrom(
      backgroundColor: kBlue,
      foregroundColor: Colors.white,
      minimumSize: const Size(double.infinity, 52),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      textStyle:
          const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
    ),
  ),
  inputDecorationTheme: InputDecorationTheme(
    filled: true,
    fillColor: const Color(0xFFF5F7FB),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide.none,
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: const BorderSide(color: kBlue, width: 2),
    ),
  ),
);
