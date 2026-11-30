import 'dart:async';
import 'dart:io';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';

/// What the phone's own Bluetooth is doing, as far as the person needs to know.
enum PhoneBluetooth {
  /// Not known yet, or just switching: wait a moment.
  checking,
  on,
  off,

  /// Bluetooth is on, but the app has not been allowed to use it.
  notAllowed,

  /// This phone has no Bluetooth.
  missing,
}

PhoneBluetooth phoneBluetoothFrom(BluetoothAdapterState state) =>
    switch (state) {
      BluetoothAdapterState.on => PhoneBluetooth.on,
      BluetoothAdapterState.off ||
      BluetoothAdapterState.turningOff => PhoneBluetooth.off,
      BluetoothAdapterState.unauthorized => PhoneBluetooth.notAllowed,
      BluetoothAdapterState.unavailable => PhoneBluetooth.missing,
      BluetoothAdapterState.turningOn ||
      BluetoothAdapterState.unknown => PhoneBluetooth.checking,
    };

/// The phone's Bluetooth state, and a way to ask for it to be switched on. A seam so screens can
/// be tested without a phone.
abstract class PhoneBluetoothSource {
  /// The current state first, then every change.
  Stream<PhoneBluetooth> get states;

  /// Android can ask the person to switch Bluetooth on. An iPhone cannot be asked: the person
  /// does it in Control Center or Settings, and [states] reports it.
  bool get canAskToTurnOn;

  Future<void> askToTurnOn();
}

class FlutterBluePlusPhoneBluetooth implements PhoneBluetoothSource {
  const FlutterBluePlusPhoneBluetooth();

  @override
  Stream<PhoneBluetooth> get states =>
      FlutterBluePlus.adapterState.map(phoneBluetoothFrom).distinct();

  @override
  bool get canAskToTurnOn => Platform.isAndroid;

  @override
  Future<void> askToTurnOn() async {
    try {
      await FlutterBluePlus.turnOn();
    } catch (_) {
      /* the person said no, or the phone refused: states shows what is true */
    }
  }
}
