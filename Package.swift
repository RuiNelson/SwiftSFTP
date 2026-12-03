// swift-tools-version: 6.4
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

// swiftformat:disable reflowComments
// BEGIN OPENSSL SOURCE MANIFEST
// OpenSSL source manifest SHA-256: ccb843bc59d407f3e5630703f0d56bc1fde88e1f3b7abcf69f6d9a3a63bff2b4
let opensslSourcePaths: [String] = [
    "crypto",
    "providers",
    "ssl",
]
let opensslExcludedPaths: [String] = [
    "crypto/LPdir_nyi.inc",
    "crypto/LPdir_unix.inc",
    "crypto/LPdir_vms.inc",
    "crypto/LPdir_win.inc",
    "crypto/LPdir_win32.inc",
    "crypto/bn/bn_asm.inc",
    "crypto/des/ncbc_enc.inc",
    "crypto/ec/curve448/arch_32/arch_intrinsics.inc",
    "crypto/ec/curve448/arch_64/arch_intrinsics.inc",
    "crypto/ml_dsa/asm/mldsa_ppc_macros_asm.inc",
    "crypto/ml_dsa/ml_dsa_sample_hw_x86_64.inc",
    "crypto/ml_kem/asm/mlkem_ppc_macros_asm.inc",
    "private/crypto/md32_common.inc",
    "private/internal/qlog_events.inc",
    "providers/decoders.inc",
    "providers/encoders.inc",
    "providers/implementations/asymciphers/rsa_enc.inc",
    "providers/implementations/asymciphers/sm2_enc.inc",
    "providers/implementations/ciphers/cipher_aes_cbc_hmac_sha.inc",
    "providers/implementations/ciphers/cipher_aes_cbc_hmac_sha_etm.inc",
    "providers/implementations/ciphers/cipher_aes_gcm_siv.inc",
    "providers/implementations/ciphers/cipher_aes_ocb.inc",
    "providers/implementations/ciphers/cipher_aes_siv.inc",
    "providers/implementations/ciphers/cipher_aes_wrp.inc",
    "providers/implementations/ciphers/cipher_aes_xts.inc",
    "providers/implementations/ciphers/cipher_camellia_hw_t4.inc",
    "providers/implementations/ciphers/cipher_chacha20.inc",
    "providers/implementations/ciphers/cipher_chacha20_poly1305.inc",
    "providers/implementations/ciphers/cipher_cts.inc",
    "providers/implementations/ciphers/cipher_des.inc",
    "providers/implementations/ciphers/cipher_null.inc",
    "providers/implementations/ciphers/cipher_rc2.inc",
    "providers/implementations/ciphers/cipher_rc4_hmac_md5.inc",
    "providers/implementations/ciphers/cipher_rc5.inc",
    "providers/implementations/ciphers/cipher_sm4_ccm_hw_rv64i.inc",
    "providers/implementations/ciphers/cipher_sm4_ccm_hw_x86_64.inc",
    "providers/implementations/ciphers/cipher_sm4_gcm_hw_rv64i.inc",
    "providers/implementations/ciphers/cipher_sm4_gcm_hw_x86_64.inc",
    "providers/implementations/ciphers/cipher_sm4_hw_rv64i.inc",
    "providers/implementations/ciphers/cipher_sm4_hw_x86_64.inc",
    "providers/implementations/ciphers/cipher_sm4_xts.inc",
    "providers/implementations/ciphers/cipher_sm4_xts_hw_rv64i.inc",
    "providers/implementations/ciphers/cipher_sm4_xts_hw_x86_64.inc",
    "providers/implementations/ciphers/cipher_tdes.inc",
    "providers/implementations/ciphers/ciphercommon.inc",
    "providers/implementations/ciphers/ciphercommon_ccm.inc",
    "providers/implementations/ciphers/ciphercommon_gcm.inc",
    "providers/implementations/digests/blake2_prov.inc",
    "providers/implementations/digests/cshake_prov.inc",
    "providers/implementations/digests/digestcommon.inc",
    "providers/implementations/digests/mdc2_prov.inc",
    "providers/implementations/digests/ml_dsa_mu_prov.inc",
    "providers/implementations/digests/sha2_prov.inc",
    "providers/implementations/digests/sha3_prov.inc",
    "providers/implementations/encode_decode/decode_der2key.inc",
    "providers/implementations/encode_decode/decode_epki2pki.inc",
    "providers/implementations/encode_decode/decode_pem2der.inc",
    "providers/implementations/encode_decode/decode_pvk2key.inc",
    "providers/implementations/encode_decode/decode_spki2typespki.inc",
    "providers/implementations/encode_decode/encode_key2any.inc",
    "providers/implementations/encode_decode/encode_key2ms.inc",
    "providers/implementations/exchange/dh_exch.inc",
    "providers/implementations/exchange/ecdh_exch.inc",
    "providers/implementations/exchange/ecx_exch.inc",
    "providers/implementations/include/prov/blake2_params.inc",
    "providers/implementations/kdfs/argon2.inc",
    "providers/implementations/kdfs/hkdf.inc",
    "providers/implementations/kdfs/hmacdrbg_kdf.inc",
    "providers/implementations/kdfs/ikev2kdf.inc",
    "providers/implementations/kdfs/kbkdf.inc",
    "providers/implementations/kdfs/krb5kdf.inc",
    "providers/implementations/kdfs/pbkdf1.inc",
    "providers/implementations/kdfs/pbkdf2.inc",
    "providers/implementations/kdfs/pkcs12kdf.inc",
    "providers/implementations/kdfs/pvkkdf.inc",
    "providers/implementations/kdfs/scrypt.inc",
    "providers/implementations/kdfs/snmpkdf.inc",
    "providers/implementations/kdfs/srtpkdf.inc",
    "providers/implementations/kdfs/sshkdf.inc",
    "providers/implementations/kdfs/sskdf.inc",
    "providers/implementations/kdfs/tls1_prf.inc",
    "providers/implementations/kdfs/x942kdf.inc",
    "providers/implementations/kdfs/x963kdf.inc",
    "providers/implementations/kem/ec_kem.inc",
    "providers/implementations/kem/ecx_kem.inc",
    "providers/implementations/kem/ml_kem_kem.inc",
    "providers/implementations/kem/mlx_kem.inc",
    "providers/implementations/kem/rsa_kem.inc",
    "providers/implementations/keymgmt/dh_kmgmt.inc",
    "providers/implementations/keymgmt/dsa_kmgmt.inc",
    "providers/implementations/keymgmt/ecx_kmgmt.inc",
    "providers/implementations/keymgmt/keymgmtcommon.inc",
    "providers/implementations/keymgmt/lms_kmgmt.inc",
    "providers/implementations/keymgmt/mac_legacy_kmgmt.inc",
    "providers/implementations/keymgmt/ml_dsa_kmgmt.inc",
    "providers/implementations/keymgmt/ml_kem_kmgmt.inc",
    "providers/implementations/keymgmt/mlx_kmgmt.inc",
    "providers/implementations/keymgmt/slh_dsa_kmgmt.inc",
    "providers/implementations/keymgmt/template_kmgmt.inc",
    "providers/implementations/macs/blake2_mac_impl.inc",
    "providers/implementations/macs/cmac_prov.inc",
    "providers/implementations/macs/gmac_prov.inc",
    "providers/implementations/macs/hmac_prov.inc",
    "providers/implementations/macs/kmac_prov.inc",
    "providers/implementations/macs/poly1305_prov.inc",
    "providers/implementations/macs/siphash_prov.inc",
    "providers/implementations/rands/drbg_ctr.inc",
    "providers/implementations/rands/drbg_hash.inc",
    "providers/implementations/rands/drbg_hmac.inc",
    "providers/implementations/rands/fips_crng_test.inc",
    "providers/implementations/rands/seed_src.inc",
    "providers/implementations/rands/seed_src_jitter.inc",
    "providers/implementations/rands/test_rng.inc",
    "providers/implementations/signature/dsa_sig.inc",
    "providers/implementations/signature/ecdsa_sig.inc",
    "providers/implementations/signature/eddsa_sig.inc",
    "providers/implementations/signature/lms_signature.inc",
    "providers/implementations/signature/mac_legacy_sig.inc",
    "providers/implementations/signature/ml_dsa_sig.inc",
    "providers/implementations/signature/rsa_sig.inc",
    "providers/implementations/signature/slh_dsa_sig.inc",
    "providers/implementations/signature/sm2_sig.inc",
    "providers/implementations/skeymgmt/generic.inc",
    "providers/implementations/storemgmt/file_store.inc",
    "providers/implementations/storemgmt/file_store_any2obj.inc",
    "providers/implementations/storemgmt/winstore_store.inc",
    "providers/stores.inc",
]
// END OPENSSL SOURCE MANIFEST
// swiftformat:enable reflowComments

