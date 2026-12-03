# Crypto coexistence regression tests

The consumers in this directory are independent packages. They exercise the public
SwiftSFTP product as an application would; adding tests to SwiftSFTP's own test target
would bypass the product linkage boundary.

## Foreign headers and symbols (macOS, no server required)

From the repository root:

```sh
python3 Vendor/SwiftSFTP-libssh2/Scripts/generate-libssh2-backend.py --check
bash Tests/Packaging/CryptoIsolation/check-header-isolation.sh
swift test --package-path Tests/Packaging/CryptoIsolation --scratch-path /private/tmp/swiftsftp-crypto-isolation
```

The header check compiles the vendored OpenSSL backend with a deliberately invalid
foreign `openssl/opensslv.h` **first** in the include search path. The libssh2
configuration must select our package-qualified adapter before canonical includes.

The consumer statically links a second C implementation of `EVP_PKEY_CTX_new_id`.
SwiftSFTP key generation must succeed without calling it. OpenSSL is compiled from C
sources with SDK-private public linker names and hidden internal symbols.
The standalone consumer runs in both Apple and Linux CI. It depends on the core product without the `EXIFKit` trait, so
CI also checks that its `Package.resolved` does not contain EXIFKit. The foreign-header shell
check uses the macOS SDK and runs in Apple CI.

## AVFoundation product (macOS, no server required)

```sh
swift test --package-path Tests/Packaging/AVFoundation --scratch-path /private/tmp/swiftsftp-avfoundation-consumer
```

This consumer depends on the `SwiftSFTPAVFoundation` product alone and imports both the core and media modules.
The product includes both modules in one dynamic library. Selecting the core target through two separate dynamic
products would duplicate SwiftSFTP and its dependencies in Xcode's build graph; the consumer catches packaging
regressions that the library's own test targets cannot detect.

## EXIFKit product (macOS and Linux, no server required)

```sh
swift test --package-path Tests/Packaging/EXIFKitConsumer --scratch-path /private/tmp/swiftsftp-exifkit-consumer
```

This consumer enables the `EXIFKit` trait and depends on the `SwiftSFTPEXIFKit` product alone, not on EXIFKit. It reads an image's metadata through the
adapter's public API and edits it with EXIFKit, checking that the product supplies the core and adapter modules and that
EXIFKit's API arrives through the adapter's re-export, so applications never link EXIFKit a second time. The directory is not named
`EXIFKit`: SwiftPM derives a root package's identity from its directory, and that name would collide with EXIFKit's.

## Official MEGA artifact (iOS 27)

`MEGACoexistence` consumes MEGA's official, checksum-pinned `libmega_25_12_12`
XCFramework. The URL/checksum are from the upstream MEGA iOS manifest; no binary
or headers are patched. From that package directory, choose an available iOS 27 simulator:

```sh
xcodebuild -scheme MEGACoexistence-Package \
  -destination 'platform=iOS Simulator,id=<simulator-UUID>' \
  -derivedDataPath /private/tmp/swiftsftp-mega-consumer \
  -parallel-testing-enabled NO test
```

The offline test alternates MEGA's SHA-256 of `abc` with SwiftSFTP Ed25519 generation
and private-to-public key round trips 20 times in one process. A bare library build
can hide both a wrong header selection and a wrong symbol provider; this test executes
the linked result.

The optional `sftpDownloadAndMEGACryptoWorkInOneProcess` test additionally logs in to
a read-only OpenSSH fixture on `127.0.0.1`, pins its host key, lists `/`, and reads
`/bytes.bin` in 32 KiB chunks while repeatedly invoking MEGA SHA-256. The complete
payload is hashed through MEGA and compared with the independent fixture hash.
It requires these test-process environment variables (in a test plan or xctestrun;
do not commit credentials):

- `SWIFTSFTP_MEGA_LIVE=1`
- `SFTP_TEST_PORT`, `SFTP_TEST_PASSWORD` (fixture user: `proof`)
- `SFTP_TEST_KEY` (OpenSSH `algorithm base64` host key)
- `SFTP_TEST_SHA256` (hex digest of `bytes(range(251)) * 8356 + b"END"`)

Without the opt-in, the network test is skipped. A live verification must report
**two passing tests with no skips**, not count the offline test alone as network proof.
The fixture has 2,097,359 bytes; writes/uploads and MEGA account access are not exercised.

## Why the generated adapter exists

Xcode puts its shared build-product `include/` directory ahead of private target `-I`
paths. Merely adding a private `openssl/` forwarding tree therefore still permits MEGA
headers to compile libssh2 against BoringSSL while the linker selects our OpenSSL.
`HAVE_CONFIG_H` is scoped to the libssh2 target. Its private configuration preloads
an exact copy of the pinned libssh2 backend with only its 13 OpenSSL include paths
qualified as `SwiftSFTP_OpenSSL/...`. The existing include guard prevents
the subsequent backend include from selecting foreign headers. The submodule is untouched.
The generator's `--check` detects a stale committed adapter.

The same source configuration is used on Apple, Linux, and Android. The dynamic
SwiftSFTP product contains OpenSSL; Xcode handles embedding for a normal SwiftPM
dependency. Platform-specific distribution and real-device checks remain separate
from these simulator and macOS regressions. MEGA's optional external binary is a test
dependency only; it is not part of SwiftSFTP's source distribution.
