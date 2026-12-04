import 'package:flutter_riverpod/flutter_riverpod.dart';

// Developer access is off each time the application starts.
final developerModeProvider = StateProvider<bool>((ref) => false);
