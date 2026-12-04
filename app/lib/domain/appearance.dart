enum AppearanceMode { system, light, dark }

class Appearance {
  const Appearance({
    this.mode = AppearanceMode.system,
    this.glass = true,
    this.motion = true,
    this.accent,
  });

  final AppearanceMode mode;
  final bool glass;
  final bool motion;
  final int? accent;

  Appearance withMode(AppearanceMode mode) =>
      Appearance(mode: mode, glass: glass, motion: motion, accent: accent);

  Appearance withGlass(bool glass) =>
      Appearance(mode: mode, glass: glass, motion: motion, accent: accent);

  Appearance withMotion(bool motion) =>
      Appearance(mode: mode, glass: glass, motion: motion, accent: accent);

  Appearance withAccent(int? accent) =>
      Appearance(mode: mode, glass: glass, motion: motion, accent: accent);
}

abstract interface class AppearanceRepository {
  Future<Appearance> read();
  Future<void> save(Appearance appearance);
}
