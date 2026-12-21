import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

Pointer<Uint8> _str(Arena a, String s) =>
    s.toNativeUtf8(allocator: a).cast<Uint8>();

/// Raw error code returned by the Rust core.
class CbxException implements Exception {
  CbxException(this.code, [this.message]);
  final int code;
  final String? message;

  @override
  String toString() =>
      'CbxException($code${message == null ? '' : ': $message'})';
}

class CbxBadPassword extends CbxException {
  CbxBadPassword() : super(8, 'bad password');
}

/// The entered password matched the duress verifier: the caller must mount the decoy empty vault.
class CbxDuress extends CbxException {
  CbxDuress() : super(9, 'duress password');
}

/// The entered password matched the delete verifier: caller must execute full
/// account destruction (crypto-shred + background overwrite), never open a session.
class CbxDelete extends CbxException {
  CbxDelete() : super(16, 'delete password');
}

/// Password policy conflict (code 15), e.g. duress equals main password.
class CbxPolicyViolation extends CbxException {
  CbxPolicyViolation() : super(15, 'security policy violation');
}

/// Hardware binding required (code 17): a v1-only operation met a v2 meta, or a
/// v2 operation was called without a usable 32-byte hardware secret.
class CbxHardwareRequired extends CbxException {
  CbxHardwareRequired() : super(17, 'hardware required');
}

/// Hardware secret mismatch (code 18): the supplied `H` does not match this
/// vault / hardware binding. Hardware-class failure, never a wrong password:
/// callers must not increment fail_count, lock, or destroy on this code.
class CbxHardwareMismatch extends CbxException {
  CbxHardwareMismatch() : super(18, 'hardware mismatch');
}