// Every platform with a POSIX socket and libc API. Windows is the one that is not: it uses Winsock and has no system
// zlib.
let posixPlatforms: [Platform] = [
    .macOS,
    .iOS,
    .tvOS,
    .watchOS,
    .visionOS,
    .macCatalyst,
    .driverKit,
    .linux,
    .android,
    .openbsd,
    .wasi,
]
let windowsPlatforms: [Platform] = [.windows]

// Prepared in the pinned SwiftSFTP-OpenSSL submodule. SwiftPM compiles these portable C sources for the destination: no
// binary targets or build-time tools.
let opensslTarget = Target.target(
    name: "OpenSSLCrypto",
    path: "Vendor/SwiftSFTP-OpenSSL/Sources/OpenSSLCrypto",
    exclude: ["LICENSE.txt", "UPSTREAM.json"] + opensslExcludedPaths,
    sources: opensslSourcePaths,
    publicHeadersPath: "include",
    cSettings: [
        // Keep upstream implicit conversions quiet without changing consumers' diagnostics.
        .disableWarning("conversion"),
        .disableWarning("double-promotion"),
        .headerSearchPath("."),
        .headerSearchPath("private"),
        .headerSearchPath("crypto"),
        .headerSearchPath("crypto/modes"),
        .headerSearchPath("providers/common/include"),
        .headerSearchPath("providers/implementations/include"),
        .headerSearchPath("providers/fips/include"),
        .define("OPENSSL_BUILDING_OPENSSL"),
        .define("OPENSSLDIR", to: "\"\""),
        .define("MODULESDIR", to: "\"\""),
        .define("NDEBUG"),
        .define("_GNU_SOURCE", .when(platforms: [.linux, .android])),
        .define("OPENSSL_APPLE_CRYPTO_RANDOM", .when(platforms: [.macOS, .iOS, .tvOS, .watchOS, .visionOS])),
        // Windows 10 or later: OpenSSL then seeds from BCryptGenRandom.
        .define("_WIN32_WINNT", to: "0x0A00", .when(platforms: windowsPlatforms)),
        .define("_CRT_SECURE_NO_WARNINGS", .when(platforms: windowsPlatforms)),
        // What OpenSSL's own Configure passes on Windows. Without WIN32_LEAN_AND_MEAN, <windows.h> pulls in the old
        // <winsock.h> before e_winsock.h includes <winsock2.h>, and every type they share is redefined.
        .define("WIN32_LEAN_AND_MEAN", .when(platforms: windowsPlatforms)),
        .define("_WINSOCK_DEPRECATED_NO_WARNINGS", .when(platforms: windowsPlatforms)),
        .define("UNICODE", .when(platforms: windowsPlatforms)),
        .define("_UNICODE", .when(platforms: windowsPlatforms)),
    ],
    linkerSettings: [
        .linkedLibrary("pthread", .when(platforms: [.linux])),
        .linkedLibrary("ws2_32", .when(platforms: windowsPlatforms)),
        .linkedLibrary("crypt32", .when(platforms: windowsPlatforms)),
        .linkedLibrary("advapi32", .when(platforms: windowsPlatforms)),
        .linkedLibrary("user32", .when(platforms: windowsPlatforms)),
        .linkedLibrary("bcrypt", .when(platforms: windowsPlatforms)),
    ]
)

