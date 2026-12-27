import CryptoKit
import Foundation

/// libsodium sealed box（crypto_box_seal）的纯 Swift 实现。
///
/// GitHub Actions Secrets 新建/更新要求：先取仓库公钥，
/// 用 sealed box 加密密钥值再上传。iOS 系统库没有 XSalsa20Poly1305
/// 和 BLAKE2b，项目也不引入 libsodium，所以这里自己实现：
/// - X25519 密钥协商用 CryptoKit 的 Curve25519
/// - HSalsa20 / XSalsa20 / Poly1305 / BLAKE2b 纯 Swift 实现
///
/// 算法与 libsodium 一致：
/// 1. 生成临时 X25519 密钥对
/// 2. nonce = BLAKE2b-24(临时公钥 || 接收方公钥)
/// 3. 共享密钥 = HSalsa20(X25519(临时私钥, 接收方公钥), 16 字节零)
/// 4. XSalsa20Poly1305 加密，输出 = 临时公钥 || 16 字节 tag || 密文
///
/// 正确性靠 SealedBoxTests 里的已知向量锁定（Salsa20 keystream、
/// Poly1305 RFC 8439 向量、BLAKE2b 向量、固定临时私钥的整盒向量）。
enum SealedBox {
    enum SealedBoxError: LocalizedError {
        case invalidPublicKey
        case invalidPrivateKey
        case keyAgreementFailed

        var errorDescription: String? {
            switch self {
            case .invalidPublicKey:
                return NSLocalizedString("仓库公钥无法识别，无法加密密钥", comment: "")
            case .invalidPrivateKey:
                return NSLocalizedString("临时密钥生成失败", comment: "")
            case .keyAgreementFailed:
                return NSLocalizedString("密钥协商失败，无法加密密钥", comment: "")
            }
        }
    }

    /// 用接收方公钥（32 字节 X25519）加密，随机生成临时密钥对。
    static func seal(message: Data, recipientPublicKey: Data) throws -> Data {
        let ephemeral = Curve25519.KeyAgreement.PrivateKey()
        return try seal(message: message,
                        recipientPublicKey: recipientPublicKey,
                        ephemeralPrivateKey: ephemeral.rawRepresentation)
    }

    /// 指定临时私钥的版本，只给单测锁定向量用，业务代码不要用。
    static func seal(message: Data, recipientPublicKey: Data,
                     ephemeralPrivateKey: Data) throws -> Data {
        guard recipientPublicKey.count == 32 else {
            throw SealedBoxError.invalidPublicKey
        }
        guard ephemeralPrivateKey.count == 32 else {
            throw SealedBoxError.invalidPrivateKey
        }
        let ephemeral: Curve25519.KeyAgreement.PrivateKey
        let recipient: Curve25519.KeyAgreement.PublicKey
        do {
            ephemeral = try Curve25519.KeyAgreement.PrivateKey(
                rawRepresentation: ephemeralPrivateKey)
            recipient = try Curve25519.KeyAgreement.PublicKey(
                rawRepresentation: recipientPublicKey)
        } catch {
            throw SealedBoxError.invalidPublicKey
        }
        let shared: SharedSecret
        do {
            shared = try ephemeral.sharedSecretFromKeyAgreement(with: recipient)
        } catch {
            throw SealedBoxError.keyAgreementFailed
        }
        let sharedBytes = shared.withUnsafeBytes { Data($0) }
        // 全零共享密钥说明对方公钥是小阶点，必须拒绝（libsodium 同样拒绝）
        guard sharedBytes.count == 32,
              sharedBytes.contains(where: { $0 != 0 }) else {
            throw SealedBoxError.keyAgreementFailed
        }
        let ephemeralPublicKey = ephemeral.publicKey.rawRepresentation
        let nonce = blake2b(ephemeralPublicKey + recipientPublicKey,
                            digestLength: 24)
        let boxKey = hsalsa20(key: [UInt8](sharedBytes),
                              nonce: [UInt8](repeating: 0, count: 16))
        let boxed = secretBox(message: [UInt8](message), key: boxKey,
                              nonce: [UInt8](nonce))
        return ephemeralPublicKey + Data(boxed)
    }

    // MARK: - XSalsa20Poly1305（NaCl crypto_secretbox）