/// FFI binding for `libcbx_core.so` (opaque session handles only; keys never enter Dart).
class CbxCore {
  CbxCore._(DynamicLibrary lib, this._libraryPath)
    : _version = lib.lookupFunction<Uint32 Function(), int Function()>(
        'cbx_version',
      ),
      _sessionCount = lib.lookupFunction<Uint32 Function(), int Function()>(
        'cbx_session_count',
      ),
      _createVault = lib
          .lookupFunction<
            Int32 Function(
              Pointer<Uint8>,
              Size,
              Uint32,
              Uint32,
              Uint32,
              Pointer<Pointer<Uint8>>,
              Pointer<Size>,
              Pointer<Uint64>,
            ),
            int Function(
              Pointer<Uint8>,
              int,
              int,
              int,
              int,
              Pointer<Pointer<Uint8>>,
              Pointer<Size>,
              Pointer<Uint64>,
            )
          >('cbx_create_vault'),
      _recoveryGenerate = lib
          .lookupFunction<
            Int32 Function(Pointer<Pointer<Uint8>>, Pointer<Size>),
            int Function(Pointer<Pointer<Uint8>>, Pointer<Size>)
          >('cbx_recovery_generate'),
      _metaAddRecovery = lib
          .lookupFunction<
            Int32 Function(
              Uint64,
              Pointer<Uint8>,
              Size,
              Pointer<Uint8>,
              Size,
              Pointer<Pointer<Uint8>>,
              Pointer<Size>,
            ),
            int Function(
              int,
              Pointer<Uint8>,
              int,
              Pointer<Uint8>,
              int,
              Pointer<Pointer<Uint8>>,
              Pointer<Size>,
            )
          >('cbx_meta_add_recovery'),
      _unlock = lib
          .lookupFunction<
            Int32 Function(
              Pointer<Uint8>,
              Size,
              Pointer<Uint8>,
              Size,
              Pointer<Uint64>,
            ),
            int Function(
              Pointer<Uint8>,
              int,
              Pointer<Uint8>,
              int,
              Pointer<Uint64>,
            )
          >('cbx_unlock'),
      _unlockWithRecovery = lib
          .lookupFunction<
            Int32 Function(
              Pointer<Uint8>,
              Size,
              Pointer<Uint8>,
              Size,
              Pointer<Uint64>,
            ),
            int Function(
              Pointer<Uint8>,
              int,
              Pointer<Uint8>,
              int,
              Pointer<Uint64>,
            )
          >('cbx_unlock_with_recovery'),
      _close = lib.lookupFunction<Int32 Function(Uint64), int Function(int)>(
        'cbx_close',
      ),
      _encryptBytes = lib
          .lookupFunction<
            Int32 Function(
              Uint64,
              Pointer<Uint8>,
              Size,
              Pointer<Uint8>,
              Size,
              Pointer<Pointer<Uint8>>,
              Pointer<Size>,
            ),
            int Function(
              int,
              Pointer<Uint8>,
              int,
              Pointer<Uint8>,
              int,
              Pointer<Pointer<Uint8>>,
              Pointer<Size>,
            )
          >('cbx_encrypt_bytes'),
      _decryptBytes = lib
          .lookupFunction<
            Int32 Function(
              Uint64,
              Pointer<Uint8>,
              Size,
              Pointer<Pointer<Uint8>>,
              Pointer<Size>,
            ),
            int Function(
              int,
              Pointer<Uint8>,
              int,
              Pointer<Pointer<Uint8>>,
              Pointer<Size>,
            )
          >('cbx_decrypt_bytes'),
      _free = lib
          .lookupFunction<
            Void Function(Pointer<Uint8>, Size),
            void Function(Pointer<Uint8>, int)
          >('cbx_free'),
      _setDuress = lib
          .lookupFunction<
            Int32 Function(
              Pointer<Uint8>,
              Size,
              Pointer<Uint8>,
              Size,
              Pointer<Pointer<Uint8>>,
              Pointer<Size>,
            ),
            int Function(
              Pointer<Uint8>,
              int,
              Pointer<Uint8>,
              int,
              Pointer<Pointer<Uint8>>,
              Pointer<Size>,
            )
          >('cbx_meta_set_duress'),
      _clearDuress = lib
          .lookupFunction<
            Int32 Function(
              Pointer<Uint8>,
              Size,
              Pointer<Pointer<Uint8>>,
              Pointer<Size>,
            ),
            int Function(
              Pointer<Uint8>,
              int,
              Pointer<Pointer<Uint8>>,
              Pointer<Size>,
            )
          >('cbx_meta_clear_duress'),
      _setDelete = lib
          .lookupFunction<
            Int32 Function(
              Pointer<Uint8>,
              Size,
              Pointer<Uint8>,
              Size,
              Pointer<Pointer<Uint8>>,
              Pointer<Size>,
            ),
            int Function(
              Pointer<Uint8>,
              int,
              Pointer<Uint8>,
              int,
              Pointer<Pointer<Uint8>>,
              Pointer<Size>,
            )
          >('cbx_meta_set_delete'),
      _clearDelete = lib
          .lookupFunction<
            Int32 Function(
              Pointer<Uint8>,
              Size,
              Pointer<Pointer<Uint8>>,
              Pointer<Size>,
            ),
            int Function(
              Pointer<Uint8>,
              int,
              Pointer<Pointer<Uint8>>,
              Pointer<Size>,
            )
          >('cbx_meta_clear_delete'),
      _changePassword = lib
          .lookupFunction<
            Int32 Function(
              Uint64,
              Pointer<Uint8>,
              Size,
              Pointer<Uint8>,
              Size,
              Pointer<Uint8>,
              Size,
              Pointer<Pointer<Uint8>>,
              Pointer<Size>,
            ),
            int Function(
              int,
              Pointer<Uint8>,
              int,
              Pointer<Uint8>,
              int,
              Pointer<Uint8>,
              int,
              Pointer<Pointer<Uint8>>,
              Pointer<Size>,
            )
          >('cbx_meta_change_password'),
      _indexEncrypt = lib
          .lookupFunction<
            Int32 Function(
              Uint64,
              Pointer<Uint8>,
              Size,
              Pointer<Pointer<Uint8>>,
              Pointer<Size>,
            ),
            int Function(
              int,
              Pointer<Uint8>,
              int,
              Pointer<Pointer<Uint8>>,
              Pointer<Size>,
            )
          >('cbx_index_encrypt'),
      _indexDecrypt = lib
          .lookupFunction<
            Int32 Function(
              Uint64,
              Pointer<Uint8>,
              Size,
              Pointer<Pointer<Uint8>>,
              Pointer<Size>,
            ),
            int Function(
              int,
              Pointer<Uint8>,
              int,
              Pointer<Pointer<Uint8>>,
              Pointer<Size>,
            )
          >('cbx_index_decrypt'),
      _loopbackStart = lib
          .lookupFunction<
            Int32 Function(
              Uint64,
              Pointer<Uint8>,
              Size,
              Pointer<Uint8>,
              Size,
              Pointer<Uint16>,
              Pointer<Pointer<Uint8>>,
              Pointer<Size>,
            ),
            int Function(
              int,
              Pointer<Uint8>,
              int,
              Pointer<Uint8>,
              int,
              Pointer<Uint16>,
              Pointer<Pointer<Uint8>>,
              Pointer<Size>,
            )
          >('cbx_loopback_start'),
      _loopbackStop = lib
          .lookupFunction<Int32 Function(Uint16), int Function(int)>(
            'cbx_loopback_stop',
          ),
      _streamBeginEncrypt = lib
          .lookupFunction<
            Int32 Function(
              Uint64,
              Pointer<Uint8>,
              Size,
              Pointer<Uint8>,
              Size,
              Pointer<Uint8>,
              Size,
              Pointer<Uint64>,
            ),
            int Function(
              int,
              Pointer<Uint8>,
              int,
              Pointer<Uint8>,
              int,
              Pointer<Uint8>,
              int,
              Pointer<Uint64>,
            )
          >('cbx_stream_begin_encrypt'),
      _streamUpdate = lib
          .lookupFunction<
            Int32 Function(Uint64, Pointer<Uint8>, Size),
            int Function(int, Pointer<Uint8>, int)
          >('cbx_stream_update'),
      _streamFinish = lib
          .lookupFunction<Int32 Function(Uint64), int Function(int)>(
            'cbx_stream_finish',
          ),
      _streamBeginDecrypt = lib
          .lookupFunction<
            Int32 Function(
              Uint64,
              Pointer<Uint8>,
              Size,
              Pointer<Uint64>,
              Pointer<Uint64>,
            ),
            int Function(
              int,
              Pointer<Uint8>,
              int,
              Pointer<Uint64>,
              Pointer<Uint64>,
            )
          >('cbx_stream_begin_decrypt'),
      _streamRead = lib
          .lookupFunction<
            Int32 Function(Uint64, Pointer<Uint8>, Size, Pointer<Size>),
            int Function(int, Pointer<Uint8>, int, Pointer<Size>)
          >('cbx_stream_read'),
      _streamClose = lib
          .lookupFunction<Int32 Function(Uint64), int Function(int)>(
            'cbx_stream_close',
          ),
      // ------------------------- vault v2 hardware binding (Step 4) -------------------------
      _vaultIdGenerate = lib
          .lookupFunction<
            Int32 Function(Pointer<Pointer<Uint8>>, Pointer<Size>),
            int Function(Pointer<Pointer<Uint8>>, Pointer<Size>)
          >('cbx_vault_id_generate'),
      _precheckPassword = lib
          .lookupFunction<
            Int32 Function(Pointer<Uint8>, Size, Pointer<Uint8>, Size),
            int Function(Pointer<Uint8>, int, Pointer<Uint8>, int)
          >('cbx_meta_precheck_password'),
      _createVaultV2 = lib
          .lookupFunction<
            Int32 Function(
              Pointer<Uint8>,
              Size,
              Uint32,
              Uint32,
              Uint32,
              Pointer<Uint8>,
              Size,
              Pointer<Uint8>,
              Size,
              Pointer<Uint8>,
              Size,
              Pointer<Pointer<Uint8>>,
              Pointer<Size>,
              Pointer<Uint64>,
            ),
            int Function(
              Pointer<Uint8>,
              int,
              int,
              int,
              int,
              Pointer<Uint8>,
              int,
              Pointer<Uint8>,
              int,
              Pointer<Uint8>,
              int,
              Pointer<Pointer<Uint8>>,
              Pointer<Size>,
              Pointer<Uint64>,
            )
          >('cbx_create_vault_v2'),
      _unlockV2 = lib
          .lookupFunction<
            Int32 Function(
              Pointer<Uint8>,
              Size,
              Pointer<Uint8>,
              Size,
              Pointer<Uint8>,
              Size,
              Pointer<Uint64>,
            ),
            int Function(
              Pointer<Uint8>,
              int,
              Pointer<Uint8>,
              int,
              Pointer<Uint8>,
              int,
              Pointer<Uint64>,
            )
          >('cbx_unlock_v2'),
      _enableHardware = lib
          .lookupFunction<
            Int32 Function(
              Uint64,
              Pointer<Uint8>,
              Size,
              Pointer<Uint8>,
              Size,
              Pointer<Uint8>,
              Size,
              Pointer<Uint8>,
              Size,
              Pointer<Uint8>,
              Size,
              Pointer<Pointer<Uint8>>,
              Pointer<Size>,
            ),
            int Function(
              int,
              Pointer<Uint8>,
              int,
              Pointer<Uint8>,
              int,
              Pointer<Uint8>,
              int,
              Pointer<Uint8>,
              int,
              Pointer<Uint8>,
              int,
              Pointer<Pointer<Uint8>>,
              Pointer<Size>,
            )
          >('cbx_meta_enable_hardware'),
      _changePasswordV2 = lib
          .lookupFunction<
            Int32 Function(
              Uint64,
              Pointer<Uint8>,
              Size,
              Pointer<Uint8>,
              Size,
              Pointer<Uint8>,
              Size,
              Pointer<Uint8>,
              Size,
              Pointer<Pointer<Uint8>>,
              Pointer<Size>,
            ),
            int Function(
              int,
              Pointer<Uint8>,
              int,
              Pointer<Uint8>,
              int,
              Pointer<Uint8>,
              int,
              Pointer<Uint8>,
              int,
              Pointer<Pointer<Uint8>>,
              Pointer<Size>,
            )
          >('cbx_meta_change_password_v2'),
      _resetPassword = lib
          .lookupFunction<
            Int32 Function(
              Uint64,
              Pointer<Uint8>,
              Size,
              Pointer<Uint8>,
              Size,
              Pointer<Uint8>,
              Size,
              Pointer<Uint8>,
              Size,
              Pointer<Uint8>,
              Size,
              Pointer<Pointer<Uint8>>,
              Pointer<Size>,
            ),
            int Function(
              int,
              Pointer<Uint8>,
              int,
              Pointer<Uint8>,
              int,
              Pointer<Uint8>,
              int,
              Pointer<Uint8>,
              int,
              Pointer<Uint8>,
              int,
              Pointer<Pointer<Uint8>>,
              Pointer<Size>,
            )
          >('cbx_meta_reset_password'),
      _setDuressV2 = lib
          .lookupFunction<
            Int32 Function(
              Pointer<Uint8>,
              Size,
              Pointer<Uint8>,
              Size,
              Pointer<Uint8>,
              Size,
              Pointer<Pointer<Uint8>>,
              Pointer<Size>,
            ),
            int Function(
              Pointer<Uint8>,
              int,
              Pointer<Uint8>,
              int,
              Pointer<Uint8>,
              int,
              Pointer<Pointer<Uint8>>,
              Pointer<Size>,
            )
          >('cbx_meta_set_duress_v2'),
      _setDeleteV2 = lib
          .lookupFunction<
            Int32 Function(
              Pointer<Uint8>,
              Size,
              Pointer<Uint8>,
              Size,
              Pointer<Uint8>,
              Size,
              Pointer<Pointer<Uint8>>,
              Pointer<Size>,
            ),
            int Function(
              Pointer<Uint8>,
              int,
              Pointer<Uint8>,
              int,
              Pointer<Uint8>,
              int,
              Pointer<Pointer<Uint8>>,
              Pointer<Size>,
            )
          >('cbx_meta_set_delete_v2'),
      _exportUnbound = lib
          .lookupFunction<
            Int32 Function(
              Uint64,
              Pointer<Uint8>,
              Size,
              Pointer<Uint8>,
              Size,
              Pointer<Uint8>,
              Size,
              Pointer<Pointer<Uint8>>,
              Pointer<Size>,
            ),
            int Function(
              int,
              Pointer<Uint8>,
              int,
              Pointer<Uint8>,
              int,
              Pointer<Uint8>,
              int,
              Pointer<Pointer<Uint8>>,
              Pointer<Size>,
            )
          >('cbx_meta_export_unbound');

