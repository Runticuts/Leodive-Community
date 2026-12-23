# Leodive Community

Free iPhone client for user-reviewed routines. Requires iOS 17 or later. The app offers local calculations, city times, conversions, supported search links and named Shortcuts. The optional ChatGPT connection is designed for an eligible account. It does not require Apple Intelligence or a Mac at runtime. This is an experimental build. Successful live account authorisation and an iPhone 13 test remain release gates.

## Build

With Xcode and XcodeGen installed, run `bash prepare.sh` and open LeodiveCommunity.xcodeproj. Set your own unique app identifier and signing team. Build the LeodiveCommunity scheme. No provider secrets or purchased API credits are required in the source. The example identifier must be replaced before distribution.

## Test

1. Choose On iPhone. Enter “Multiply seven by eight” and review 56. Enter “Add four” within 90 seconds and review 60.
2. Choose ChatGPT and Continue with ChatGPT. Authorise only the expected app in OpenAI’s browser page. Cancel once to confirm recovery. Check the account’s available models. Do not paste a password or token into Leodive.
3. Ask a sample question, review the actual response and compare the values. Verify plan usage in [ChatGPT settings](https://chatgpt.com/settings/usage). Repeat after closing and reopening the app. Test sign-out and denied access.
4. For optional app opening, add a shortcut named Leodive Open. Set Open App to Shortcut Input, followed by Nothing. For Clock, add a shortcut named Leodive Stopwatch using Clock’s Open Tab set to Stopwatch. Repeat for World Clock. Review each shortcut before running. The app cannot verify the foreground screen or perform arbitrary taps.

## Privacy and limitations

Speech recognition requires an on-device voice recogniser and permission. Typing is available without microphone permission. Ask ChatGPT sends the displayed request plus formatting guidance to OpenAI. ChatGPT usage limits or enabled credits may apply. The model list is requested on connection and restoration. The app uses an ephemeral browser callback on this phone’s loopback interface, verifies the OpenAI ID token with Apple Security, and stores credentials in the device-only Keychain. Sign-out attempts remote revocation and clears local credentials. A registration identifier, account subject and installation ID are retained for reconnecting. External apps receive searches only when opened and may retain history. No continuous screen monitoring, private launcher, developer-mode helper or automatic purchases are included.

See [OpenAI’s sign-in specification](https://developers.openai.com/siwc/token-sharing-open-source/sign-in). This independent app is not endorsed by OpenAI. Modified Stardive components are credited in Shared/Attribution.txt under the Apache 2.0 licence in Shared/LICENSE.
