import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:path_provider/path_provider.dart';
import 'package:pointycastle/export.dart';

// MARK: - 100% 纯 Dart 跨平台加密引擎（同时兼容 Android / iOS / HarmonyOS，零原生 C 库锁死）
class CampusCrypto {
  static SecureRandom _secureRandom() {
    final fortuna = FortunaRandom();
    final rng = Random.secure();
    final seed = Uint8List.fromList(List<int>.generate(32, (_) => rng.nextInt(256)));
    fortuna.seed(KeyParameter(seed));
    return fortuna;
  }

  /// 安财 Sangfor EasyConnect WebVPN 登录密码加密：RSA PKCS#1 v1.5 -> 小写 Hex
  static String rsaEncryptPkcs1Hex({
    required String plaintext,
    required String modulusHex,
    required String exponentDecStr,
  }) {
    final modulus = BigInt.parse(modulusHex.trim(), radix: 16);
    final exponent = BigInt.parse(exponentDecStr.trim());
    final pubKey = RSAPublicKey(modulus, exponent);

    final cipher = PKCS1Encoding(RSAEngine())
      ..init(
        true,
        ParametersWithRandom(
          PublicKeyParameter<RSAPublicKey>(pubKey),
          _secureRandom(),
        ),
      );

    final input = Uint8List.fromList(utf8.encode(plaintext));
    final encrypted = cipher.process(input);
    final sb = StringBuffer();
    for (final b in encrypted) {
      sb.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return sb.toString();
  }

  /// 安财统一身份认证 UAAP CAS 登录密码加密：3DES-ECB + PKCS7Padding -> Base64
  static String des3EcbEncryptBase64({
    required String plaintext,
    required String keyStr,
  }) {
    final rawKey = utf8.encode(keyStr);
    final k8 = Uint8List(8);
    for (int i = 0; i < 8 && i < rawKey.length; i++) {
      k8[i] = rawKey[i];
    }
    final tripleKey = Uint8List(24);
    for (int i = 0; i < 8; i++) {
      tripleKey[i] = k8[i];
      tripleKey[i + 8] = k8[i];
      tripleKey[i + 16] = k8[i];
    }

    final paddedCipher = PaddedBlockCipherImpl(
      PKCS7Padding(),
      ECBBlockCipher(DESedeEngine()),
    )..init(
        true,
        PaddedBlockCipherParameters(KeyParameter(tripleKey), null),
      );

    final input = Uint8List.fromList(utf8.encode(plaintext));
    final out = paddedCipher.process(input);
    return base64Encode(out);
  }

  /// 超星学习通 passport2 fanyalogin 参数加密：AES-128-CBC (key=iv=u2oh6Vu^HWe4_AES) + PKCS7 -> Base64
  static String chaoxingAesEncryptBase64(String plaintext) {
    final keyIv = Uint8List.fromList(utf8.encode('u2oh6Vu^HWe4_AES'));
    return aesCbcEncryptBase64(plaintext: plaintext, keyBytes: keyIv, ivBytes: keyIv);
  }

  static String aesCbcEncryptBase64({
    required String plaintext,
    required Uint8List keyBytes,
    required Uint8List ivBytes,
  }) {
    final cipher = PaddedBlockCipherImpl(
      PKCS7Padding(),
      CBCBlockCipher(AESEngine()),
    )..init(
        true,
        PaddedBlockCipherParameters(
          ParametersWithIV<KeyParameter>(KeyParameter(keyBytes), ivBytes),
          null,
        ),
      );
    final out = cipher.process(Uint8List.fromList(utf8.encode(plaintext)));
    return base64Encode(out);
  }

  static String aesCbcDecryptBase64({
    required String cipherBase64,
    required Uint8List keyBytes,
    required Uint8List ivBytes,
  }) {
    final cipher = PaddedBlockCipherImpl(
      PKCS7Padding(),
      CBCBlockCipher(AESEngine()),
    )..init(
        false,
        PaddedBlockCipherParameters(
          ParametersWithIV<KeyParameter>(KeyParameter(keyBytes), ivBytes),
          null,
        ),
      );
    final out = cipher.process(base64Decode(cipherBase64));
    return utf8.decode(out);
  }
}

// MARK: - 本地密钥保险箱（AES-256 独立主密钥加密保存大模型 API Key 与教务/学习通密码，防明文泄漏）
class SecretVault {
  static final SecretVault instance = SecretVault._();
  SecretVault._();

  Uint8List? _masterKey;
  Map<String, String> _encryptedMap = {};
  File? _vaultFile;

  Future<void> init() async {
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    final keyFile = File('${dir.path}/cc_master.key');
    _vaultFile = File('${dir.path}/cc_vault.enc.json');

    if (await keyFile.exists()) {
      final b64 = (await keyFile.readAsString()).trim();
      final decoded = base64Decode(b64);
      if (decoded.length == 32) {
        _masterKey = Uint8List.fromList(decoded);
      }
    }
    if (_masterKey == null) {
      final rng = Random.secure();
      _masterKey = Uint8List.fromList(List<int>.generate(32, (_) => rng.nextInt(256)));
      await keyFile.writeAsString(base64Encode(_masterKey!), flush: true);
    }

    if (await _vaultFile!.exists()) {
      try {
        final raw = await _vaultFile!.readAsString();
        final map = jsonDecode(raw) as Map<String, dynamic>;
        _encryptedMap = map.map((k, v) => MapEntry(k, v.toString()));
      } catch (_) {
        _encryptedMap = {};
      }
    }
  }

  Future<void> writeSecret(String slotKey, String plainValue) async {
    if (_masterKey == null) await init();
    final trimmed = plainValue.trim();
    if (trimmed.isEmpty) {
      await deleteSecret(slotKey);
      return;
    }
    final rng = Random.secure();
    final iv = Uint8List.fromList(List<int>.generate(16, (_) => rng.nextInt(256)));
    final enc = CampusCrypto.aesCbcEncryptBase64(
      plaintext: trimmed,
      keyBytes: _masterKey!,
      ivBytes: iv,
    );
    _encryptedMap[slotKey] = '${base64Encode(iv)}:$enc';
    await _persist();
  }

  String? readSecret(String slotKey) {
    if (_masterKey == null) return null;
    final entry = _encryptedMap[slotKey];
    if (entry == null || !entry.contains(':')) return null;
    final idx = entry.indexOf(':');
    try {
      final iv = base64Decode(entry.substring(0, idx));
      final cipherB64 = entry.substring(idx + 1);
      return CampusCrypto.aesCbcDecryptBase64(
        cipherBase64: cipherB64,
        keyBytes: _masterKey!,
        ivBytes: Uint8List.fromList(iv),
      );
    } catch (_) {
      return null;
    }
  }

  bool hasSecret(String slotKey) {
    final s = readSecret(slotKey);
    return s != null && s.isNotEmpty;
  }

  Future<void> deleteSecret(String slotKey) async {
    _encryptedMap.remove(slotKey);
    await _persist();
  }

  Future<void> _persist() async {
    if (_vaultFile == null) return;
    await _vaultFile!.writeAsString(jsonEncode(_encryptedMap), flush: true);
  }
}
