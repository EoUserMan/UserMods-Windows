# UserMods Windows

Windows desktop edition of **UserMods**, adapted from the Android project while keeping its feature set and visual identity.

## Included from the original project

- Profiles and selected mod lists
- Mod library and DLL import
- DLL/PE/CLR inspection
- AI-assisted mod compatibility analysis and conversion workflow
- BepInEx package inspection and preparation UI
- Optimization settings
- Runtime log viewer (reads local UserMods/BepInEx log files)
- Rankings and Supabase account/admin panels
- Supabase Edge Functions, database migrations, and the decompiler worker source

## Windows-specific adaptation

- Flutter Windows desktop build (x64).
- Native Windows/Winlator Among Us detection using common Steam and user install locations.
- The virtual-environment screen deliberately does **not** launch the original game directly. Starting a modded session remains disabled until the Windows BepInEx/FusionCore isolation and bootstrap are implemented.
- Android-only share intents, Logcat, Android Keystore and Android game channels are not used as Windows capabilities. Innersloth account handoff and secure token storage need a Windows-native implementation before they can be enabled.

## Build

GitHub Actions runs on Windows and generates the Flutter Windows runner before compiling:

1. `flutter create --platforms=windows .`
2. `flutter pub get`
3. `flutter analyze`
4. `flutter build windows --release`

Run **Build UserMods Windows** from the Actions tab or push a change to `main`. The workflow uploads a ZIP containing the Windows release files.

## Winlator testing

The Windows build can be copied to a Winlator container to test startup, navigation, file selection, and Among Us detection. A successful desktop build does not prove that Among Us or BepInEx can run in that container. The game must be installed there for game detection, and the modded virtual runtime is a separate integration task.

## Security and compatibility

- The app must not fake Innersloth/Google authentication, age-gate results, or game identity.
- DLL import and PE inspection do not imply that a DLL is compatible or safe to execute.
- Windows mods must match the game's architecture and runtime (normally x64); Android ARM64 binaries and Android-specific FusionCore components are not interchangeable with Windows.
- Supabase client keys are public client credentials; service-role secrets must remain server-side.