    /// 输出 16 字节 Poly1305 tag || 密文，与 libsodium crypto_secretbox_easy 一致。
    static func secretBox(message: [UInt8], key: [UInt8], nonce: [UInt8]) -> [UInt8] {
        precondition(key.count == 32 && nonce.count == 24)
        let stream = xsalsa20Stream(key: key, nonce: nonce,
                                    length: message.count + 32)
        var ciphertext = [UInt8](repeating: 0, count: message.count)
        for i in message.indices {
            ciphertext[i] = message[i] ^ stream[i + 32]
        }
        let tag = poly1305(message: ciphertext, key: Array(stream[0..<32]))
        return tag + ciphertext
    }

    static func xsalsa20Stream(key: [UInt8], nonce: [UInt8], length: Int) -> [UInt8] {
        precondition(key.count == 32 && nonce.count == 24)
        let subkey = hsalsa20(key: key, nonce: Array(nonce[0..<16]))
        return salsa20Stream(key: subkey, nonce: Array(nonce[16..<24]),
                             length: length)
    }

    static func salsa20Stream(key: [UInt8], nonce: [UInt8], length: Int) -> [UInt8] {
        precondition(key.count == 32 && nonce.count == 8)
        var output = [UInt8]()
        output.reserveCapacity(length)
        var counter: UInt64 = 0
        while output.count < length {
            var nonce16 = nonce
            for i in 0..<8 {
                nonce16.append(UInt8(truncatingIfNeeded: counter >> (8 * i)))
            }
            let state = salsaState(key: key, nonce16: nonce16)
            let mixed = salsaRounds(state)
            for i in 0..<16 {
                appendLittleEndian(mixed[i] &+ state[i], to: &output)
            }
            counter += 1
        }
        return Array(output.prefix(length))
    }

    /// HSalsa20：输出 8 个字（x0-c0, x5-c1, x10-c2, x15-c3, x6-n0...x9-n3）。
    static func hsalsa20(key: [UInt8], nonce: [UInt8]) -> [UInt8] {
        precondition(key.count == 32 && nonce.count == 16)
        let state = salsaState(key: key, nonce16: nonce)
        let mixed = salsaRounds(state)
        var output = [UInt8]()
        for index in [0, 5, 10, 15, 6, 7, 8, 9] {
            appendLittleEndian(mixed[index] &- state[index], to: &output)
        }
        return output
    }

    private static func salsaState(key: [UInt8], nonce16: [UInt8]) -> [UInt32] {
        // "expand 32-byte k"
        let sigma: [UInt32] = [0x61707865, 0x3320646e, 0x79622d32, 0x6b206574]
        let k = words(from: key)
        let n = words(from: nonce16)
        return [sigma[0], k[0], k[1], k[2],
                k[3], sigma[1], n[0], n[1],
                n[2], n[3], sigma[2], k[4],
                k[5], k[6], k[7], sigma[3]]
    }

    private static func salsaRounds(_ input: [UInt32]) -> [UInt32] {
        var x = input
        func quarterRound(_ a: Int, _ b: Int, _ c: Int, _ d: Int) {
            x[b] ^= rotateLeft(x[a] &+ x[d], 7)
            x[c] ^= rotateLeft(x[b] &+ x[a], 9)
            x[d] ^= rotateLeft(x[c] &+ x[b], 13)
            x[a] ^= rotateLeft(x[d] &+ x[c], 18)
        }
        for _ in 0..<10 {
            // column rounds
            quarterRound(0, 4, 8, 12)
            quarterRound(5, 9, 13, 1)
            quarterRound(10, 14, 2, 6)
            quarterRound(15, 3, 7, 11)
            // row rounds
            quarterRound(0, 1, 2, 3)
            quarterRound(5, 6, 7, 4)
            quarterRound(10, 11, 8, 9)
            quarterRound(15, 12, 13, 14)
        }
        return x
    }

    private static func rotateLeft(_ value: UInt32, _ count: UInt32) -> UInt32 {
        (value << count) | (value >> (32 - count))
    }

    // MARK: - Poly1305