  final int Function() _version;
  final int Function() _sessionCount;
  final int Function(
    Pointer<Uint8>,
    int,
    int,
    int,
    int,
    Pointer<Pointer<Uint8>>,
    Pointer<Size>,
    Pointer<Uint64>,
  )
  _createVault;
  final int Function(Pointer<Pointer<Uint8>>, Pointer<Size>) _recoveryGenerate;
  final int Function(
    int,
    Pointer<Uint8>,
    int,
    Pointer<Uint8>,
    int,
    Pointer<Pointer<Uint8>>,
    Pointer<Size>,
  )
  _metaAddRecovery;
  final int Function(Pointer<Uint8>, int, Pointer<Uint8>, int, Pointer<Uint64>)
  _unlock;
  final int Function(Pointer<Uint8>, int, Pointer<Uint8>, int, Pointer<Uint64>)
  _unlockWithRecovery;
  final int Function(int) _close;
  final int Function(
    int,
    Pointer<Uint8>,
    int,
    Pointer<Uint8>,
    int,
    Pointer<Pointer<Uint8>>,
    Pointer<Size>,
  )
  _encryptBytes;
  final int Function(
    int,
    Pointer<Uint8>,
    int,
    Pointer<Pointer<Uint8>>,
    Pointer<Size>,
  )
  _decryptBytes;
  final void Function(Pointer<Uint8>, int) _free;
  final int Function(
    Pointer<Uint8>,
    int,
    Pointer<Uint8>,
    int,
    Pointer<Pointer<Uint8>>,
    Pointer<Size>,
  )
  _setDuress;
  final int Function(
    Pointer<Uint8>,
    int,
    Pointer<Pointer<Uint8>>,
    Pointer<Size>,
  )
  _clearDuress;
  final int Function(
    Pointer<Uint8>,
    int,
    Pointer<Uint8>,
    int,
    Pointer<Pointer<Uint8>>,
    Pointer<Size>,
  )
  _setDelete;
  final int Function(
    Pointer<Uint8>,
    int,
    Pointer<Pointer<Uint8>>,
    Pointer<Size>,
  )
  _clearDelete;
  final int Function(
    int,
    Pointer<Uint8>,
    int,
    Pointer<Uint8>,
    int,
    Pointer<Uint8>,
    int,
    Pointer<Pointer<Uint8>>,
    Pointer<Size>,
  )
  _changePassword;
  final int Function(
    int,
    Pointer<Uint8>,
    int,
    Pointer<Pointer<Uint8>>,
    Pointer<Size>,
  )
  _indexEncrypt;
  final int Function(
    int,
    Pointer<Uint8>,
    int,
    Pointer<Pointer<Uint8>>,
    Pointer<Size>,
  )
  _indexDecrypt;
  final int Function(
    int,
    Pointer<Uint8>,
    int,
    Pointer<Uint8>,
    int,
    Pointer<Uint16>,
    Pointer<Pointer<Uint8>>,
    Pointer<Size>,
  )
  _loopbackStart;
  final int Function(int) _loopbackStop;
  final int Function(
    int,
    Pointer<Uint8>,
    int,
    Pointer<Uint8>,
    int,
    Pointer<Uint8>,
    int,
    Pointer<Uint64>,
  )
  _streamBeginEncrypt;
  final int Function(int, Pointer<Uint8>, int) _streamUpdate;
  final int Function(int) _streamFinish;
  final int Function(int, Pointer<Uint8>, int, Pointer<Uint64>, Pointer<Uint64>)
  _streamBeginDecrypt;
  final int Function(int, Pointer<Uint8>, int, Pointer<Size>) _streamRead;
  final int Function(int) _streamClose;
  final int Function(Pointer<Pointer<Uint8>>, Pointer<Size>) _vaultIdGenerate;
  final int Function(Pointer<Uint8>, int, Pointer<Uint8>, int)
  _precheckPassword;
  final int Function(
    Pointer<Uint8>,
    int,
    int,
    int,
    int,
    Pointer<Uint8>,
    int,
    Pointer<Uint8>,
    int,
    Pointer<Uint8>,
    int,
    Pointer<Pointer<Uint8>>,
    Pointer<Size>,
    Pointer<Uint64>,
  )
  _createVaultV2;
  final int Function(
    Pointer<Uint8>,
    int,
    Pointer<Uint8>,
    int,
    Pointer<Uint8>,
    int,
    Pointer<Uint64>,
  )
  _unlockV2;
  final int Function(
    int,
    Pointer<Uint8>,
    int,
    Pointer<Uint8>,
    int,
    Pointer<Uint8>,
    int,
    Pointer<Uint8>,
    int,
    Pointer<Uint8>,
    int,
    Pointer<Pointer<Uint8>>,
    Pointer<Size>,
  )
  _enableHardware;
  final int Function(
    int,
    Pointer<Uint8>,
    int,
    Pointer<Uint8>,
    int,
    Pointer<Uint8>,
    int,
    Pointer<Uint8>,
    int,
    Pointer<Pointer<Uint8>>,
    Pointer<Size>,
  )
  _changePasswordV2;
  final int Function(
    int,
    Pointer<Uint8>,
    int,
    Pointer<Uint8>,
    int,
    Pointer<Uint8>,
    int,
    Pointer<Uint8>,
    int,
    Pointer<Uint8>,
    int,
    Pointer<Pointer<Uint8>>,
    Pointer<Size>,
  )
  _resetPassword;
  final int Function(
    Pointer<Uint8>,
    int,
    Pointer<Uint8>,
    int,
    Pointer<Uint8>,
    int,
    Pointer<Pointer<Uint8>>,
    Pointer<Size>,
  )
  _setDuressV2;
  final int Function(
    Pointer<Uint8>,
    int,
    Pointer<Uint8>,
    int,
    Pointer<Uint8>,
    int,
    Pointer<Pointer<Uint8>>,
    Pointer<Size>,
  )
  _setDeleteV2;
  final int Function(
    int,
    Pointer<Uint8>,
    int,
    Pointer<Uint8>,
    int,
    Pointer<Uint8>,
    int,
    Pointer<Pointer<Uint8>>,
    Pointer<Size>,
  )
  _exportUnbound;

  /// Path used to open this instance; worker isolates reopen the same library
  /// (each isolate needs its own function pointers / symbol bindings).
  final String _libraryPath;

  static CbxCore? _instance;

