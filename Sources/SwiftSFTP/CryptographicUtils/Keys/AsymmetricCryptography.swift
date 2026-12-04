import Foundation

/// OpenSSL-backed generation, import, and export of asymmetric signature keys.
///
/// Each supported algorithm is a namespace type conforming to ``AsymmetricAlgorithm``:
///
/// ```swift
/// let pair = try AsymmetricCryptography.EdDSA.Ed25519.generateKeyPair()
/// let authorizedKey = try pair.publicKey.encode(format: .openSSH)
/// let keyFile = try pair.privateKey.encode(format: .openSSH, passphrase: "passphrase")
/// ```
///
/// Keys of every supported algorithm are held by ``PrivateKey`` and ``PublicKey``, which parse and encode the formats
/// OpenSSL and OpenSSH define for them (see ``PrivateKeyFormat`` and ``PublicKeyFormat``).
public enum AsymmetricCryptography {
}

public extension AsymmetricCryptography {
    /// Edwards-curve Digital Signature Algorithm (RFC 8032).
    enum EdDSA {
        /// Ed25519 (`ssh-ed25519`).
        public enum Ed25519: AsymmetricAlgorithm {
            public static let displayName: String = "ED25519"
            public static let openSSHName: String? = "ssh-ed25519"
        }

        /// Ed448. OpenSSH does not support Ed448 keys.
        public enum Ed448: AsymmetricAlgorithm {
            public static let displayName: String = "ED448"
        }
    }

    /// Elliptic Curve Digital Signature Algorithm over the NIST prime curves.
    enum ECDSA {
        /// ECDSA over P-256 (`ecdsa-sha2-nistp256`).
        public enum P256: AsymmetricAlgorithm, ECDSAAlgorithm {
            public static let displayName: String = "ECDSA-P256"
            public static let openSSHName: String? = "ecdsa-sha2-nistp256"
        }

        /// ECDSA over P-384 (`ecdsa-sha2-nistp384`).
        public enum P384: AsymmetricAlgorithm, ECDSAAlgorithm {
            public static let displayName: String = "ECDSA-P384"
            public static let openSSHName: String? = "ecdsa-sha2-nistp384"
        }

        /// ECDSA over P-521 (`ecdsa-sha2-nistp521`).
        public enum P521: AsymmetricAlgorithm, ECDSAAlgorithm {
            public static let displayName: String = "ECDSA-P521"
            public static let openSSHName: String? = "ecdsa-sha2-nistp521"
        }
    }

    /// RSA (`ssh-rsa`). One key serves both PKCS#1 v1.5 and PSS signatures; the padding is a signing choice.
    enum RSA: AsymmetricAlgorithm {
        public static let displayName: String = "RSA"
        
        public static let openSSHName: String? = "ssh-rsa"

        /// Modulus size used by ``generateKeyPair()``, matching `ssh-keygen`'s default.
        public static let defaultBits = 3072

        /// Smallest modulus size ``generateKeyPair(bits:)`` accepts.
        public static let minimumBits = 2048

        /// Largest modulus size ``generateKeyPair(bits:)`` accepts, matching OpenSSH's limit.
        public static let maximumBits = 16384

        /// Generates a new RSA key pair with a ``defaultBits`` modulus.
        public static func generateKeyPair() throws -> AsymmetricKeyPair {
            try generateKeyPair(bits: defaultBits)
        }

        /// Generates a new RSA key pair with a modulus of `bits` bits.
        public static func generateKeyPair(bits: Int) throws -> AsymmetricKeyPair {
            guard (minimumBits ... maximumBits).contains(bits) else {
                throw AsymmetricCryptographyError.invalidKeySize(bits)
            }
            let key = try OpenSSLKey.generate(self, rsaBits: bits)
            return try AsymmetricKeyPair(privateKey: PrivateKey(key: key, algorithm: self))
        }
    }

    /// Module-Lattice-Based Digital Signature Algorithm (FIPS 204). Requires OpenSSL 3.5 or later at runtime.
    enum MLDSA {
        /// ML-DSA-44 (NIST security category 2).
        public enum MLDSA44: AsymmetricAlgorithm {
            public static let displayName: String = "ML-DSA-44"
        }

        /// ML-DSA-65 (NIST security category 3).
        public enum MLDSA65: AsymmetricAlgorithm {
            public static let displayName: String = "ML-DSA-65"
        }

        /// ML-DSA-87 (NIST security category 5).
        public enum MLDSA87: AsymmetricAlgorithm {
            public static let displayName: String = "ML-DSA-87"
        }
    }

