import Foundation
import CryptoKit

let senderPrivate = try P256.KeyAgreement.PrivateKey(rawRepresentation:ConnectDestination.hex(String(repeating:"0",count:63)+"2")!)
let receiverReveal = ConnectDestination.hex("046b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c2964fe342e2fe1a7f9b8ee7eb4a7c0f9e162bce33576b315ececbb6406837bf51f5000102030405060708090a0b0c0d0e0f")!
let receiverCommit = ConnectDestination.hex("48689609bb3afa10ca6ca968e65422b004aaba1a6ecb83a990f139e0feeafa72")!
let exchange = try ConnectCrypto.Exchange(privateKey:senderPrivate,random:ConnectDestination.hex("101112131415161718191a1b1c1d1e1f")!)
precondition(exchange.reveal == ConnectDestination.hex("047cf27b188d034f7e8a52380304b51ac3c08969e277f21b35a60b48fc4766997807775510db8ed040293d9ac69f7430dbba7dade63ce982299e04b79d227873d1101112131415161718191a1b1c1d1e1f")!)
precondition(exchange.commitment == ConnectDestination.hex("0902390a7c2c5267cb5dc4d5025b881e42bb875e56e1d90180c7b80b69ec9857")!)
let keys = try ConnectCrypto.derive(exchange,receiverCommit:receiverCommit,receiverReveal:receiverReveal)
precondition(keys.master.withUnsafeBytes { Data($0) } == ConnectDestination.hex("3e8f0e3a10dba02021eb1a9f79597d153b5d8de8c5bbf8cb95dfbc72127e7994")!)
precondition(keys.audio.withUnsafeBytes { Data($0) } == ConnectDestination.hex("3585f8a77393f6fd671733924897670d48c6c62569d28c8ee10070c5b693fce1")!)
precondition(keys.code == "3983")
let receiverProof = ConnectDestination.hex("f790713c4920f2c0d976335173c2c5508fff827dc29d08332153198a3efc83e9")!
precondition(ConnectCrypto.verify(receiverProof,label:"receiver-confirm",key:keys.master))
precondition(!ConnectCrypto.verify(receiverProof,label:"sender-confirm",key:keys.master))
precondition(!ConnectCrypto.verify(Data(repeating:0,count:32),label:"receiver-confirm",key:keys.master))
precondition(ConnectCrypto.authenticate("sender-confirm",key:keys.master)==ConnectDestination.hex("533e178cdb8cb5549e102e1cc4e45bdae137e0cd17be8b42cd932ff8ee78e120")!)
var badReveal = receiverReveal
badReveal[80] ^= 1
do {
    _ = try ConnectCrypto.derive(exchange,receiverCommit:receiverCommit,receiverReveal:badReveal)
    preconditionFailure("Tampered commitment accepted")
} catch {}
let invalidPoint = Data([4])+Data(repeating:0,count:80)
do {
    _ = try ConnectCrypto.derive(exchange,receiverCommit:ConnectCrypto.commitment(invalidPoint,role:"receiver"),receiverReveal:invalidPoint)
    preconditionFailure("Invalid P256 point accepted")
} catch {}
let saltA = try ConnectCrypto.freshSalt()
let saltB = try ConnectCrypto.freshSalt()
precondition(saltA.count==16 && saltB.count==16 && saltA != saltB)
let plaintext = Data((0..<1920).map { UInt8(truncatingIfNeeded:$0) })
precondition(Data(SHA256.hash(data:plaintext)) == ConnectDestination.hex("80b532974a17620e27458f9792f1b1d61f9d8e8fa070bf610aca06825c6b0c81")!)
let frame = try ConnectCrypto.seal(plaintext,sequence:0,key:keys.audio)
precondition(frame.count == 1936)
precondition(Data(SHA256.hash(data:frame))==ConnectDestination.hex("f6093a1a5af2b7dde056ff9c4b5ca63a5372e9fa53ca44f2ee82bb20e477ad96")!)
let second = try ConnectCrypto.seal(plaintext,sequence:1,key:keys.audio)
precondition(second != frame)
do { _ = try ConnectCrypto.seal(Data(),sequence:0,key:keys.audio);preconditionFailure("Malformed PCM accepted") } catch {}
print("Connect v2: commitment, P256 ECDH, HKDF, 4-digit SAS, role-bound confirmations, and AES-GCM verified against independent fixture.")
