import CryptoKit
import Foundation

public enum ContentFingerprint {
    public static func digest(_ data: Data) -> Data { Data(SHA256.hash(data: data)) }

    /// Content identity of a workspace's text files. Editing and rendering Apps compare it to match render evidence.
    public static func workspace(_ files: [String: String]) -> String {
        var hash = SHA256()
        for (path, text) in files.sorted(by: { $0.key < $1.key }) {
            hash.update(data: Data(path.utf8))
            hash.update(data: Data([0]))
            hash.update(data: Data(text.utf8))
            hash.update(data: Data([0]))
        }
        return hash.finalize().prefix(12).map { String(format: "%02x", $0) }.joined()
    }
}