  /// Process-wide singleton. On Android loads `libcbx_core.so` from jniLibs;
  /// on desktop (tests) honors `CBX_CORE_LIB` or common build paths.
  static CbxCore instance({String? libraryPath}) {
    if (libraryPath == null && _instance != null) return _instance!;
    final String path;
    if (libraryPath != null) {
      path = libraryPath;
    } else if (Platform.isAndroid) {
      path = 'libcbx_core.so';
    } else {
      final String? env = Platform.environment['CBX_CORE_LIB'];
      final String? userProfile = Platform.environment['USERPROFILE'];
      final String? localAppData = Platform.environment['LOCALAPPDATA'];
      final List<String> candidates = [
        // 1) CBX_CORE_LIB 环境变量显式指定（可指向任意构建产物）
        if (env != null && env.isNotEmpty) env,
        // 2) 相对仓库根的 Rust 构建产物（cargo build --manifest-path rust/cbx_core/Cargo.toml）；
        //    带 ../ 的一份兼容 flutter test 工作目录为 app/ 的情况
        'rust/cbx_core/target/release/cbx_core.dll',
        'rust/cbx_core/target/debug/cbx_core.dll',
        '../rust/cbx_core/target/release/cbx_core.dll',
        '../rust/cbx_core/target/debug/cbx_core.dll',
        'rust/cbx_core/target/release/libcbx_core.dylib',
        'rust/cbx_core/target/debug/libcbx_core.dylib',
        '../rust/cbx_core/target/release/libcbx_core.dylib',
        '../rust/cbx_core/target/debug/libcbx_core.dylib',
        'rust/cbx_core/target/release/libcbx_core.so',
        'rust/cbx_core/target/debug/libcbx_core.so',
        '../rust/cbx_core/target/release/libcbx_core.so',
        '../rust/cbx_core/target/debug/libcbx_core.so',
        // 3) USERPROFILE / LOCALAPPDATA 展开的自定义 CARGO_TARGET_DIR 常见位置
        //    （变量展开，不写死用户名/盘符）
        if (userProfile != null && userProfile.isNotEmpty) ...[
          '$userProfile\\cbx_rust_target\\release\\cbx_core.dll',
          '$userProfile\\cbx_rust_target\\debug\\cbx_core.dll',
        ],
        if (localAppData != null && localAppData.isNotEmpty) ...[
          '$localAppData\\cbx_rust_target\\release\\cbx_core.dll',
          '$localAppData\\cbx_rust_target\\debug\\cbx_core.dll',
        ],
      ];
      path = candidates.firstWhere(
        (p) => File(p).existsSync(),
        orElse: () => candidates.first,
      );
    }
    final core = CbxCore._(DynamicLibrary.open(path), path);
    if (libraryPath == null) _instance = core;
    return core;
  }

  int get version => _version();
  int get sessionCount => _sessionCount();

  String _takeString(Pointer<Pointer<Uint8>> ptr, Pointer<Size> len) {
    final int n = len.value;
    final Pointer<Uint8> p = ptr.value;
    final Uint8List bytes = Uint8List.fromList(p.asTypedList(n));
    _free(p, n);
    return utf8.decode(bytes);
  }

  Uint8List _takeBytes(Pointer<Pointer<Uint8>> ptr, Pointer<Size> len) {
    final int n = len.value;
    final Pointer<Uint8> p = ptr.value;
    final Uint8List bytes = Uint8List.fromList(p.asTypedList(n));
    _free(p, n);
    return bytes;
  }

  static void _check(int rc) {
    if (rc == 0) return;
    if (rc == 8) throw CbxBadPassword();
    if (rc == 9) throw CbxDuress();
    if (rc == 16) throw CbxDelete();
    if (rc == 15) throw CbxPolicyViolation();
    if (rc == 17) throw CbxHardwareRequired();
    if (rc == 18) throw CbxHardwareMismatch();
    throw CbxException(rc);
  }

  /// 测试/兼容入口：按 Rust 错误码抛出对应异常（与 FFI 内部 `_check` 同一映射）。
  static void checkErrorCode(int rc) => _check(rc);

  /// Creates a vault; returns `(metaJson, sessionHandle)`.
  ({String metaJson, int handle}) createVault(
    String password, {
    int mKib = 262144,
    int t = 4,
    int p = 2,
  }) {
    final Arena arena = Arena();
    try {
      final Pointer<Uint8> pass = _str(arena, password);
      final Pointer<Pointer<Uint8>> outPtr = arena<Pointer<Uint8>>();
      final Pointer<Size> outLen = arena<Size>();
      final Pointer<Uint64> outHandle = arena<Uint64>();
      final int rc = _createVault(
        pass,
        utf8.encode(password).length,
        mKib,
        t,
        p,
        outPtr,
        outLen,
        outHandle,
      );
      _check(rc);
      final String meta = _takeString(outPtr, outLen);
      return (metaJson: meta, handle: outHandle.value);
    } finally {
      arena.releaseAll();
    }
  }

  String generateRecoveryKey() {
    final Arena arena = Arena();
    try {
      final Pointer<Pointer<Uint8>> outPtr = arena<Pointer<Uint8>>();
      final Pointer<Size> outLen = arena<Size>();
      _check(_recoveryGenerate(outPtr, outLen));
      return _takeString(outPtr, outLen);
    } finally {
      arena.releaseAll();
    }
  }

  String addRecoverySlot(int handle, String metaJson, String recoveryKey) {
    final Arena arena = Arena();
    try {
      final Pointer<Uint8> meta = _str(arena, metaJson);
      final Pointer<Uint8> key = _str(arena, recoveryKey);
      final Pointer<Pointer<Uint8>> outPtr = arena<Pointer<Uint8>>();
      final Pointer<Size> outLen = arena<Size>();
      final int rc = _metaAddRecovery(
        handle,
        meta,
        utf8.encode(metaJson).length,
        key,
        utf8.encode(recoveryKey).length,
        outPtr,
        outLen,
      );
      _check(rc);
      return _takeString(outPtr, outLen);
    } finally {
      arena.releaseAll();
    }
  }

  /// Unlocks with the main password. Throws [CbxBadPassword] or [CbxDuress].
  int unlock(String metaJson, String password) {
    final Arena arena = Arena();
    try {
      final Pointer<Uint8> meta = _str(arena, metaJson);
      final Pointer<Uint8> pass = _str(arena, password);
      final Pointer<Uint64> outHandle = arena<Uint64>();
      final int rc = _unlock(
        meta,
        utf8.encode(metaJson).length,
        pass,
        utf8.encode(password).length,
        outHandle,
      );
      _check(rc);
      return outHandle.value;
    } finally {
      arena.releaseAll();
    }
  }

  int unlockWithRecovery(String metaJson, String recoveryKey) {
    final Arena arena = Arena();
    try {
      final Pointer<Uint8> meta = _str(arena, metaJson);
      final Pointer<Uint8> key = _str(arena, recoveryKey);
      final Pointer<Uint64> outHandle = arena<Uint64>();
      final int rc = _unlockWithRecovery(
        meta,
        utf8.encode(metaJson).length,
        key,
        utf8.encode(recoveryKey).length,
        outHandle,
      );
      _check(rc);
      return outHandle.value;
    } finally {
      arena.releaseAll();
    }
  }

  void close(int handle) {
    _close(handle);
  }

  String setDuress(String metaJson, String duressPassword) {
    final Arena arena = Arena();
    try {
      final Pointer<Uint8> meta = _str(arena, metaJson);
      final Pointer<Uint8> d = _str(arena, duressPassword);
      final Pointer<Pointer<Uint8>> outPtr = arena<Pointer<Uint8>>();
      final Pointer<Size> outLen = arena<Size>();
      _check(
        _setDuress(
          meta,
          utf8.encode(metaJson).length,
          d,
          utf8.encode(duressPassword).length,
          outPtr,
          outLen,
        ),
      );
      return _takeString(outPtr, outLen);
    } finally {
      arena.releaseAll();
    }
  }

  /// 移除胁迫密码验证器：不触碰主密码/恢复槽/VMK。返回更新后的 meta JSON。
  String clearDuress(String metaJson) {
    final Arena arena = Arena();
    try {
      final Pointer<Uint8> meta = _str(arena, metaJson);
      final Pointer<Pointer<Uint8>> outPtr = arena<Pointer<Uint8>>();
      final Pointer<Size> outLen = arena<Size>();
      _check(_clearDuress(meta, utf8.encode(metaJson).length, outPtr, outLen));
      return _takeString(outPtr, outLen);
    } finally {
      arena.releaseAll();
    }
  }

  /// 设置/更新删除密码 verifier；返回更新后的 meta JSON（不打开会话）。
  String setDelete(String metaJson, String deletePassword) {
    final Arena arena = Arena();
    try {
      final Pointer<Uint8> meta = _str(arena, metaJson);
      final Pointer<Uint8> d = _str(arena, deletePassword);
      final Pointer<Pointer<Uint8>> outPtr = arena<Pointer<Uint8>>();
      final Pointer<Size> outLen = arena<Size>();
      _check(
        _setDelete(
          meta,
          utf8.encode(metaJson).length,
          d,
          utf8.encode(deletePassword).length,
          outPtr,
          outLen,
        ),
      );
      return _takeString(outPtr, outLen);
    } finally {
      arena.releaseAll();
    }
  }

