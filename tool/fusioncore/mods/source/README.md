# UserMods Innersloth account bridge

The source in `Plugin.cs` is an independent implementation of the mobile authentication handoff observed in EriMods-Celular v1.20.0.

The app validates the official Innersloth Google JWT, keeps its primary copy encrypted with Android Keystore, and writes a short-lived-use copy to the app-private file:

`files/erikore-login-innersloth.txt`

The BepInEx plugin reads that file inside the host app process and integrates with the game's Google Play Games / EOS login flow by intercepting:

- `GooglePlayGames.PlayGamesPlatform.GetIdToken`
- `GooglePlayGames.PlayGamesPlatform.IsAuthenticated`
- `GooglePlayGames.PlayGamesPlatform.Authenticate(SignInInteractivity, ...)`
- `EOSManager.StartInitialLoginFlow` to promote the temporary LoginStatus state when needed.

The plugin is built from source during the Android GitHub Actions workflow using the BepInEx assemblies bundled with FusionCore. The binary copied by `integrate-release.sh` is only a fallback and is replaced by the CI build.

The app-side validation checks the Google issuer, the Among Us Google client audience, and token expiry. The game's authentication service remains responsible for accepting or rejecting the credential; this bridge does not claim to verify the Epic response itself.
