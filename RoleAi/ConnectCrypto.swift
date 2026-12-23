import Foundation
import CryptoKit
import Security

enum ConnectCrypto {
    static let prefix = "RoleAiConnect/v2/"
    // Immutable ephemeral values cross callbacks, all key operations stay on the sender queue.
    struct Exchange: @unchecked Sendable {
        let privateKey: P256.KeyAgreement.PrivateKey
        let reveal: Data
        let commitment: Data

        init(privateKey: P256.KeyAgreement.PrivateKey, random: Data) throws {
            guard random.count == 16 else { throw Issue("Invalid session randomness") }
            self.privateKey = privateKey
            self.reveal = privateKey.publicKey.x963Representation + random
            self.commitment = ConnectCrypto.commitment(reveal,role:"sender")
        }
        init() throws {
            try self.init(privateKey:P256.KeyAgreement.PrivateKey(), random:ConnectCrypto.freshSalt())
        }
    }
    struct Keys: @unchecked Sendable {
        let master: SymmetricKey
        let audio: SymmetricKey
        let code: String
    }

    static func freshSalt() throws -> Data {
        var bytes = Data(count:16)
        let status = bytes.withUnsafeMutableBytes { buffer -> OSStatus in
            guard let address = buffer.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault,buffer.count,address)
        }
        guard status == errSecSuccess else { throw Issue("Secure random generation failed") }
        return bytes
    }

    static func commitment(_ reveal:Data,role:String) -> Data {
        Data(SHA256.hash(data: Data((prefix+role+"-commit").utf8)+reveal))
    }

    static func derive(_ sender:Exchange,receiverCommit:Data,receiverReveal:Data) throws -> Keys {
        guard receiverCommit.count == 32, receiverReveal.count == 81,
              receiverReveal.first == 4,
              commitment(receiverReveal,role:"receiver") == receiverCommit
        else { throw Issue("فشل توثيق الاقتران · Invalid receiver commitment") }
        let publicKey = try P256.KeyAgreement.PublicKey(x963Representation:receiverReveal.prefix(65))
        let shared = try sender.privateKey.sharedSecretFromKeyAgreement(with:publicKey)
        var transcript = Data((prefix+"transcript").utf8)
        transcript.append(receiverCommit)
        transcript.append(sender.commitment)
        transcript.append(receiverReveal)
        transcript.append(sender.reveal)
        let master = shared.hkdfDerivedSymmetricKey(using:SHA256.self,
            salt:Data(SHA256.hash(data:transcript)),sharedInfo:Data((prefix+"session").utf8),outputByteCount:32)
        let sas = authenticate("sas",key:master)
        let value = sas.prefix(4).reduce(UInt32(0)) { ($0<<8)|UInt32($1) } % 10000
        return Keys(master:master,audio:SymmetricKey(data:authenticate("audio",key:master)),
                    code:String(format:"%04d",value))
    }

    static func authenticate(_ label:String,key:SymmetricKey) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for:Data((prefix+label).utf8),using:key))
    }
    static func verify(_ proof:Data,label:String,key:SymmetricKey) -> Bool {
        proof.count == 32 && HMAC<SHA256>.isValidAuthenticationCode(proof,
            authenticating:Data((prefix+label).utf8),using:key)
    }

    static func seal(_ plaintext: Data, sequence: UInt64, key: SymmetricKey) throws -> Data {
        guard plaintext.count == ConnectPCM.frameBytes else {
            throw Issue("إطار صوتي غير صالح · Invalid PCM frame")
        }
        var nonce = Data(repeating:0,count:4)
        for shift in stride(from:56,through:0,by:-8) {
            nonce.append(UInt8(truncatingIfNeeded:sequence>>shift))
        }
        let sealed = try AES.GCM.seal(plaintext,using:key,nonce:AES.GCM.Nonce(data:nonce))
        return sealed.ciphertext+sealed.tag
    }
}
