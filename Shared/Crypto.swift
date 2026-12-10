import Foundation
import CryptoKit
import CommonCrypto

/// 音源脚本需要的加密 / 编码工具（对应洛雪 lx.utils）。
/// MD5 与 AES 走系统框架；RSA（NoPadding）直接在 JS 沙箱里用 BigInt 实现，
/// 这里不提供 Swift 版本。
enum LxCrypto {

    /// MD5，返回小写十六进制。注意：洛雪 preload 里先对原文做 encodeURIComponent 再算 MD5，
    /// 本函数只做原始字符串的 MD5，调用方按需先编码。
    static func md5Hex(of string: String) -> String {
        let digest = Insecure.MD5.hash(data: Data(string.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    enum AESMode {
        case cbc128PKCS7
        case ecb128NoPadding
    }

    /// AES-128 加密。CBC 带 PKCS7 填充；ECB 不填充（数据长度必须是 16 的倍数）。
    static func aesEncrypt(data: Data, key: Data, iv: Data?, mode: AESMode) throws -> Data {
        guard key.count == 16 else { throw CryptoError.invalidKeyLength }
        let algorithm = CCAlgorithm(kCCAlgorithmAES)
        var options: CCOptions = 0
        var ivBytes: [UInt8] = []
        switch mode {
        case .cbc128PKCS7:
            guard let iv, iv.count == 16 else { throw CryptoError.invalidIVLength }
            options = CCOptions(kCCOptionPKCS7Padding)
            ivBytes = [UInt8](iv)
        case .ecb128NoPadding:
            guard data.count % kCCBlockSizeAES128 == 0 else { throw CryptoError.dataNotBlockAligned }
            options = CCOptions(kCCOptionECBMode)
        }
        let dataLength = data.count
        let bufferSize = dataLength + kCCBlockSizeAES128
        var buffer = [UInt8](repeating: 0, count: bufferSize)
        var numBytesEncrypted: size_t = 0
        let status = [UInt8](key).withUnsafeBufferPointer { keyPtr in
            [UInt8](data).withUnsafeBufferPointer { dataPtr in
                buffer.withUnsafeMutableBufferPointer { bufferPtr in
                    ivBytes.withUnsafeBufferPointer { ivPtr in
                        CCCrypt(
                            CCOperation(kCCEncrypt),
                            algorithm,
                            options,
                            keyPtr.baseAddress, key.count,
                            ivPtr.baseAddress,
                            dataPtr.baseAddress, dataLength,
                            bufferPtr.baseAddress, bufferSize,
                            &numBytesEncrypted
                        )
                    }
                }
            }
        }
        guard status == kCCSuccess else { throw CryptoError.cryptFailed(status: status) }
        return Data(buffer.prefix(numBytesEncrypted))
    }

    static func base64Encode(_ data: Data) -> String {
        data.base64EncodedString()
    }

    static func base64Decode(_ string: String) -> Data? {
        Data(base64Encoded: string, options: .ignoreUnknownCharacters)
    }

    /// base64 解码后转成 JSON 字节数组字符串，如 "[104,101,108,108,111]"，
    /// 对应洛雪原生 utils_b642buf 的返回值。
    static func base64ToByteArrayJSON(_ string: String) -> String? {
        guard let data = base64Decode(string) else { return nil }
        let bytes = [UInt8](data).map(String.init)
        return "[" + bytes.joined(separator: ",") + "]"
    }

    enum CryptoError: Error, LocalizedError {
        case invalidKeyLength
        case invalidIVLength
        case dataNotBlockAligned
        case cryptFailed(status: CCCryptorStatus)

        var errorDescription: String? {
            switch self {
            case .invalidKeyLength: return "AES key 必须是 16 字节"
            case .invalidIVLength: return "AES IV 必须是 16 字节"
            case .dataNotBlockAligned: return "ECB 模式下数据长度必须是 16 的倍数"
            case .cryptFailed(let status): return "AES 加密失败（状态 \(status)）"
            }
        }
    }
}