    /// Poly1305 one-time authenticator（RFC 8439）。
    /// 累加器用 64 位肢的大整数实现，模 2^130-5 用折叠约简，
    /// 密钥值很短，性能不是问题，正确性优先。
    static func poly1305(message: [UInt8], key: [UInt8]) -> [UInt8] {
        precondition(key.count == 32)
        var rBytes = Array(key[0..<16])
        // clamp: r &= 0x0ffffffc0ffffffc0ffffffc0fffffff
        rBytes[3] &= 15
        rBytes[7] &= 15
        rBytes[11] &= 15
        rBytes[15] &= 15
        rBytes[4] &= 252
        rBytes[8] &= 252
        rBytes[12] &= 252
        let r = BigUInt(littleEndianBytes: rBytes)
        let s = BigUInt(littleEndianBytes: Array(key[16..<32]))
        var accumulator = BigUInt.zero
        var offset = 0
        while offset < message.count {
            let chunk = Array(message[offset..<min(offset + 16, message.count)])
            var block = BigUInt(littleEndianBytes: chunk)
            // 每块末尾补一个 1 字节（2^(8*len)）
            block = block.adding(BigUInt.one.shiftedLeft(byBits: 8 * chunk.count))
            accumulator = accumulator.adding(block).multiplied(by: r).moduloPoly1305Prime()
            offset += 16
        }
        let total = accumulator.adding(s)
        return total.littleEndianBytes(count: 16)
    }

    /// 最小大整数：小端 [UInt64]，只实现 Poly1305 需要的运算。
    struct BigUInt: Equatable {
        private(set) var limbs: [UInt64]   // 小端，已去高位零

        static let zero = BigUInt(limbs: [])
        static let one = BigUInt(limbs: [1])

        init(limbs: [UInt64]) {
            var trimmed = limbs
            while let last = trimmed.last, last == 0 { trimmed.removeLast() }
            self.limbs = trimmed
        }

        init(littleEndianBytes bytes: [UInt8]) {
            var result: [UInt64] = []
            var index = 0
            while index < bytes.count {
                var limb: UInt64 = 0
                for i in 0..<8 where index + i < bytes.count {
                    limb |= UInt64(bytes[index + i]) << (8 * i)
                }
                result.append(limb)
                index += 8
            }
            self.init(limbs: result)
        }

        func adding(_ other: BigUInt) -> BigUInt {
            var result: [UInt64] = []
            var carry: UInt64 = 0
            for i in 0..<max(limbs.count, other.limbs.count) {
                let a = i < limbs.count ? limbs[i] : 0
                let b = i < other.limbs.count ? other.limbs[i] : 0
                let (sum1, overflow1) = a.addingReportingOverflow(b)
                let (sum2, overflow2) = sum1.addingReportingOverflow(carry)
                result.append(sum2)
                carry = (overflow1 || overflow2) ? 1 : 0
            }
            if carry != 0 { result.append(carry) }
            return BigUInt(limbs: result)
        }

        func multiplied(by other: BigUInt) -> BigUInt {
            if limbs.isEmpty || other.limbs.isEmpty { return .zero }
            var result = [UInt64](repeating: 0,
                                   count: limbs.count + other.limbs.count)
            for i in limbs.indices {
                var carry: UInt64 = 0
                for j in other.limbs.indices {
                    let product = limbs[i].multipliedFullWidth(by: other.limbs[j])
                    let (sum1, overflow1) = result[i + j]
                        .addingReportingOverflow(product.low)
                    let (sum2, overflow2) = sum1.addingReportingOverflow(carry)
                    result[i + j] = sum2
                    // product.high + 两个进位不会溢出 UInt64：
                    // high 最大 (2^64-2)，加 2 仍在范围内仅当 low 部分不全满，
                    // 实际上 (2^64-1)^2 的 high = 2^64-2 且 low = 1，
                    // 此时两个 overflow 不会同时为 1，安全。
                    carry = product.high &+ (overflow1 ? 1 : 0) &+ (overflow2 ? 1 : 0)
                }
                result[i + other.limbs.count] = carry
            }
            return BigUInt(limbs: result)
        }

        func shiftedLeft(byBits bits: Int) -> BigUInt {
            if limbs.isEmpty { return .zero }
            let limbShift = bits / 64
            let bitShift = bits % 64
            var result = [UInt64](repeating: 0, count: limbShift)
            if bitShift == 0 {
                result.append(contentsOf: limbs)
            } else {
                var carry: UInt64 = 0
                for limb in limbs {
                    result.append((limb << bitShift) | carry)
                    carry = limb >> (64 - bitShift)
                }
                if carry != 0 { result.append(carry) }
            }
            return BigUInt(limbs: result)
        }

        /// 模 p = 2^130 - 5：x = lo + hi*2^130 ≡ lo + hi*5，反复折叠。
        func moduloPoly1305Prime() -> BigUInt {
            var value = self
            while value.bitLength > 130 {
                let hi = value.shiftedRight(byBits: 130)
                let lo = value.maskedLowBits(130)
                value = lo.adding(hi.multiplied(bySmall: 5))
            }
            // 现在 value < 2^130，至多比 p 大 4，减一次即可
            let prime = BigUInt.one.shiftedLeft(byBits: 130)
                .subtracting(BigUInt(limbs: [5]))
            if value >= prime {
                value = value.subtracting(prime)
            }
            return value
        }