// libssh2 and the zlib it uses on Windows come from the pinned SwiftSFTP-libssh2 submodule, which keeps unmodified
// copies of both in Vendorized/ and SwiftSFTP's changes in Sources/libssh2. Paths below are relative to the submodule,
// the libssh2 target's root.
let libssh2PackagePath = "Vendor/SwiftSFTP-libssh2"

let libssh2ExcludedPaths = [
    // The submodule's own package, tests and tools, and the zlib target.
    "Sources/zlib",
    "Tests",
    "Scripts",
    "Vendorized/zlib",
    "Vendorized/UPSTREAM.json",
    "Vendorized/libssh2/.github",
    "Vendorized/libssh2/cmake",
    "Vendorized/libssh2/docs",
    "Vendorized/libssh2/example",
    "Vendorized/libssh2/m4",
    "Vendorized/libssh2/os400",
    "Vendorized/libssh2/tests",
    "Vendorized/libssh2/vms",
    "Vendorized/libssh2/CMakeLists.txt",
    "Vendorized/libssh2/Makefile.am",
    "Vendorized/libssh2/REUSE.toml",
    "Vendorized/libssh2/appveyor.sh",
    "Vendorized/libssh2/configure.ac",
    "Vendorized/libssh2/libssh2.pc.in",
    "Vendorized/libssh2/src/Makefile.am",
    "Vendorized/libssh2/src/Makefile.inc",
    "Vendorized/libssh2/src/libssh2.rc",
    "Vendorized/libssh2/src/libssh2_config_cmake.h.in",
]

