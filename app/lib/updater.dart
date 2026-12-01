import 'package:flutter/services.dart';

/// The Mac app's updater, Sparkle, which `AppDelegate.swift` answers for. A
/// release build carries the public key that turns it on; a build without the
/// key, or any other platform, has no channel handler, so the menu item stays
/// out.
const updaterChannel = MethodChannel('io.github.shir0o.budget/updater');

/// Whether this build can check for updates: a signed Mac release with the
/// Sparkle key built in.
Future<bool> updatesAvailable() async {
  try {
    return await updaterChannel.invokeMethod<bool>('isAvailable') ?? false;
  } on MissingPluginException {
    return false;
  } on PlatformException {
    return false;
  }
}

/// Asks Sparkle to check now, showing its own update window.
Future<void> checkForUpdates() async {
  try {
    await updaterChannel.invokeMethod<void>('checkForUpdates');
  } on MissingPluginException {
    // A build without the updater has nothing to check.
  } on PlatformException {
    // Sparkle has already shown the person what went wrong.
  }
}