    /// Composite signatures, which pair a post-quantum algorithm with a traditional one (RFC 10073). A composite
    /// signature is valid only when both component signatures are, so it stays secure while either algorithm does.
    enum Composite {
        /// ML-DSA-44 with Ed25519 (`ssh-mldsa44-ed25519`; RFC 10073 `id-MLDSA44-Ed25519-SHA512`). Requires OpenSSL
        /// 3.5 or later at runtime.
        ///
        /// PKCS#8 and PEM `PUBLIC KEY` encodings use RFC 10073's: the private key is the ML-DSA-44 seed followed by the
        /// Ed25519 private key, and the public key the ML-DSA-44 public key followed by the Ed25519 public key.
        public enum MLDSA44Ed25519: CompositeAlgorithm {
            public static let displayName: String = "ML-DSA-44-Ed25519"
            public static let openSSHName: String? = "ssh-mldsa44-ed25519"

            public static func generateKeyPair() throws -> AsymmetricKeyPair {
                try AsymmetricKeyPair(privateKey: PrivateKey(
                    key: .mlDSA44Ed25519(MLDSA44Ed25519Key.generate()),
                    algorithm: self
                ))
            }

            public static var isAvailable: Bool {
                MLDSA44Ed25519Key.isAvailable
            }

            public static var classicalAlgorithm: any AsymmetricAlgorithm.Type {
                EdDSA.Ed25519.self
            }

            public static var postQuantumAlgorithm: any AsymmetricAlgorithm.Type {
                MLDSA.MLDSA44.self
            }

            public static func decompose(_ keyPair: AsymmetricKeyPair) throws
            -> (classical: AsymmetricKeyPair, postQuantum: AsymmetricKeyPair) {
                guard keyPair.algorithm == self else {
                    throw AsymmetricCryptographyError.algorithmMismatch(expected: self, actual: keyPair.algorithm)
                }
                let (mlDSA, ed25519) = try MLDSA44Ed25519Key(privateKeyDER: keyPair.privateKey.derRepresentation)
                    .components()
                return try (
                    AsymmetricKeyPair(privateKey: PrivateKey(key: ed25519, algorithm: classicalAlgorithm)),
                    AsymmetricKeyPair(privateKey: PrivateKey(key: mlDSA, algorithm: postQuantumAlgorithm))
                )
            }

            public static func decompose(_ publicKey: PublicKey) throws
            -> (classical: PublicKey, postQuantum: PublicKey) {
                guard publicKey.algorithm == self else {
                    throw AsymmetricCryptographyError.algorithmMismatch(expected: self, actual: publicKey.algorithm)
                }
                let (mlDSA, ed25519) = try MLDSA44Ed25519Key(publicKeyDER: publicKey.derRepresentation).components()
                return try (
                    PublicKey(key: .openSSL(ed25519), algorithm: classicalAlgorithm),
                    PublicKey(key: .openSSL(mlDSA), algorithm: postQuantumAlgorithm)
                )
            }

            /// Joins an Ed25519 key pair and an ML-DSA-44 key pair; the ML-DSA-44 private key must include its seed
            /// (see ``AsymmetricCryptographyError/seedUnavailable``).
            public static func compose(
                classical: AsymmetricKeyPair,
                postQuantum: AsymmetricKeyPair
            ) throws -> AsymmetricKeyPair {
                try checkComponents(classical: classical.algorithm, postQuantum: postQuantum.algorithm)
                let ed25519 = try OpenSSLKey(privateKeyDER: classical.privateKey.derRepresentation)
                let mlDSA = try OpenSSLKey(privateKeyDER: postQuantum.privateKey.derRepresentation)
                guard let seed = mlDSA.mlDSASeed() else { throw AsymmetricCryptographyError.seedUnavailable }

                let key = try MLDSA44Ed25519Key(privateKey: seed + ed25519.rawPrivateKey())
                // The seed must give the ML-DSA-44 key it came with.
                guard try key.publicKey == mlDSA.rawPublicKey() + ed25519.rawPublicKey() else {
                    throw AsymmetricCryptographyError.invalidKeyData
                }
                return try AsymmetricKeyPair(privateKey: PrivateKey(key: .mlDSA44Ed25519(key), algorithm: self))
            }

            public static func compose(classical: PublicKey, postQuantum: PublicKey) throws -> PublicKey {
                try checkComponents(classical: classical.algorithm, postQuantum: postQuantum.algorithm)
                let key = try MLDSA44Ed25519Key(
                    publicKey: postQuantum.openSSLKey().rawPublicKey() + classical.openSSLKey().rawPublicKey()
                )
                return try PublicKey(key: .mlDSA44Ed25519(key), algorithm: self)
            }

            /// Throws ``AsymmetricCryptographyError/algorithmMismatch(expected:actual:)`` unless the components are of
            /// ``classicalAlgorithm`` and ``postQuantumAlgorithm``.
            private static func checkComponents(
                classical: any AsymmetricAlgorithm.Type,
                postQuantum: any AsymmetricAlgorithm.Type
            ) throws {
                guard classical == classicalAlgorithm else {
                    throw AsymmetricCryptographyError.algorithmMismatch(expected: classicalAlgorithm, actual: classical)
                }
                guard postQuantum == postQuantumAlgorithm else {
                    throw AsymmetricCryptographyError.algorithmMismatch(
                        expected: postQuantumAlgorithm,
                        actual: postQuantum
                    )
                }
            }
        }
    }