  /// 移除删除密码 verifier；不清除数据、不打开会话。
  String clearDelete(String metaJson) {
    final Arena arena = Arena();
    try {
      final Pointer<Uint8> meta = _str(arena, metaJson);
      final Pointer<Pointer<Uint8>> outPtr = arena<Pointer<Uint8>>();
      final Pointer<Size> outLen = arena<Size>();
      _check(_clearDelete(meta, utf8.encode(metaJson).length, outPtr, outLen));
      return _takeString(outPtr, outLen);
    } finally {
      arena.releaseAll();
    }
  }

  String changePassword(
    int handle,
    String metaJson,
    String oldPw,
    String newPw,
  ) {
    final Arena arena = Arena();
    try {
      final Pointer<Uint8> meta = _str(arena, metaJson);
      final Pointer<Uint8> o = _str(arena, oldPw);
      final Pointer<Uint8> n = _str(arena, newPw);
      final Pointer<Pointer<Uint8>> outPtr = arena<Pointer<Uint8>>();
      final Pointer<Size> outLen = arena<Size>();
      _check(
        _changePassword(
          handle,
          meta,
          utf8.encode(metaJson).length,
          o,
          utf8.encode(oldPw).length,
          n,
          utf8.encode(newPw).length,
          outPtr,
          outLen,
        ),
      );
      return _takeString(outPtr, outLen);
    } finally {
      arena.releaseAll();
    }
  }

  Uint8List encryptBytes(int handle, String name, Uint8List plain) {
    final Arena arena = Arena();
    try {
      final Pointer<Uint8> n = _str(arena, name);
      final Pointer<Uint8> input = arena<Uint8>(
        plain.isEmpty ? 1 : plain.length,
      );
      if (plain.isNotEmpty) input.asTypedList(plain.length).setAll(0, plain);
      final Pointer<Pointer<Uint8>> outPtr = arena<Pointer<Uint8>>();
      final Pointer<Size> outLen = arena<Size>();
      _check(
        _encryptBytes(
          handle,
          n,
          utf8.encode(name).length,
          input,
          plain.length,
          outPtr,
          outLen,
        ),
      );
      return _takeBytes(outPtr, outLen);
    } finally {
      arena.releaseAll();
    }
  }

  Uint8List decryptBytes(int handle, Uint8List cipher) {
    final Arena arena = Arena();
    try {
      final Pointer<Uint8> input = arena<Uint8>(cipher.length);
      input.asTypedList(cipher.length).setAll(0, cipher);
      final Pointer<Pointer<Uint8>> outPtr = arena<Pointer<Uint8>>();
      final Pointer<Size> outLen = arena<Size>();
      _check(_decryptBytes(handle, input, cipher.length, outPtr, outLen));
      return _takeBytes(outPtr, outLen);
    } finally {
      arena.releaseAll();
    }
  }

  /// 加密索引（index.enc 内容）：CBXI 容器，密钥由会话句柄对应的 VMK 派生。
  Uint8List encryptIndex(int handle, Uint8List plain) {
    final Arena arena = Arena();
    try {
      final Pointer<Uint8> input = arena<Uint8>(
        plain.isEmpty ? 1 : plain.length,
      );
      if (plain.isNotEmpty) input.asTypedList(plain.length).setAll(0, plain);
      final Pointer<Pointer<Uint8>> outPtr = arena<Pointer<Uint8>>();
      final Pointer<Size> outLen = arena<Size>();
      _check(_indexEncrypt(handle, input, plain.length, outPtr, outLen));
      return _takeBytes(outPtr, outLen);
    } finally {
      arena.releaseAll();
    }
  }

  Uint8List decryptIndex(int handle, Uint8List cipher) {
    final Arena arena = Arena();
    try {
      final Pointer<Uint8> input = arena<Uint8>(cipher.length);
      input.asTypedList(cipher.length).setAll(0, cipher);
      final Pointer<Pointer<Uint8>> outPtr = arena<Pointer<Uint8>>();
      final Pointer<Size> outLen = arena<Size>();
      _check(_indexDecrypt(handle, input, cipher.length, outPtr, outLen));
      return _takeBytes(outPtr, outLen);
    } finally {
      arena.releaseAll();
    }
  }

  /// 启动 loopback 解密代理（127.0.0.1 随机端口 + 128-bit 路径 token）。
  /// 返回的 URL 供本机播放器使用，不含密钥；结束请调用 [loopbackStop]。
  ({int port, String token}) loopbackStart(
    int handle,
    String cboxPath, {
    String mime = '',
  }) {
    final Arena arena = Arena();
    try {
      final Pointer<Uint8> path = _str(arena, cboxPath);
      final Pointer<Uint8> m = _str(arena, mime);
      final Pointer<Uint16> outPort = arena<Uint16>();
      final Pointer<Pointer<Uint8>> outPtr = arena<Pointer<Uint8>>();
      final Pointer<Size> outLen = arena<Size>();
      _check(
        _loopbackStart(
          handle,
          path,
          utf8.encode(cboxPath).length,
          m,
          utf8.encode(mime).length,
          outPort,
          outPtr,
          outLen,
        ),
      );
      return (port: outPort.value, token: _takeString(outPtr, outLen));
    } finally {
      arena.releaseAll();
    }
  }

  void loopbackStop(int port) {
    _loopbackStop(port);
  }

  // ------------------------- 大文件流式加解密（内存 O(块)） -------------------------

  /// 流式加密开始：在 [outPath] 写出 CBOX 头部，返回流句柄。
  /// 后续 [streamUpdate] 推入明文、[streamFinish] 收尾；中途放弃 [streamClose]
  /// （删除半成品）。密钥沿用会话句柄派生，仅存流状态。
  int streamEncryptBegin(
    int handle,
    String outPath,
    String name, {
    String mime = 'application/octet-stream',
  }) {
    final Arena arena = Arena();
    try {
      final Pointer<Uint8> p = _str(arena, outPath);
      final Pointer<Uint8> n = _str(arena, name);
      final Pointer<Uint8> m = _str(arena, mime);
      final Pointer<Uint64> outStream = arena<Uint64>();
      _check(
        _streamBeginEncrypt(
          handle,
          p,
          utf8.encode(outPath).length,
          n,
          utf8.encode(name).length,
          m,
          utf8.encode(mime).length,
          outStream,
        ),
      );
      return outStream.value;
    } finally {
      arena.releaseAll();
    }
  }

  /// 推入一段明文（任意大小；内部按 1 MiB 段加密写盘）。
  void streamUpdate(int stream, Uint8List chunk) {
    final Arena arena = Arena();
    try {
      final Pointer<Uint8> input = arena<Uint8>(
        chunk.isEmpty ? 1 : chunk.length,
      );
      if (chunk.isNotEmpty) input.asTypedList(chunk.length).setAll(0, chunk);
      _check(_streamUpdate(stream, input, chunk.length));
    } finally {
      arena.releaseAll();
    }
  }

  /// 加密流收尾：写入尾部清单并释放流。
  void streamFinish(int stream) {
    _check(_streamFinish(stream));
  }

  /// 流式解密开始：返回流句柄与明文总长（进度用）。
  ({int stream, int size}) streamDecryptBegin(int handle, String cboxPath) {
    final Arena arena = Arena();
    try {
      final Pointer<Uint8> p = _str(arena, cboxPath);
      final Pointer<Uint64> outStream = arena<Uint64>();
      final Pointer<Uint64> outSize = arena<Uint64>();
      _check(
        _streamBeginDecrypt(
          handle,
          p,
          utf8.encode(cboxPath).length,
          outStream,
          outSize,
        ),
      );
      return (stream: outStream.value, size: outSize.value);
    } finally {
      arena.releaseAll();
    }
  }

