import Foundation
import CryptoKit

// Verify against the shipped public key, independently of the signing key file.
// This prevents a valid signature from the wrong private key being published.
guard CommandLine.arguments.count == 4 else {
    fatalError("Usage: verify-macos-signature.swift archive signature public-key-file")
}
let archive=try Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[1]))
let encodedKey=try String(contentsOfFile:CommandLine.arguments[3],encoding:.utf8).trimmingCharacters(in:.whitespacesAndNewlines)
guard let signature=Data(base64Encoded:CommandLine.arguments[2]), let rawKey=Data(base64Encoded:encodedKey) else {
    throw NSError(domain:"CaptoRelease",code:1,userInfo:[NSLocalizedDescriptionKey:"Invalid signature or public key encoding"])
}
let key=try Curve25519.Signing.PublicKey(rawRepresentation:rawKey)
guard key.isValidSignature(signature,for:archive) else {
    throw NSError(domain:"CaptoRelease",code:2,userInfo:[NSLocalizedDescriptionKey:"Archive signature does not match shipped public key"])
}
