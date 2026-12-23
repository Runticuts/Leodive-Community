# Leodive Community

Free iPhone client for user-reviewed routines. Requires iOS 17 or later. The app offers local calculations, city times, conversions, supported search links and named Shortcuts. The optional ChatGPT connection is designed for an eligible account. It does not require Apple Intelligence or a Mac at runtime. This is an experimental build. Direct sign-in, session restoration and Clock handoffs have been tested on an iPhone 17. Testing on a physical iPhone 13 is pending.

## First run on an older iPhone

In TestFlight, install **Leodive Community** using the invited account. Select **ChatGPT** and tap **Continue with ChatGPT**. After signing in on OpenAI’s page, check the model picker. Enter “Multiply seven by eight”, tap **Ask ChatGPT**, then **Review suggestion**. Expect 56. No Apple Intelligence, API key, clipboard transfer or shortcut is required for this check.

For Clock, use **Examples and setup** to add the matching shortcut once. Skip this step if already present. Ask “Which Clock tab should I use for measuring lap splits?” and review the suggestion before tapping **Run Leodive Stopwatch**. Check that Stopwatch is selected. This does not start timing.

## Hands-free entry and follow-ups

Say “Siri, talk to Leodive Community” or assign **Talk to Leo** to the Action Button. The intent opens the app for one command on an unlocked phone. Wait for Listening. This one-command entry stops when you leave. Invoke it again between commands. Siri and the Action Button are optional. A cold launch can start Talk while the model list loads. A command that needs ChatGPT during connection remains visible for manual submission.

In **Voice actions**, **Instant app navigation** lets clear app and Clock commands skip the model even in ChatGPT mode. This requires the corresponding shortcuts below. Try “Open Clock then find the tab for other cities”, followed by “Tap Stopwatch” within 90 seconds. “Switch back” uses recent requests. The app cannot see if you changed tabs yourself. Clear command preserves this temporary history. Typed commands offer a direct shortcut button. An accepted shortcut request does not prove the shortcut completed.

## Hands-free Clock (experimental)

Under **Voice actions**, choose **Start hands-free Clock** to begin a dedicated on-device microphone session for up to 60 seconds, including while another app is visible. No audio or transcript goes to ChatGPT in this mode. It uses the existing Clock shortcuts and accepts only Stopwatch and World Clock navigation. Say “Tap Stopwatch”, wait for Clock, then say “Tap World Clock”. Say “Stop listening” or use the Stop listening button to end early. Interruption or recognition failure may end the session sooner. Recording can silence other audio.

The operating system may decline opening Shortcuts while Community is in the background. For one automatic retry, enable **Finish pending tab on return** before starting. Return to Community within 12 seconds of the declined request. Otherwise use the pending tab button promptly or repeat the request. Returning is a user action. The app does not read the screen of Clock or verify the selected tab.

## iPhone guide reader

Choose **Browse iPhone User Guide**. Apple receives web requests for its public pages in a temporary web view. Type a command and tap Go, or use Talk once per command. Try “Scroll down”, “Find the numbered grid”, “Scroll up” and “Open mobility”. Commands are matched locally against headings and links, without sending the command to a model. The reader checks the origin and article ID. This only controls the guide inside Community.

## Talk and spoken updates

Tap Talk once and speak. Pause for about a second at the end. Leodive gives you extra time after a short app name or an unfinished phrase like “search for”. Finish remains available to end early. Cancel listening discards the pending action. A time limit or missing final transcript leaves the command for review.