let libssh2Sources = [
    "Sources/libssh2/server_sign_algorithms.c",
    "Sources/libssh2/sftp.c",
    "Sources/libssh2/swiftsftp_bcrypt_pbkdf.c",
    "Sources/libssh2/transport.c",
    "Vendorized/libssh2/src/agent.c",
    "Vendorized/libssh2/src/bcrypt_pbkdf.c",
    "Vendorized/libssh2/src/chacha.c",
    "Vendorized/libssh2/src/channel.c",
    "Vendorized/libssh2/src/cipher-chachapoly.c",
    "Vendorized/libssh2/src/comp.c",
    "Vendorized/libssh2/src/crypt.c",
    "Vendorized/libssh2/src/global.c",
    "Vendorized/libssh2/src/hostkey.c",
    "Vendorized/libssh2/src/keepalive.c",
    "Vendorized/libssh2/src/kex.c",
    "Vendorized/libssh2/src/knownhost.c",
    "Vendorized/libssh2/src/libgcrypt.c",
    "Vendorized/libssh2/src/mac.c",
    "Vendorized/libssh2/src/mbedtls.c",
    "Vendorized/libssh2/src/misc.c",
    "Vendorized/libssh2/src/openssl.c",
    "Vendorized/libssh2/src/os400qc3.c",
    "Vendorized/libssh2/src/packet.c",
    "Vendorized/libssh2/src/pem.c",
    "Vendorized/libssh2/src/poly1305.c",
    "Vendorized/libssh2/src/publickey.c",
    "Vendorized/libssh2/src/scp.c",
    "Vendorized/libssh2/src/session.c",
    "Vendorized/libssh2/src/userauth.c",
    "Vendorized/libssh2/src/userauth_kbd_packet.c",
    "Vendorized/libssh2/src/version.c",
    "Vendorized/libssh2/src/wincng.c",
]

// Opt-in trait for the methods libssh2 no longer builds by default (see the deprecation notices in its RELEASE-NOTES):
// SHA-1 key exchange, ssh-rsa and ssh-dss host keys, SHA-1, MD5 and RIPEMD-160 MACs, MD5-encrypted PEM keys, and the
// 3DES, Blowfish, RC4 and CAST ciphers. Only for clients that must reach servers too old for anything else.
let legacyAlgorithmsTrait = "LegacyAlgorithms"