    /// Stateless Hash-Based Digital Signature Algorithm (FIPS 205). Requires OpenSSL 3.5 or later at runtime.
    ///
    /// `s` parameter sets produce small signatures slowly; `f` parameter sets sign fast with larger signatures.
    enum SLHDSA {
        /// SLH-DSA-SHA2-128s.
        public enum SHA2_128s: AsymmetricAlgorithm {
            public static let displayName: String = "SLH-DSA-SHA2-128s"
        }

        /// SLH-DSA-SHA2-128f.
        public enum SHA2_128f: AsymmetricAlgorithm {
            public static let displayName: String = "SLH-DSA-SHA2-128f"
        }

        /// SLH-DSA-SHA2-192s.
        public enum SHA2_192s: AsymmetricAlgorithm {
            public static let displayName: String = "SLH-DSA-SHA2-192s"
        }

        /// SLH-DSA-SHA2-192f.
        public enum SHA2_192f: AsymmetricAlgorithm {
            public static let displayName: String = "SLH-DSA-SHA2-192f"
        }

        /// SLH-DSA-SHA2-256s.
        public enum SHA2_256s: AsymmetricAlgorithm {
            public static let displayName: String = "SLH-DSA-SHA2-256s"
        }

        /// SLH-DSA-SHA2-256f.
        public enum SHA2_256f: AsymmetricAlgorithm {
            public static let displayName: String = "SLH-DSA-SHA2-256f"
        }

        /// SLH-DSA-SHAKE-128s.
        public enum SHAKE_128s: AsymmetricAlgorithm {
            public static let displayName: String = "SLH-DSA-SHAKE-128s"
        }

        /// SLH-DSA-SHAKE-128f.
        public enum SHAKE_128f: AsymmetricAlgorithm {
            public static let displayName: String = "SLH-DSA-SHAKE-128f"
        }

        /// SLH-DSA-SHAKE-192s.
        public enum SHAKE_192s: AsymmetricAlgorithm {
            public static let displayName: String = "SLH-DSA-SHAKE-192s"
        }

        /// SLH-DSA-SHAKE-192f.
        public enum SHAKE_192f: AsymmetricAlgorithm {
            public static let displayName: String = "SLH-DSA-SHAKE-192f"
        }

        /// SLH-DSA-SHAKE-256s.
        public enum SHAKE_256s: AsymmetricAlgorithm {
            public static let displayName: String = "SLH-DSA-SHAKE-256s"
        }

        /// SLH-DSA-SHAKE-256f.
        public enum SHAKE_256f: AsymmetricAlgorithm {
            public static let displayName: String = "SLH-DSA-SHAKE-256f"
        }
    }
}

public extension AsymmetricCryptography {
    /// Every algorithm SwiftSFTP supports, whether or not the linked OpenSSL provides it (see
    /// ``AsymmetricAlgorithm/isAvailable``).
    static let allAlgorithms: [any AsymmetricAlgorithm.Type] = [
        EdDSA.Ed25519.self,
        EdDSA.Ed448.self,
        ECDSA.P256.self,
        ECDSA.P384.self,
        ECDSA.P521.self,
        RSA.self,
        MLDSA.MLDSA44.self,
        MLDSA.MLDSA65.self,
        MLDSA.MLDSA87.self,
        Composite.MLDSA44Ed25519.self,
        SLHDSA.SHA2_128s.self,
        SLHDSA.SHA2_128f.self,
        SLHDSA.SHA2_192s.self,
        SLHDSA.SHA2_192f.self,
        SLHDSA.SHA2_256s.self,
        SLHDSA.SHA2_256f.self,
        SLHDSA.SHAKE_128s.self,
        SLHDSA.SHAKE_128f.self,
        SLHDSA.SHAKE_192s.self,
        SLHDSA.SHAKE_192f.self,
        SLHDSA.SHAKE_256s.self,
        SLHDSA.SHAKE_256f.self,
    ]
}

extension AsymmetricCryptography {
    /// The algorithm OpenSSH names `openSSHName`, or `nil` for other names, such as certificates and security keys.
    static func algorithm(openSSHName: String) -> any AsymmetricAlgorithm.Type? {
        allAlgorithms.first { $0.openSSHName == openSSHName }
    }
}

/// An ECDSA algorithm, over the NIST prime curve it is named after.
///
/// Each curve's OpenSSL and OpenSSH names live with the code that speaks those formats: ``openSSLGroupName`` in
/// `OpenSSL/OpenSSLKey.swift`, ``openSSHCurveName`` in `OpenSSH/OpenSSHKeyCodec.swift`.
protocol ECDSAAlgorithm: AsymmetricAlgorithm {
    /// The curve's OpenSSL group name (for example `P-256`).
    static var openSSLGroupName: String { get }

    /// The curve's OpenSSH name (for example `nistp256`), as it appears in ECDSA key blobs and type names.
    static var openSSHCurveName: String { get }
}
