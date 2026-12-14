import Foundation
import Security

/// ADB auth signing key. Only used if the device's adbd has ro.adb.secure=1
/// (doorbells usually don't). adbd verifies with RSA_verify(NID_sha1, token),
/// so we sign the raw 20-byte token as a PKCS#1 v1.5 / SHA1 digest.
/// NOTE: sending our *public* key (AUTH type 3) to a brand-new secure device
/// needs an on-device accept, which a headless doorbell can't do — so secure
/// devices require pre-seeding the key into /data/misc/adb/adb_keys by hand.
final class ADBAuthKey: @unchecked Sendable {
    static let shared = ADBAuthKey()
    private let key: SecKey

    private init() {
        let attrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: 2048,
        ]
        var err: Unmanaged<CFError>?
        guard let k = SecKeyCreateRandomKey(attrs as CFDictionary, &err) else {
            fatalError("RSA keygen failed: \(err!.takeRetainedValue())")
        }
        key = k
    }

    func sign(token: Data) throws -> Data {
        var err: Unmanaged<CFError>?
        guard let sig = SecKeyCreateSignature(key, .rsaSignatureDigestPKCS1v15SHA1,
                                              token as CFData, &err) as Data? else {
            throw err!.takeRetainedValue() as Error
        }
        return sig
    }
}
