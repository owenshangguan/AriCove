// Entry bridge: main.dart only forwards; the real startup lives in the Chinese-named entry.
// Both the package entry (main.dart) and the build target share the same startup code.

export '主入口.dart' show main;