  /// 读取解密明文；空列表 = EOF（此时明文 SHA-256 校验已通过）。
  Uint8List streamDecryptRead(int stream, int maxBytes) {
    final Arena arena = Arena();
    try {
      final Pointer<Uint8> out = arena<Uint8>(maxBytes);
      final Pointer<Size> outN = arena<Size>();
      _check(_streamRead(stream, out, maxBytes, outN));
      final int n = outN.value;
      return Uint8List.fromList(out.asTypedList(n));
    } finally {
      arena.releaseAll();
    }
  }

  /// 释放流（幂等）：未收尾的加密流删除半成品文件。
  void streamClose(int stream) {
    _streamClose(stream);
  }

  // ------------------------- vault v2（主密钥硬件绑定，Step 4） -------------------------
  //
  // H 为 32 字节原始二进制：复制到 calloc 的 native 缓冲，调用后（无论成败）先
  // 清零再 free；Rust 侧再复制到本地 [u8;32] 并 wipe。Dart 调用方自己的 Uint8List
  // 由控制器/fake 在 finally 清零。`hw_slot_json` 为 `HardwareSlot` 的 UTF-8 JSON。

  Pointer<Uint8> _allocHw(Uint8List hw) {
    final Pointer<Uint8> p = calloc<Uint8>(hw.isEmpty ? 1 : hw.length);
    if (hw.isNotEmpty) p.asTypedList(hw.length).setAll(0, hw);
    return p;
  }

  /// 清零 native 副本后释放；`len` 是调用方传入的 H 长度。
  void _wipeFreeHw(Pointer<Uint8>? p, int len) {
    if (p == null) return;
    if (len > 0) p.asTypedList(len).fillRange(0, len, 0);
    calloc.free(p);
  }

  /// `cbx_vault_id_generate`：Rust CSPRNG 生成 `v2-` + 16 位小写 hex。
  String generateVaultId() {
    final Arena arena = Arena();
    try {
      final Pointer<Pointer<Uint8>> outPtr = arena<Pointer<Uint8>>();
      final Pointer<Size> outLen = arena<Size>();
      _check(_vaultIdGenerate(outPtr, outLen));
      return _takeString(outPtr, outLen);
    } finally {
      arena.releaseAll();
    }
  }

  /// `cbx_meta_precheck_password`：纯密码快捷判定（delete→duress；宽松解析，无 H）。
  /// 未命中返回；命中 delete 抛 [CbxDelete]，命中 duress 抛 [CbxDuress]，结构错误抛 [CbxException]。
  void precheckPassword(String metaJson, String password) {
    final Arena arena = Arena();
    try {
      final Pointer<Uint8> meta = _str(arena, metaJson);
      final Pointer<Uint8> pass = _str(arena, password);
      _check(
        _precheckPassword(
          meta,
          utf8.encode(metaJson).length,
          pass,
          utf8.encode(password).length,
        ),
      );
    } finally {
      arena.releaseAll();
    }
  }

  /// `cbx_create_vault_v2`：新建 v2 保险箱（v2 密码槽 + hardware_slot，不含恢复槽）。
  ({String metaJson, int handle}) createVaultV2(
    String password,
    String vaultId,
    Uint8List hwSecret,
    String hardwareSlotJson, {
    int mKib = 262144,
    int t = 4,
    int p = 2,
  }) {
    final Arena arena = Arena();
    Pointer<Uint8>? hw;
    try {
      final Pointer<Uint8> pass = _str(arena, password);
      final Pointer<Uint8> id = _str(arena, vaultId);
      final Pointer<Uint8> slot = _str(arena, hardwareSlotJson);
      hw = _allocHw(hwSecret);
      final Pointer<Pointer<Uint8>> outPtr = arena<Pointer<Uint8>>();
      final Pointer<Size> outLen = arena<Size>();
      final Pointer<Uint64> outHandle = arena<Uint64>();
      final int rc = _createVaultV2(
        pass,
        utf8.encode(password).length,
        mKib,
        t,
        p,
        id,
        utf8.encode(vaultId).length,
        hw,
        hwSecret.length,
        slot,
        utf8.encode(hardwareSlotJson).length,
        outPtr,
        outLen,
        outHandle,
      );
      _check(rc);
      final String meta = _takeString(outPtr, outLen);
      return (metaJson: meta, handle: outHandle.value);
    } finally {
      _wipeFreeHw(hw, hwSecret.length);
      arena.releaseAll();
    }
  }

  /// `cbx_unlock_v2`：只校验 v2 密码槽（不做 duress/delete 判定；调用方必须先 precheck）。
  int unlockV2(String metaJson, String password, Uint8List hwSecret) {
    final Arena arena = Arena();
    Pointer<Uint8>? hw;
    try {
      final Pointer<Uint8> meta = _str(arena, metaJson);
      final Pointer<Uint8> pass = _str(arena, password);
      hw = _allocHw(hwSecret);
      final Pointer<Uint64> outHandle = arena<Uint64>();
      final int rc = _unlockV2(
        meta,
        utf8.encode(metaJson).length,
        pass,
        utf8.encode(password).length,
        hw,
        hwSecret.length,
        outHandle,
      );
      _check(rc);
      return outHandle.value;
    } finally {
      _wipeFreeHw(hw, hwSecret.length);
      arena.releaseAll();
    }
  }

  /// `cbx_meta_enable_hardware`：v1 → v2 迁移（同一会话 VMK；保留恢复/胁迫/删除槽）。
  String enableHardware(
    int handle,
    String metaJson,
    String password,
    Uint8List hwSecret,
    String hardwareSlotJson,
    String newVaultId,
  ) {
    final Arena arena = Arena();
    Pointer<Uint8>? hw;
    try {
      final Pointer<Uint8> meta = _str(arena, metaJson);
      final Pointer<Uint8> pass = _str(arena, password);
      final Pointer<Uint8> id = _str(arena, newVaultId);
      final Pointer<Uint8> slot = _str(arena, hardwareSlotJson);
      hw = _allocHw(hwSecret);
      final Pointer<Pointer<Uint8>> outPtr = arena<Pointer<Uint8>>();
      final Pointer<Size> outLen = arena<Size>();
      final int rc = _enableHardware(
        handle,
        meta,
        utf8.encode(metaJson).length,
        pass,
        utf8.encode(password).length,
        id,
        utf8.encode(newVaultId).length,
        hw,
        hwSecret.length,
        slot,
        utf8.encode(hardwareSlotJson).length,
        outPtr,
        outLen,
      );
      _check(rc);
      return _takeString(outPtr, outLen);
    } finally {
      _wipeFreeHw(hw, hwSecret.length);
      arena.releaseAll();
    }
  }

  /// `cbx_meta_change_password_v2`：H/hardware_slot/vault_id/恢复槽不变，只重写密码槽。
  String changePasswordV2(
    int handle,
    String metaJson,
    Uint8List hwSecret,
    String oldPw,
    String newPw,
  ) {
    final Arena arena = Arena();
    Pointer<Uint8>? hw;
    try {
      final Pointer<Uint8> meta = _str(arena, metaJson);
      final Pointer<Uint8> o = _str(arena, oldPw);
      final Pointer<Uint8> n = _str(arena, newPw);
      hw = _allocHw(hwSecret);
      final Pointer<Pointer<Uint8>> outPtr = arena<Pointer<Uint8>>();
      final Pointer<Size> outLen = arena<Size>();
      final int rc = _changePasswordV2(
        handle,
        meta,
        utf8.encode(metaJson).length,
        hw,
        hwSecret.length,
        o,
        utf8.encode(oldPw).length,
        n,
        utf8.encode(newPw).length,
        outPtr,
        outLen,
      );
      _check(rc);
      return _takeString(outPtr, outLen);
    } finally {
      _wipeFreeHw(hw, hwSecret.length);
      arena.releaseAll();
    }
  }