let legacyAlgorithmDefines = [
    "LIBSSH2_RSA_SHA1_ENABLE",
    "LIBSSH2_KEX_SHA1_ENABLE",
    "LIBSSH2_DSA_ENABLE",
    "LIBSSH2_HMAC_SHA1_ENABLE",
    "LIBSSH2_MD5_ENABLE",
    "LIBSSH2_MD5_PEM_ENABLE",
    "LIBSSH2_3DES_ENABLE",
    "LIBSSH2_HMAC_RIPEMD_ENABLE",
    "LIBSSH2_BLOWFISH_ENABLE",
    "LIBSSH2_RC4_ENABLE",
    "LIBSSH2_CAST_ENABLE",
]

let libssh2CSettings: [CSetting] = [
    .headerSearchPath("Vendorized/libssh2/include"),
    .headerSearchPath("Vendorized/libssh2/src"),
    // Select our qualified backend before another SDK's openssl/ headers.
    .headerSearchPath("Sources/libssh2/openssl"),
    .define("HAVE_CONFIG_H"),
    .define("HAVE_INTTYPES_H"),
    .define("HAVE_SELECT"),
    .define("HAVE_SNPRINTF"),
    .define("LIBSSH2_OPENSSL"),
    // Without POSIX headers or fcntl(): Windows has none of them, and libssh2 falls back to Winsock and its own
    // gettimeofday().
    .define("HAVE_GETTIMEOFDAY", .when(platforms: posixPlatforms)),
    .define("HAVE_O_NONBLOCK", .when(platforms: posixPlatforms)),
    .define("HAVE_SYS_SOCKET_H", .when(platforms: posixPlatforms)),
    .define("HAVE_SYS_TIME_H", .when(platforms: posixPlatforms)),
    .define("HAVE_SYS_UIO_H", .when(platforms: posixPlatforms)),
    .define("HAVE_UNISTD_H", .when(platforms: posixPlatforms)),
    // SSH compression: the system's zlib everywhere but Windows, which uses the vendored one.
    .define("LIBSSH2_HAVE_ZLIB"),
    .define("_CRT_SECURE_NO_WARNINGS", .when(platforms: windowsPlatforms)),
    .define("_WINSOCK_DEPRECATED_NO_WARNINGS", .when(platforms: windowsPlatforms)),
] + legacyAlgorithmDefines.map { .define($0, .when(traits: [legacyAlgorithmsTrait])) }

// zlib, compiled from the SwiftSFTP-libssh2 submodule's Vendorized/zlib where the system has none (Windows). The
// sources are one-line forwarders into that unmodified copy, and zlib.h and zconf.h are forwarded the same way, because
// zlib has no include directory of its own. libssh2 builds it only on Windows; the other platforms link the system's
// zlib.
let zlibTarget = Target.target(
    name: "SwiftSFTPZlib",
    path: "\(libssh2PackagePath)/Sources/zlib",
    publicHeadersPath: "include",
    cSettings: [
        .define("_CRT_SECURE_NO_WARNINGS", .when(platforms: windowsPlatforms)),
        .define("_CRT_NONSTDC_NO_DEPRECATE", .when(platforms: windowsPlatforms)),
    ]
)

let libssh2Target = Target.target(
    name: "libssh2",
    dependencies: [
        "OpenSSLCrypto",
        .target(name: "SwiftSFTPZlib", condition: .when(platforms: windowsPlatforms)),
    ],
    path: libssh2PackagePath,
    exclude: libssh2ExcludedPaths,
    sources: libssh2Sources,
    publicHeadersPath: "Sources/libssh2/include",
    cSettings: libssh2CSettings,
    linkerSettings: [
        .linkedLibrary("z", .when(platforms: posixPlatforms)),
        .linkedLibrary("ws2_32", .when(platforms: windowsPlatforms)),
    ]
)

let swiftSFTPTarget = Target.target(
    name: "SwiftSFTP",
    dependencies: [
        "libssh2",
        "OpenSSLCrypto",
        .product(name: "PathWorks", package: "PathWorks"),
    ],
    resources: [.copy("PrivacyInfo.xcprivacy")],
    linkerSettings: [.linkedLibrary("ws2_32", .when(platforms: windowsPlatforms))]
)

