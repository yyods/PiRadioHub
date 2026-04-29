# PiRadioHub Flutter App

Android-first Flutter client for the PiRadioHub controller.

## Development

```bash
flutter pub get
flutter test
flutter run
```

The app starts in local demo mode so UI and workflow development can continue
without Raspberry Pis. Demo mode simulates device and station CRUD, play/stop,
pause/resume, volume changes, reboot state, and MPD recovery actions.

Use the settings button in the app bar to switch from demo mode to a real
controller URL when Raspberry Pi agents are available.
