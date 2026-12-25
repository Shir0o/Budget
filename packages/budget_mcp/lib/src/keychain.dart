/// Native macOS Keychain reads for the store keys the app writes.
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// Reads the login Keychain generic-password item whose account is [account]
/// directly through the Security framework, so the signed `budget-mcp`
/// binary owns the access rather than `/usr/bin/security`.
///
/// Returns null when the item is missing, the Keychain refuses the read, or
/// this isn't macOS.
String? readKeychainPassword(String account) {
  if (!Platform.isMacOS) return null;
  final fw = _frameworks;
  final accountNative = account.toNativeUtf8(allocator: calloc);
  final keys = calloc<Pointer<Void>>(4);
  final values = calloc<Pointer<Void>>(4);
  final result = calloc<Pointer<Void>>();
  Pointer<Void>? accountString;
  Pointer<Void>? query;
  try {
    accountString = fw.cfStringCreateWithCString(
      nullptr,
      accountNative,
      _utf8Encoding,
    );
    if (accountString == nullptr) return null;
    keys[0] = fw.kSecClass;
    values[0] = fw.kSecClassGenericPassword;
    keys[1] = fw.kSecAttrAccount;
    values[1] = accountString;
    keys[2] = fw.kSecReturnData;
    values[2] = fw.kCfBooleanTrue;
    keys[3] = fw.kSecMatchLimit;
    values[3] = fw.kSecMatchLimitOne;
    query = fw.cfDictionaryCreate(
      nullptr,
      keys,
      values,
      4,
      fw.typeKeyCallBacks,
      fw.typeValueCallBacks,
    );
    if (query == nullptr) return null;
    if (fw.secItemCopyMatching(query, result) != 0) return null;
    final data = result.value;
    if (data == nullptr) return null;
    final length = fw.cfDataGetLength(data);
    final bytes = fw.cfDataGetBytePtr(data);
    if (bytes == nullptr || length <= 0) return null;
    final copy = bytes.asTypedList(length).toList(growable: false);
    try {
      return utf8.decode(copy);
    } on FormatException {
      return null;
    }
  } finally {
    if (result.value != nullptr) fw.cfRelease(result.value);
    if (query != null) fw.cfRelease(query);
    if (accountString != null) fw.cfRelease(accountString);
    calloc.free(accountNative);
    calloc.free(keys);
    calloc.free(values);
    calloc.free(result);
  }
}

const _utf8Encoding = 0x08000100;

final _frameworks = _Frameworks();

typedef _CfStringCreateWithCStringNative = Pointer<Void> Function(
  Pointer<Void>,
  Pointer<Utf8>,
  Uint32,
);
typedef _CfStringCreateWithCString = Pointer<Void> Function(
  Pointer<Void>,
  Pointer<Utf8>,
  int,
);
typedef _CfDictionaryCreateNative = Pointer<Void> Function(
  Pointer<Void>,
  Pointer<Pointer<Void>>,
  Pointer<Pointer<Void>>,
  IntPtr,
  Pointer<Void>,
  Pointer<Void>,
);
typedef _CfDictionaryCreate = Pointer<Void> Function(
  Pointer<Void>,
  Pointer<Pointer<Void>>,
  Pointer<Pointer<Void>>,
  int,
  Pointer<Void>,
  Pointer<Void>,
);
typedef _CfDataGetBytePtrNative = Pointer<Uint8> Function(Pointer<Void>);
typedef _CfDataGetBytePtr = Pointer<Uint8> Function(Pointer<Void>);
typedef _CfDataGetLengthNative = IntPtr Function(Pointer<Void>);
typedef _CfDataGetLength = int Function(Pointer<Void>);
typedef _CfReleaseNative = Void Function(Pointer<Void>);
typedef _CfRelease = void Function(Pointer<Void>);
typedef _SecItemCopyMatchingNative = Int32 Function(
  Pointer<Void>,
  Pointer<Pointer<Void>>,
);
typedef _SecItemCopyMatching = int Function(
  Pointer<Void>,
  Pointer<Pointer<Void>>,
);

final class _Frameworks {
  _Frameworks()
    : _cf = DynamicLibrary.open(
        '/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation',
      ),
      _sec = DynamicLibrary.open(
        '/System/Library/Frameworks/Security.framework/Security',
      ) {
    cfStringCreateWithCString = _cf
        .lookupFunction<
          _CfStringCreateWithCStringNative,
          _CfStringCreateWithCString
        >('CFStringCreateWithCString');
    cfDictionaryCreate = _cf
        .lookupFunction<_CfDictionaryCreateNative, _CfDictionaryCreate>(
          'CFDictionaryCreate',
        );
    cfDataGetBytePtr = _cf
        .lookupFunction<_CfDataGetBytePtrNative, _CfDataGetBytePtr>(
          'CFDataGetBytePtr',
        );
    cfDataGetLength = _cf
        .lookupFunction<_CfDataGetLengthNative, _CfDataGetLength>(
          'CFDataGetLength',
        );
    cfRelease = _cf.lookupFunction<_CfReleaseNative, _CfRelease>('CFRelease');
    secItemCopyMatching = _sec
        .lookupFunction<_SecItemCopyMatchingNative, _SecItemCopyMatching>(
          'SecItemCopyMatching',
        );
    kSecClass = _constant(_sec, 'kSecClass');
    kSecClassGenericPassword = _constant(_sec, 'kSecClassGenericPassword');
    kSecAttrAccount = _constant(_sec, 'kSecAttrAccount');
    kSecReturnData = _constant(_sec, 'kSecReturnData');
    kSecMatchLimit = _constant(_sec, 'kSecMatchLimit');
    kSecMatchLimitOne = _constant(_sec, 'kSecMatchLimitOne');
    kCfBooleanTrue = _constant(_cf, 'kCFBooleanTrue');
    typeKeyCallBacks = _cf
        .lookup<Uint8>('kCFTypeDictionaryKeyCallBacks')
        .cast();
    typeValueCallBacks = _cf
        .lookup<Uint8>('kCFTypeDictionaryValueCallBacks')
        .cast();
  }

  final DynamicLibrary _cf;
  final DynamicLibrary _sec;

  late final _CfStringCreateWithCString cfStringCreateWithCString;
  late final _CfDictionaryCreate cfDictionaryCreate;
  late final _CfDataGetBytePtr cfDataGetBytePtr;
  late final _CfDataGetLength cfDataGetLength;
  late final _CfRelease cfRelease;
  late final _SecItemCopyMatching secItemCopyMatching;

  late final Pointer<Void> kSecClass;
  late final Pointer<Void> kSecClassGenericPassword;
  late final Pointer<Void> kSecAttrAccount;
  late final Pointer<Void> kSecReturnData;
  late final Pointer<Void> kSecMatchLimit;
  late final Pointer<Void> kSecMatchLimitOne;
  late final Pointer<Void> kCfBooleanTrue;
  late final Pointer<Void> typeKeyCallBacks;
  late final Pointer<Void> typeValueCallBacks;

  /// The value of a CoreFoundation/Security global, which is itself a pointer.
  static Pointer<Void> _constant(DynamicLibrary library, String name) =>
      library.lookup<Pointer<Void>>(name).value;
}