In **Voice actions**, choose **Voice** and use **Preview voice**. Leo is an AI-generated voice. Twenty short recordings ship with the app for common updates, including ChatGPT progress, reviews and app switches. Playback needs no network connection or model download. Verified ChatGPT routines now give spoken calculations, city times or a suggested Clock tab using installed Apple speech. Searches stay private in narration. If you prefer one voice for every line, select an installed voice or **Automatic · Apple**. Automatic favours Premium and Enhanced English voices, then the preferred English dialect. On iOS 27 you can download a Premium voice under Settings → Accessibility → Read & Speak → Voices → English → Voice. Earlier systems may call the menu Spoken Content. The assets are separate from the app and availability varies by device. Leodive refreshes the options when you return. A manual choice applies only to Leodive. Spoken updates are on by default and can be muted here. The microphone closes before narration. The app speaks local answers and announces supported voice handoffs as the destination opens. Navigation no longer waits for a spoken line to finish. Cancel before the command finishes if needed. A destination that takes over audio may interrupt a cue. It does not read out search terms or treat an accepted link as proof that a task finished.

Automatic searches, automatic ChatGPT requests and automatic shortcut launches are optional and off by default. In ChatGPT mode, enabling the ChatGPT voice switch sends your final transcript to OpenAI after Talk. With instant actions off, only an explicitly named app or Clock tab that matches on the phone and in the model response can open automatically. Try “Open Clock then tap Stopwatch” after checking the shortcut. Other suggestions wait for review. Turn the option off to edit speech before sending. Local mode has its own switch.

## Build

With Xcode and XcodeGen installed, run `bash prepare.sh` and open LeodiveCommunity.xcodeproj. Set your own unique app identifier and signing team. Build the LeodiveCommunity scheme. No provider secrets or purchased API credits are required in the source. The example identifier must be replaced before distribution.

## Test

Run `bash check-routes.sh` after preparing the project for offline navigation, expiry and spoken-answer checks.

1. Choose On iPhone. Enter “Multiply seven by eight” and review 56. Enter “Add four” within 90 seconds and review 60.
2. Choose ChatGPT and Continue with ChatGPT. Authorise only the expected app in OpenAI’s browser page. Cancel once to confirm recovery. Check the account’s available models. Do not paste a password or token into Leodive.
3. Ask a sample question, review the actual response and compare the values. Verify plan usage in [ChatGPT settings](https://chatgpt.com/settings/usage). Repeat after closing and reopening the app. Test sign-out and denied access.
4. For optional app opening, use [Leodive Open](https://www.icloud.com/shortcuts/a32d20e5acd941fcaaa863e8d671ab95). It opens the app supplied as Shortcut Input and returns nothing. [Leodive Stopwatch](https://www.icloud.com/shortcuts/99a1c5b1b2d14317a1a21b84956f2d24) and [Leodive World Clock](https://www.icloud.com/shortcuts/64475a25353a442483799d5907589856) each select one Clock tab. Review the actions and keep their names. Alarms and Timers still need separate shortcuts. The app cannot verify the foreground screen or perform arbitrary taps.
5. Type “Open YouTube app and search for Bluey videos” and choose **Search YouTube directly**. This sends the query to the installed app without OpenAI or Shortcuts. The separate **Instant voice searches** option is off by default. When enabled it takes priority over both voice modes on a clear, supported search. YouTube, Spotify, Apple Maps, Google Maps, Waze and App Store have search routes. A successful handoff does not verify results.

## Privacy and limitations

Speech recognition requires an on-device voice recogniser and permission. Typing is available without microphone permission. Ask ChatGPT sends the displayed request plus formatting guidance to OpenAI. ChatGPT usage limits or enabled credits may apply. The model list is requested on connection and restoration. The app uses an ephemeral browser callback on this phone’s loopback interface, verifies the OpenAI ID token with Apple Security, and stores credentials in the device-only Keychain. Sign-out attempts remote revocation and clears local credentials. A registration identifier, account subject and installation ID are retained for reconnecting. External apps receive searches only when opened and may retain history. No continuous screen monitoring, private launcher, developer-mode helper or automatic purchases are included.

See [OpenAI’s sign-in specification](https://developers.openai.com/siwc/token-sharing-open-source/sign-in). This independent app is not endorsed by OpenAI. Modified Stardive components are credited in Shared/Attribution.txt under the Apache 2.0 licence in Shared/LICENSE.