let swiftSFTPTestsTarget = Target.testTarget(
    name: "SwiftSFTPTests",
    dependencies: ["SwiftSFTP", "SwiftSFTPAVFoundation", "SwiftSFTPEXIFKit", "libssh2", "OpenSSLCrypto"]
)

let swiftSFTPAVFoundationTarget = Target.target(
    name: "SwiftSFTPAVFoundation",
    dependencies: [
        "SwiftSFTP",
        .product(name: "PathWorks", package: "PathWorks"),
    ]
)

let swiftSFTPAVFoundationTestsTarget = Target.testTarget(
    name: "SwiftSFTPAVFoundationTests",
    dependencies: ["SwiftSFTP", "SwiftSFTPAVFoundation"]
)

// Opt-in trait for the EXIFKit integration. While it is disabled, SwiftPM neither resolves nor fetches EXIFKit, and the
// SwiftSFTPEXIFKit module is empty.
let exifKitTrait = "EXIFKit"

let swiftSFTPEXIFKitTarget = Target.target(
    name: "SwiftSFTPEXIFKit",
    dependencies: [
        "SwiftSFTP",
        .product(name: "PathWorks", package: "PathWorks"),
        .product(name: "EXIFKit", package: "EXIFKit", condition: .when(traits: [exifKitTrait])),
    ]
)

let swiftSFTPEXIFKitTestsTarget = Target.testTarget(
    name: "SwiftSFTPEXIFKitTests",
    dependencies: ["SwiftSFTP", "SwiftSFTPEXIFKit"]
)

let package = Package(
    name: "SwiftSFTP",
    platforms: [
        .macOS(.v12),
        .iOS(.v15),
        .visionOS(.v1),
        .watchOS(.v9),
        .tvOS(.v15),
        .macCatalyst(.v15),
        .custom("android", versionString: "28"),
    ],
    products: [
        .library(
            name: "SwiftSFTP",
            // OpenSSL is compiled into SwiftSFTP with SDK-private C symbols. Keeping the product dynamic also maintains
            // the existing delivery contract.
            type: .dynamic,
            targets: ["SwiftSFTP"]
        ),
        .library(
            name: "SwiftSFTPStatic",
            // Consumers sharing static dependencies (for example PathWorks) need one final link step to avoid duplicate
            // library code.
            type: .static,
            targets: ["SwiftSFTP"]
        ),
        .library(
            name: "SwiftSFTPAVFoundation",
            type: .dynamic,
            // Supply both modules through one product: linking the SwiftSFTP target through two dynamic products
            // duplicates its code in Xcode's build graph.
            targets: ["SwiftSFTP", "SwiftSFTPAVFoundation"]
        ),
        .library(
            name: "SwiftSFTPEXIFKit",
            type: .dynamic,
            // Like SwiftSFTPAVFoundation, one product supplies both modules. EXIFKit is linked in and re-exported, so
            // consumers do not add its product again and link a second copy.
            targets: ["SwiftSFTP", "SwiftSFTPEXIFKit"]
        ),
    ],
    traits: [
        .trait(
            name: exifKitTrait,
            description: "Adds EXIF metadata access over SFTP to the SwiftSFTPEXIFKit product, through EXIFKit."
        ),
        .trait(
            name: legacyAlgorithmsTrait,
            description: "Builds libssh2 with the SHA-1, DSA, MD5, 3DES and other legacy methods it disables by default."
        ),
        // Disabled by default, so consumers of the core products never resolve EXIFKit or offer legacy algorithms.
        .default(enabledTraits: []),
    ],
    dependencies: [
        .package(url: "https://github.com/RuiNelson/PathWorks.git", .upToNextMajor(from: "2.1.0")),
        .package(url: "https://github.com/RuiNelson/EXIFKit.git", .upToNextMajor(from: "0.4.0")),
    ],
    targets: [
        opensslTarget,
        zlibTarget,
        libssh2Target,
        swiftSFTPTarget,
        swiftSFTPAVFoundationTarget,
        swiftSFTPEXIFKitTarget,
        swiftSFTPTestsTarget,
        swiftSFTPAVFoundationTestsTarget,
        swiftSFTPEXIFKitTestsTarget,
    ],
    swiftLanguageModes: [.v6]
)
