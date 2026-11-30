@testable import SwiftSFTP
import Foundation

/// Whether `lhs` and `rhs` are the same algorithm, or both `nil`.
///
/// Compare algorithms in `#expect` with this, not `==`: an `any AsymmetricAlgorithm.Type` operand of `==`, or the base
/// of a property `#expect` checks (`#expect(algorithm.isAvailable)`), makes the macro's expansion fail to compile, as
/// it takes the value for an `any AsymmetricAlgorithm` instance.
func isSameAlgorithm(_ lhs: any AsymmetricAlgorithm.Type?, _ rhs: any AsymmetricAlgorithm.Type?) -> Bool {
    lhs == rhs
}

/// Key pairs for the tests, generated away from Swift's cooperative thread pool.
///
/// Generating keys is the heaviest work of the offline tests, especially in a debug build. The key suites used to
/// generate a fresh pair of every type in every test case, synchronously, which kept every thread of the cooperative
/// pool busy for 12 to 38 seconds at the start of a run. The integration tests running beside them got no thread
/// meanwhile, not even for a released file's background close, and missed their time limits, a different one each run.
///
/// Tests that need a key of an algorithm, but not one no other test has seen, share one pair per algorithm, generated
/// once. All generation runs on a dispatch queue, and callers wait for it suspended, without holding a thread of the
/// pool.
enum TestKeyPairs {
    /// The pair of `algorithm` the tests share, generated on first use.
    static func shared(_ algorithm: any AsymmetricAlgorithm.Type) async throws -> AsymmetricKeyPair {
        try await cache.pair(algorithm)
    }

    /// A pair of `algorithm` no other test has seen.
    static func fresh(_ algorithm: any AsymmetricAlgorithm.Type) async throws -> AsymmetricKeyPair {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global().async {
                continuation.resume(with: Result { try generate(algorithm) })
            }
        }
    }

    private static let cache = Cache()

    private actor Cache {
        private var pairs: [ObjectIdentifier: Task<AsymmetricKeyPair, any Error>] = [:]

        func pair(_ algorithm: any AsymmetricAlgorithm.Type) async throws -> AsymmetricKeyPair {
            let key = ObjectIdentifier(algorithm)
            if let pending = pairs[key] {
                return try await pending.value
            }
            let task = Task { try await TestKeyPairs.fresh(algorithm) }
            pairs[key] = task
            return try await task.value
        }
    }

    /// Generates a pair of `algorithm`, with the smallest RSA modulus allowed to keep the suites fast.
    private static func generate(_ algorithm: any AsymmetricAlgorithm.Type) throws -> AsymmetricKeyPair {
        typealias RSA = AsymmetricCryptography.RSA
        return try algorithm == RSA.self ? RSA.generateKeyPair(bits: RSA.minimumBits) : algorithm.generateKeyPair()
    }
}
