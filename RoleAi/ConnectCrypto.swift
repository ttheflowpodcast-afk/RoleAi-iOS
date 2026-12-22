import Foundation
import CryptoKit
import Security

enum ConnectCrypto {
    static func freshSalt() throws -> Data {
        var bytes = Data(count: 16)
        let status = bytes.withUnsafeMutableBytes { buffer -> OSStatus in
            guard let address = buffer.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault, buffer.count, address)
        }
        guard status == errSecSuccess else {
            throw Issue("تعذّر إنشاء جلسة آمنة · Secure random generation failed")
        }
        return bytes
    }

    static func sessionKey(secret: Data, challenge: Data, senderSalt: Data) throws -> SymmetricKey {
        guard secret.count == 16, challenge.count == 16, senderSalt.count == 16 else {
            throw Issue("رمز اقتران أو جلسة غير صالح · Invalid pairing or session challenge")
        }
        let auth = HMAC<SHA256>.authenticationCode(for: challenge + senderSalt, using: SymmetricKey(data: secret))
        return SymmetricKey(data: Data(auth))
    }

    static func verifyReceiver(_ proof: Data, key: SymmetricKey) -> Bool {
        guard proof.count == 32 else { return false }
        return HMAC<SHA256>.isValidAuthenticationCode(
            proof, authenticating: Data("RoleAiConnect/receiver/v1".utf8), using: key)
    }

    static func seal(_ plaintext: Data, sequence: UInt64, key: SymmetricKey) throws -> Data {
        guard plaintext.count == ConnectPCM.frameBytes else {
            throw Issue("إطار صوتي غير صالح · Invalid PCM frame")
        }
        var nonce = Data(repeating: 0, count: 4)
        for shift in stride(from: 56, through: 0, by: -8) {
            nonce.append(UInt8(truncatingIfNeeded: sequence >> shift))
        }
        let sealed = try AES.GCM.seal(plaintext, using: key, nonce: AES.GCM.Nonce(data: nonce))
        return sealed.ciphertext + sealed.tag
    }
}