  /// `cbx_meta_reset_password`：恢复会话中重置主密码（v2 重建硬件绑定）。
  ///
  /// 三个可选参数（[hwSecret] / [hardwareSlotJson] / [newVaultId]）必须**同时提供**
  /// 或**同时省略**；仅纯 v1 允许全部省略（原地 v1 重置，可用性降级）。
  String resetPassword(
    int handle,
    String metaJson,
    String newPw, {
    Uint8List? hwSecret,
    String? hardwareSlotJson,
    String? newVaultId,
  }) {
    final bool anyHw =
        hwSecret != null || hardwareSlotJson != null || newVaultId != null;
    final bool allHw =
        hwSecret != null && hardwareSlotJson != null && newVaultId != null;
    if (anyHw && !allHw) {
      throw ArgumentError(
        'resetPassword: hwSecret、hardwareSlotJson、newVaultId 必须同时提供或同时省略',
      );
    }
    final Arena arena = Arena();
    Pointer<Uint8>? hw;
    final int hwLen = hwSecret?.length ?? 0;
    try {
      final Pointer<Uint8> meta = _str(arena, metaJson);
      final Pointer<Uint8> n = _str(arena, newPw);
      Pointer<Uint8> slot = nullptr;
      Pointer<Uint8> id = nullptr;
      int slotLen = 0;
      int idLen = 0;
      if (allHw) {
        hw = _allocHw(hwSecret);
        slot = _str(arena, hardwareSlotJson);
        id = _str(arena, newVaultId);
        slotLen = utf8.encode(hardwareSlotJson).length;
        idLen = utf8.encode(newVaultId).length;
      }
      final Pointer<Pointer<Uint8>> outPtr = arena<Pointer<Uint8>>();
      final Pointer<Size> outLen = arena<Size>();
      final int rc = _resetPassword(
        handle,
        meta,
        utf8.encode(metaJson).length,
        n,
        utf8.encode(newPw).length,
        hw ?? nullptr,
        hw == null ? 0 : hwLen,
        slot,
        slotLen,
        id,
        idLen,
        outPtr,
        outLen,
      );
      _check(rc);
      return _takeString(outPtr, outLen);
    } finally {
      _wipeFreeHw(hw, hwLen);
      arena.releaseAll();
    }
  }

  /// `cbx_meta_set_duress_v2`：v2 设置胁迫密码（需真实 H 检查不与主密码冲突）。
  String setDuressV2(
    String metaJson,
    Uint8List hwSecret,
    String duressPassword,
  ) {
    final Arena arena = Arena();
    Pointer<Uint8>? hw;
    try {
      final Pointer<Uint8> meta = _str(arena, metaJson);
      final Pointer<Uint8> d = _str(arena, duressPassword);
      hw = _allocHw(hwSecret);
      final Pointer<Pointer<Uint8>> outPtr = arena<Pointer<Uint8>>();
      final Pointer<Size> outLen = arena<Size>();
      final int rc = _setDuressV2(
        meta,
        utf8.encode(metaJson).length,
        hw,
        hwSecret.length,
        d,
        utf8.encode(duressPassword).length,
        outPtr,
        outLen,
      );
      _check(rc);
      return _takeString(outPtr, outLen);
    } finally {
      _wipeFreeHw(hw, hwSecret.length);
      arena.releaseAll();
    }
  }

  /// `cbx_meta_set_delete_v2`：v2 设置删除密码（需真实 H 检查不与主密码冲突）。
  String setDeleteV2(
    String metaJson,
    Uint8List hwSecret,
    String deletePassword,
  ) {
    final Arena arena = Arena();
    Pointer<Uint8>? hw;
    try {
      final Pointer<Uint8> meta = _str(arena, metaJson);
      final Pointer<Uint8> d = _str(arena, deletePassword);
      hw = _allocHw(hwSecret);
      final Pointer<Pointer<Uint8>> outPtr = arena<Pointer<Uint8>>();
      final Pointer<Size> outLen = arena<Size>();
      final int rc = _setDeleteV2(
        meta,
        utf8.encode(metaJson).length,
        hw,
        hwSecret.length,
        d,
        utf8.encode(deletePassword).length,
        outPtr,
        outLen,
      );
      _check(rc);
      return _takeString(outPtr, outLen);
    } finally {
      _wipeFreeHw(hw, hwSecret.length);
      arena.releaseAll();
    }
  }

  /// `cbx_meta_export_unbound`：导出「硬件解绑」备份 meta（CBBX 内嵌用）。
  ///
  /// 用会话 VMK + 主密码 [password] 重新生成**无 H 的 v1 兼容密码槽**，输出纯 v1
  /// 形态 meta（无 hardware_slot / schema=1 / v1 vault_id）：备份文件只由主密码
  /// 保护，换机、清除数据或 Keystore 别名丢失后主密码可直接恢复。
  ///
  /// [hwSecret] 仅当 [metaJson] 是硬件绑定（v2）meta 时需要：用于验证 [password]
  /// 确为主密码；缺失抛 [CbxHardwareRequired]，密码/H 错抛 [CbxBadPassword]，
  /// 句柄与 meta 不同库抛 [CbxException]（6）。恢复/胁迫/删除槽与 KDF 参数保留；
  /// 恢复到设备后由既有 v1→v2 迁移自动重建硬件绑定。
  String exportUnboundMeta(
    int handle,
    String metaJson,
    String password, {
    Uint8List? hwSecret,
  }) {
    final Arena arena = Arena();
    Pointer<Uint8>? hw;
    final int hwLen = hwSecret?.length ?? 0;
    try {
      final Pointer<Uint8> meta = _str(arena, metaJson);
      final Pointer<Uint8> pass = _str(arena, password);
      if (hwSecret != null) {
        hw = _allocHw(hwSecret);
      }
      final Pointer<Pointer<Uint8>> outPtr = arena<Pointer<Uint8>>();
      final Pointer<Size> outLen = arena<Size>();
      final int rc = _exportUnbound(
        handle,
        meta,
        utf8.encode(metaJson).length,
        pass,
        utf8.encode(password).length,
        hw ?? nullptr,
        hw == null ? 0 : hwLen,
        outPtr,
        outLen,
      );
      _check(rc);
      return _takeString(outPtr, outLen);
    } finally {
      _wipeFreeHw(hw, hwLen);
      arena.releaseAll();
    }
  }

  // ------------------------- worker isolate 异步变体（重 KDF） -------------------------
  //
  // 以下操作包含 Argon2id（解锁/预检/建库/改密/重置/设置 duress/delete/恢复密钥槽/
  // 导出解绑 meta 等），单次可能数百毫秒到数秒，同步 FFI 会阻塞 UI isolate（卡顿/ANR）。
  // `*Async` 变体在 `Isolate.run` 启动的短命 worker isolate 中重新打开同一动态库并调用
  // 原同步实现：每个 isolate 各自 lookup 符号；session handle 是进程内 Rust 全局表的
  // 整数 id，可跨 isolate 使用。异常（含 CbxDelete/CbxDuress/CbxHardwareMismatch 等）
  // 原样传回调用 isolate。原同步方法保留供测试/兼容与 worker 内部复用。
  //
  // 注意：worker 闭包只能捕获可发送值（String / Uint8List / int / bool），
  // 不能捕获 `this`（含 NativeFunction 指针），所以先取本地 `lib` 再 `Isolate.run`。

  Future<({String metaJson, int handle})> createVaultAsync(
    String password, {
    int mKib = 262144,
    int t = 4,
    int p = 2,
  }) {
    final String lib = _libraryPath;
    return Isolate.run(() => _wCreateVault(lib, password, mKib, t, p));
  }

  Future<String> addRecoverySlotAsync(
    int handle,
    String metaJson,
    String recoveryKey,
  ) {
    final String lib = _libraryPath;
    return Isolate.run(
      () => _wAddRecoverySlot(lib, handle, metaJson, recoveryKey),
    );
  }

  Future<int> unlockAsync(String metaJson, String password) {
    final String lib = _libraryPath;
    return Isolate.run(() => _wUnlock(lib, metaJson, password));
  }