        var bitLength: Int {
            guard let top = limbs.last else { return 0 }
            return (limbs.count - 1) * 64 + (64 - top.leadingZeroBitCount)
        }

        func shiftedRight(byBits bits: Int) -> BigUInt {
            let limbShift = bits / 64
            let bitShift = bits % 64
            guard limbShift < limbs.count else { return .zero }
            var result: [UInt64] = []
            for i in limbShift..<limbs.count {
                var limb = limbs[i] >> bitShift
                if bitShift != 0, i + 1 < limbs.count {
                    limb |= limbs[i + 1] << (64 - bitShift)
                }
                result.append(limb)
            }
            return BigUInt(limbs: result)
        }

        func maskedLowBits(_ bits: Int) -> BigUInt {
            let limbCount = (bits + 63) / 64
            var result = Array(limbs.prefix(limbCount))
            let excess = limbCount * 64 - bits
            if excess > 0, !result.isEmpty {
                result[result.count - 1] &= UInt64.max >> excess
            }
            return BigUInt(limbs: result)
        }

        func multiplied(bySmall small: UInt64) -> BigUInt {
            var result: [UInt64] = []
            var carry: UInt64 = 0
            for limb in limbs {
                let product = limb.multipliedFullWidth(by: small)
                let (sum, overflow) = product.low.addingReportingOverflow(carry)
                result.append(sum)
                carry = product.high &+ (overflow ? 1 : 0)
            }
            if carry != 0 { result.append(carry) }
            return BigUInt(limbs: result)
        }

        /// 要求 self >= other
        func subtracting(_ other: BigUInt) -> BigUInt {
            var result: [UInt64] = []
            var borrow: UInt64 = 0
            for i in 0..<limbs.count {
                let b = i < other.limbs.count ? other.limbs[i] : 0
                let (diff1, borrow1) = limbs[i].subtractingReportingOverflow(b)
                let (diff2, borrow2) = diff1.subtractingReportingOverflow(borrow)
                result.append(diff2)
                borrow = (borrow1 || borrow2) ? 1 : 0
            }
            return BigUInt(limbs: result)
        }

        static func >= (lhs: BigUInt, rhs: BigUInt) -> Bool {
            if lhs.limbs.count != rhs.limbs.count {
                return lhs.limbs.count > rhs.limbs.count
            }
            for i in stride(from: lhs.limbs.count - 1, through: 0, by: -1) {
                if lhs.limbs[i] != rhs.limbs[i] {
                    return lhs.limbs[i] > rhs.limbs[i]
                }
            }
            return true
        }

        func littleEndianBytes(count: Int) -> [UInt8] {
            var bytes = [UInt8](repeating: 0, count: count)
            for i in 0..<count {
                let limbIndex = i / 8
                guard limbIndex < limbs.count else { break }
                bytes[i] = UInt8(truncatingIfNeeded: limbs[limbIndex] >> (8 * (i % 8)))
            }
            return bytes
        }
    }

    // MARK: - BLAKE2b

