// Checks the EdDSA signature that `sign_update` embeds at the end of a Sparkle feed, against the app's public key,
// reading the signing block the way Sparkle 2.10 does (SPUExtractAppcastContent): the last
// "<!-- sparkle-signatures:" comment carries `edSignature:` and `length:`, and the signature covers every byte
// before it. An app with SURequireSignedFeed refuses a feed that fails this, so a release must never publish one.
//
//   swift scripts/release/verify-feed-signature.swift <appcast.xml> <base64 public key (SUPublicEDKey)>
//   swift scripts/release/verify-feed-signature.swift --self-test
import CryptoKit
import Foundation

enum FeedSignatureError: Error, CustomStringConvertible {
    case unsigned
    case malformedBlock(String)
    case lengthMismatch(signed: Int, actual: Int)
    case invalidPublicKey
    case signatureMismatch

    var description: String {
        switch self {
        case .unsigned: "the feed carries no sparkle-signatures block"
        case .malformedBlock(let reason): "the signing block is malformed: \(reason)"
        case .lengthMismatch(let signed, let actual): "the signing block covers \(signed) bytes but the feed has \(actual)"
        case .invalidPublicKey: "the public key is not a base64 Ed25519 key"
        case .signatureMismatch: "the signature does not match the feed and the public key"
        }
    }
}

struct SignedFeed {
    let content: Data
    let signature: Data
    let length: Int

    private static let prefix = Data("<!-- sparkle-signatures:\n".utf8)
    private static let suffix = Data("-->".utf8)

    init(_ feed: Data) throws {
        guard let start = feed.range(of: Self.prefix, options: .backwards) else { throw FeedSignatureError.unsigned }
        guard let end = feed.range(of: Self.suffix, in: start.upperBound..<feed.endIndex) else {
            throw FeedSignatureError.malformedBlock("no closing -->")
        }
        guard let block = String(data: feed[start.upperBound..<end.lowerBound], encoding: .utf8) else {
            throw FeedSignatureError.malformedBlock("not UTF-8")
        }
        var signature: Data?
        var length: Int?
        for line in block.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("edSignature:") {
                signature = Data(base64Encoded: line.dropFirst("edSignature:".count).trimmingCharacters(in: .whitespaces))
            } else if line.hasPrefix("length:") {
                length = Int(line.dropFirst("length:".count).trimmingCharacters(in: .whitespaces))
            }
        }
        guard let signature else { throw FeedSignatureError.malformedBlock("no base64 edSignature") }
        guard let length else { throw FeedSignatureError.malformedBlock("no length") }
        self.content = feed[feed.startIndex..<start.lowerBound]
        self.signature = signature
        self.length = length
    }

    func verify(publicKey: Curve25519.Signing.PublicKey) throws {
        guard length == content.count else { throw FeedSignatureError.lengthMismatch(signed: length, actual: content.count) }
        guard publicKey.isValidSignature(signature, for: content) else { throw FeedSignatureError.signatureMismatch }
    }
}

func verifyFeed(_ feed: Data, publicKeyBase64: String) throws {
    guard let raw = Data(base64Encoded: publicKeyBase64),
          let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw) else { throw FeedSignatureError.invalidPublicKey }
    try SignedFeed(feed).verify(publicKey: key)
}

/// The same signing block `sign_update` appends (Sparkle's common_cli/Signing.swift, signAppcast).
func signed(_ content: Data, with key: Curve25519.Signing.PrivateKey) throws -> Data {
    let signature = try key.signature(for: content).base64EncodedString()
    return content + Data("<!-- sparkle-signatures:\nedSignature: \(signature)\nlength: \(content.count)\n-->\n".utf8)
}

func selfTest() throws {
    let key = Curve25519.Signing.PrivateKey()
    let publicKey = key.publicKey.rawRepresentation.base64EncodedString()
    let content = Data("<?xml version=\"1.0\"?>\n<rss><channel><item><title>MacPocket</title></item></channel></rss>\n".utf8)
    let feed = try signed(content, with: key)
    try verifyFeed(feed, publicKeyBase64: publicKey)

    func expectFailure(_ label: String, _ feed: Data, key: String = publicKey) {
        do {
            try verifyFeed(feed, publicKeyBase64: key)
        } catch {
            return
        }
        print("verify-feed-signature: self-test: accepted \(label)")
        exit(1)
    }
    var tampered = feed
    tampered[tampered.startIndex + 30] ^= 0x01
    expectFailure("a changed feed", tampered)
    expectFailure("an unsigned feed", content)
    expectFailure("another key", feed, key: Curve25519.Signing.PrivateKey().publicKey.rawRepresentation.base64EncodedString())
    expectFailure("a broken public key", feed, key: "not base64")
    expectFailure("a wrong length", Data(String(decoding: feed, as: UTF8.self).replacingOccurrences(of: "length: \(content.count)", with: "length: 1").utf8))
    expectFailure("a block without a signature", content + Data("<!-- sparkle-signatures:\nlength: \(content.count)\n-->\n".utf8))
    // Only the last block counts, as in Sparkle: an older signature left above it changes the signed content.
    try verifyFeed(try signed(feed, with: key), publicKeyBase64: publicKey)
    print("verify-feed-signature: self-test passed")
}

let arguments = CommandLine.arguments.dropFirst()
do {
    if arguments.first == "--self-test" {
        try selfTest()
    } else if arguments.count == 2, let path = arguments.first, let publicKey = arguments.last {
        try verifyFeed(try Data(contentsOf: URL(fileURLWithPath: path)), publicKeyBase64: publicKey)
        print("verify-feed-signature: \(path) is signed by the app's key")
    } else {
        FileHandle.standardError.write(Data("usage: verify-feed-signature.swift <appcast.xml> <base64 public key> | --self-test\n".utf8))
        exit(2)
    }
} catch {
    FileHandle.standardError.write(Data("verify-feed-signature: \(error)\n".utf8))
    exit(1)
}