  Future<int> unlockWithRecoveryAsync(String metaJson, String recoveryKey) {
    final String lib = _libraryPath;
    return Isolate.run(() => _wUnlockWithRecovery(lib, metaJson, recoveryKey));
  }

  Future<String> setDuressAsync(String metaJson, String duressPassword) {
    final String lib = _libraryPath;
    return Isolate.run(() => _wSetDuress(lib, metaJson, duressPassword));
  }

  Future<String> setDeleteAsync(String metaJson, String deletePassword) {
    final String lib = _libraryPath;
    return Isolate.run(() => _wSetDelete(lib, metaJson, deletePassword));
  }

  Future<String> changePasswordAsync(
    int handle,
    String metaJson,
    String oldPw,
    String newPw,
  ) {
    final String lib = _libraryPath;
    return Isolate.run(
      () => _wChangePassword(lib, handle, metaJson, oldPw, newPw),
    );
  }

  Future<void> precheckPasswordAsync(String metaJson, String password) {
    final String lib = _libraryPath;
    return Isolate.run(() => _wPrecheckPassword(lib, metaJson, password));
  }

  Future<({String metaJson, int handle})> createVaultV2Async(
    String password,
    String vaultId,
    Uint8List hwSecret,
    String hardwareSlotJson, {
    int mKib = 262144,
    int t = 4,
    int p = 2,
  }) {
    final String lib = _libraryPath;
    return Isolate.run(
      () => _wCreateVaultV2(
        lib,
        password,
        vaultId,
        hwSecret,
        hardwareSlotJson,
        mKib,
        t,
        p,
      ),
    );
  }

  Future<int> unlockV2Async(
    String metaJson,
    String password,
    Uint8List hwSecret,
  ) {
    final String lib = _libraryPath;
    return Isolate.run(
      () => _wUnlockV2(lib, metaJson, password, hwSecret),
    );
  }

  Future<String> enableHardwareAsync(
    int handle,
    String metaJson,
    String password,
    Uint8List hwSecret,
    String hardwareSlotJson,
    String newVaultId,
  ) {
    final String lib = _libraryPath;
    return Isolate.run(
      () => _wEnableHardware(
        lib,
        handle,
        metaJson,
        password,
        hwSecret,
        hardwareSlotJson,
        newVaultId,
      ),
    );
  }

  Future<String> changePasswordV2Async(
    int handle,
    String metaJson,
    Uint8List hwSecret,
    String oldPw,
    String newPw,
  ) {
    final String lib = _libraryPath;
    return Isolate.run(
      () => _wChangePasswordV2(lib, handle, metaJson, hwSecret, oldPw, newPw),
    );
  }

  Future<String> resetPasswordAsync(
    int handle,
    String metaJson,
    String newPw, {
    Uint8List? hwSecret,
    String? hardwareSlotJson,
    String? newVaultId,
  }) {
    final bool anyHw =
        hwSecret != null || hardwareSlotJson != null || newVaultId != null;
    final bool allHw =
        hwSecret != null && hardwareSlotJson != null && newVaultId != null;
    if (anyHw && !allHw) {
      return Future<String>.error(
        ArgumentError(
          'resetPassword: hwSecret、hardwareSlotJson、newVaultId 必须同时提供或同时省略',
        ),
      );
    }
    final String lib = _libraryPath;
    return Isolate.run(
      () => _wResetPassword(
        lib,
        handle,
        metaJson,
        newPw,
        hwSecret,
        hardwareSlotJson,
        newVaultId,
      ),
    );
  }

  Future<String> setDuressV2Async(
    String metaJson,
    Uint8List hwSecret,
    String duressPassword,
  ) {
    final String lib = _libraryPath;
    return Isolate.run(
      () => _wSetDuressV2(lib, metaJson, hwSecret, duressPassword),
    );
  }

  Future<String> setDeleteV2Async(
    String metaJson,
    Uint8List hwSecret,
    String deletePassword,
  ) {
    final String lib = _libraryPath;
    return Isolate.run(
      () => _wSetDeleteV2(lib, metaJson, hwSecret, deletePassword),
    );
  }

  Future<String> exportUnboundMetaAsync(
    int handle,
    String metaJson,
    String password, {
    Uint8List? hwSecret,
  }) {
    final String lib = _libraryPath;
    return Isolate.run(
      () => _wExportUnboundMeta(lib, handle, metaJson, password, hwSecret),
    );
  }
}

// ---- worker isolate 顶层入口：每个 isolate 重新打开动态库并取符号 ----

CbxCore _wCore(String libraryPath) => CbxCore.instance(libraryPath: libraryPath);

({String metaJson, int handle}) _wCreateVault(
  String lib,
  String password,
  int mKib,
  int t,
  int p,
) => _wCore(lib).createVault(password, mKib: mKib, t: t, p: p);

String _wAddRecoverySlot(
  String lib,
  int handle,
  String metaJson,
  String recoveryKey,
) => _wCore(lib).addRecoverySlot(handle, metaJson, recoveryKey);

int _wUnlock(String lib, String metaJson, String password) =>
    _wCore(lib).unlock(metaJson, password);

int _wUnlockWithRecovery(String lib, String metaJson, String recoveryKey) =>
    _wCore(lib).unlockWithRecovery(metaJson, recoveryKey);

String _wSetDuress(String lib, String metaJson, String duressPassword) =>
    _wCore(lib).setDuress(metaJson, duressPassword);

String _wSetDelete(String lib, String metaJson, String deletePassword) =>
    _wCore(lib).setDelete(metaJson, deletePassword);

String _wChangePassword(
  String lib,
  int handle,
  String metaJson,
  String oldPw,
  String newPw,
) => _wCore(lib).changePassword(handle, metaJson, oldPw, newPw);

void _wPrecheckPassword(String lib, String metaJson, String password) =>
    _wCore(lib).precheckPassword(metaJson, password);

({String metaJson, int handle}) _wCreateVaultV2(
  String lib,
  String password,
  String vaultId,
  Uint8List hwSecret,
  String hardwareSlotJson,
  int mKib,
  int t,
  int p,
) => _wCore(lib).createVaultV2(
  password,
  vaultId,
  hwSecret,
  hardwareSlotJson,
  mKib: mKib,
  t: t,
  p: p,
);

int _wUnlockV2(
  String lib,
  String metaJson,
  String password,
  Uint8List hwSecret,
) => _wCore(lib).unlockV2(metaJson, password, hwSecret);

String _wEnableHardware(
  String lib,
  int handle,
  String metaJson,
  String password,
  Uint8List hwSecret,
  String hardwareSlotJson,
  String newVaultId,
) => _wCore(lib).enableHardware(
  handle,
  metaJson,
  password,
  hwSecret,
  hardwareSlotJson,
  newVaultId,
);

String _wChangePasswordV2(
  String lib,
  int handle,
  String metaJson,
  Uint8List hwSecret,
  String oldPw,
  String newPw,
) => _wCore(lib).changePasswordV2(
  handle,
  metaJson,
  hwSecret,
  oldPw,
  newPw,
);

String _wResetPassword(
  String lib,
  int handle,
  String metaJson,
  String newPw,
  Uint8List? hwSecret,
  String? hardwareSlotJson,
  String? newVaultId,
) => _wCore(lib).resetPassword(
  handle,
  metaJson,
  newPw,
  hwSecret: hwSecret,
  hardwareSlotJson: hardwareSlotJson,
  newVaultId: newVaultId,
);

String _wSetDuressV2(
  String lib,
  String metaJson,
  Uint8List hwSecret,
  String duressPassword,
) => _wCore(lib).setDuressV2(metaJson, hwSecret, duressPassword);

String _wSetDeleteV2(
  String lib,
  String metaJson,
  Uint8List hwSecret,
  String deletePassword,
) => _wCore(lib).setDeleteV2(metaJson, hwSecret, deletePassword);

String _wExportUnboundMeta(
  String lib,
  int handle,
  String metaJson,
  String password,
  Uint8List? hwSecret,
) => _wCore(lib).exportUnboundMeta(
  handle,
  metaJson,
  password,
  hwSecret: hwSecret,
);