    /// BLAKE2b（RFC 7693），无密钥，摘要长度 1...64。
    static func blake2b(_ data: Data, digestLength: Int) -> Data {
        precondition((1...64).contains(digestLength))
        let iv: [UInt64] = [
            0x6a09e667f3bcc908, 0xbb67ae8584caa73b,
            0x3c6ef372fe94f82b, 0xa54ff53a5f1d36f1,
            0x510e527fade682d1, 0x9b05688c2b3e6c1f,
            0x1f83d9abfb41bd6b, 0x5be0cd19137e2179
        ]
        let sigma: [[Int]] = [
            [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15],
            [14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3],
            [11, 8, 12, 0, 5, 2, 15, 13, 10, 14, 3, 6, 7, 1, 9, 4],
            [7, 9, 3, 1, 13, 12, 11, 14, 2, 6, 5, 10, 4, 0, 15, 8],
            [9, 0, 5, 7, 2, 4, 10, 15, 14, 1, 11, 12, 6, 8, 3, 13],
            [2, 12, 6, 10, 0, 11, 8, 3, 4, 13, 7, 5, 15, 14, 1, 9],
            [12, 5, 1, 15, 14, 13, 4, 10, 0, 7, 6, 3, 9, 2, 8, 11],
            [13, 11, 7, 14, 12, 1, 3, 9, 5, 0, 15, 4, 8, 6, 2, 10],
            [6, 15, 14, 9, 11, 3, 0, 8, 12, 2, 13, 7, 1, 4, 10, 5],
            [10, 2, 8, 4, 7, 6, 1, 5, 15, 11, 9, 14, 3, 12, 13, 0],
            [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15],
            [14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3]
        ]

        var h = iv
        // 参数块：digest_length | key_length=0 | fanout=1 | depth=1
        h[0] ^= 0x0101_0000 ^ UInt64(digestLength)

        let bytes = [UInt8](data)
        var offset = 0
        var bytesCompressed: UInt64 = 0

        func compress(block: [UInt8], count: UInt64, isLast: Bool) {
            var m = [UInt64](repeating: 0, count: 16)
            for i in 0..<16 {
                var word: UInt64 = 0
                for j in 0..<8 {
                    word |= UInt64(block[i * 8 + j]) << (8 * j)
                }
                m[i] = word
            }
            var v = h + iv
            v[12] ^= count
            // count 高 64 位为 0（输入远小于 2^64），v[13] 不变
            if isLast { v[14] = ~v[14] }

            func g(_ a: Int, _ b: Int, _ c: Int, _ d: Int,
                   _ x: UInt64, _ y: UInt64) {
                v[a] = v[a] &+ v[b] &+ x
                v[d] = rotateRight(v[d] ^ v[a], 32)
                v[c] = v[c] &+ v[d]
                v[b] = rotateRight(v[b] ^ v[c], 24)
                v[a] = v[a] &+ v[b] &+ y
                v[d] = rotateRight(v[d] ^ v[a], 16)
                v[c] = v[c] &+ v[d]
                v[b] = rotateRight(v[b] ^ v[c], 63)
            }

            for round in 0..<12 {
                let s = sigma[round]
                g(0, 4, 8, 12, m[s[0]], m[s[1]])
                g(1, 5, 9, 13, m[s[2]], m[s[3]])
                g(2, 6, 10, 14, m[s[4]], m[s[5]])
                g(3, 7, 11, 15, m[s[6]], m[s[7]])
                g(0, 5, 10, 15, m[s[8]], m[s[9]])
                g(1, 6, 11, 12, m[s[10]], m[s[11]])
                g(2, 7, 8, 13, m[s[12]], m[s[13]])
                g(3, 4, 9, 14, m[s[14]], m[s[15]])
            }
            for i in 0..<8 {
                h[i] ^= v[i] ^ v[i + 8]
            }
        }

        // 除最后一块外逐块压缩；最后一块补零到 128 字节
        while bytes.count - offset > 128 {
            compress(block: Array(bytes[offset..<(offset + 128)]),
                     count: bytesCompressed + 128, isLast: false)
            bytesCompressed += 128
            offset += 128
        }
        let remaining = offset < bytes.count ? Array(bytes[offset...]) : []
        var lastBlock = [UInt8](repeating: 0, count: 128)
        lastBlock.replaceSubrange(0..<remaining.count, with: remaining)
        compress(block: lastBlock,
                 count: bytesCompressed + UInt64(remaining.count),
                 isLast: true)

        var output = [UInt8]()
        for word in h {
            for i in 0..<8 {
                output.append(UInt8(truncatingIfNeeded: word >> (8 * i)))
            }
        }
        return Data(output.prefix(digestLength))
    }

    private static func rotateRight(_ value: UInt64, _ count: UInt64) -> UInt64 {
        (value >> count) | (value << (64 - count))
    }

    // MARK: - 字节工具

    private static func words(from bytes: [UInt8]) -> [UInt32] {
        precondition(bytes.count % 4 == 0)
        var result: [UInt32] = []
        for i in stride(from: 0, to: bytes.count, by: 4) {
            result.append(UInt32(bytes[i])
                | UInt32(bytes[i + 1]) << 8
                | UInt32(bytes[i + 2]) << 16
                | UInt32(bytes[i + 3]) << 24)
        }
        return result
    }

    private static func appendLittleEndian(_ word: UInt32, to output: inout [UInt8]) {
        output.append(UInt8(truncatingIfNeeded: word))
        output.append(UInt8(truncatingIfNeeded: word >> 8))
        output.append(UInt8(truncatingIfNeeded: word >> 16))
        output.append(UInt8(truncatingIfNeeded: word >> 24))
    }
}
