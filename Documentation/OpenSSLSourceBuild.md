# OpenSSL source builds

SwiftSFTP ships source code only. `OpenSSLCrypto` is a native SwiftPM C target built
from `Vendor/SwiftSFTP-OpenSSL/Sources/OpenSSLCrypto/`, and libssh2 is compiled from its pinned submodule.
The OpenSSL snapshot and its preparation scripts live in the separate public
[SwiftSFTP-OpenSSL](https://github.com/RuiNelson/SwiftSFTP-OpenSSL) repository, included here as a submodule.
There are no binary targets, packaged XCFrameworks, or separate OpenSSL dylibs. The
dynamic SwiftSFTP product contains libcrypto and is signed by the consuming app's
normal build. No SDK distributor signing certificate is needed.

## Configuration

The snapshot is prepared from the exact stable release in the companion repository's
`Vendor/openssl` submodule, with its
revision, options, file hashes, and license recorded beside the sources. Preparation
uses OpenSSL's own Configure dependency graph and source generators in a temporary
directory; it never edits the submodule. This includes the default and legacy
providers and the modern key algorithms supported by SwiftSFTP. The package needs
libcrypto only; it previously distributed an unused OpenSSLSSL XCFramework.

All consumers, including Linux and Android, now use the pinned OpenSSL version.
System OpenSSL development packages and Android-specific OpenSSL build scripts are
no longer required. This makes algorithm support consistent across platforms.

The configuration uses portable C (`no-asm`) and selects the bignum word size at
compile time, including watchOS arm64_32. It supports the destination SDK and CPU
without maintaining prebuilt slices. The first build takes longer, and portable C
can be slower than architecture-specific assembly, particularly for encryption and
hashing. Previous transfer benchmarks were measured with the old binary builds and
are not performance results for this configuration.

## Algorithms that are left out

Only what SwiftSFTP and libssh2 use is built, which takes about a sixth of the sources out of the build and about a
tenth out of the binary. Left out: ARIA, Camellia, SEED, IDEA, RC2, RC5, MD2, MD4, MDC2, Whirlpool, SM2, SM3, SM4, OCB
and SIV; TLS, DTLS, QUIC, SRP, PSK, SRTP, SCTP, OCSP, CMS, CT, TS, CMP, HTTP, compression, sockets and engines; the
key derivation functions of Argon2, KBKDF, Kerberos, IKEv2, SNMP, SRTP, PVK, X9.42 and X9.63; and binary-field curves.
Kept: AES, ChaCha20-Poly1305, SHA-1, SHA-2 and SHA-3, RSA, DSA, EC, X25519, Ed25519, Ed448, ML-KEM, ML-DSA, SLH-DSA,
DH, scrypt and PBKDF2, and the legacy provider's 3DES, Blowfish, CAST, RC4, MD5 and RIPEMD-160, which the
`LegacyAlgorithms` trait and old key files need. The list is `OPTIONS` in `Scripts/generate-openssl-sources.py`, with
the reason for each group. To bring an algorithm back, remove its `no-` option and regenerate; `Configure` then adds
its sources and, with assembly, its assembly.

Whether a name is available can be checked with `EVP_CIPHER_fetch`, `EVP_MD_fetch` and `EVP_MAC_fetch` from a test in
SwiftSFTP's own test target. Nothing in SwiftSFTP loads OpenSSL's legacy provider (`OSSL_PROVIDER_load`), so its
ciphers (Blowfish, CAST, RC4, single DES) are fetchable only in an application that loads it.

## Assembly (64-bit Arm and x86-64)

On Apple platforms (macOS, iOS, tvOS, visionOS, Mac Catalyst and their simulators) and on Linux and Android, OpenSSL's
own assembly is built instead of the portable C, for 64-bit Arm and for x86-64. The CPU's features are detected at run
time (`crypto/armcap.c`, `crypto/x86_64cpuid.S`), and a CPU without AES, PMULL, SHA, AVX or the like runs the plain
assembly or C code. Everything else keeps the portable C: Windows, watchOS arm64_32, 32-bit Arm and x86, the x32 ABI,
and other architectures.

SwiftPM cannot choose sources or defines by architecture, so the snapshot holds every variant and the preprocessor
picks one:

- `swiftsftp_asm.h` defines `SWIFTSFTP_OPENSSL_ARM64_ASM` and `SWIFTSFTP_OPENSSL_X86_64_ASM` for exactly the
  destinations above, 1 or 0. The conditions are also in `configuration.h`, which leaves `OPENSSL_NO_ASM` undefined
  there and defines it everywhere else.
- Each `.S` file holds the Mach-O output of OpenSSL's perlasm and its ELF output, selected by `__APPLE__`, inside
  `#if SWIFTSFTP_OPENSSL_<ARCHITECTURE>_ASM`. OpenSSL names the x86-64 files `.s`; the snapshot renames them `.S` so
  that the preprocessor reads them. Both outputs come from `Configure` targets (`darwin64-arm64-cc` and
  `linux-aarch64`, `darwin64-x86_64-cc` and `linux-x86_64`) that the generator runs. It stops if the assembly source
  lists of the two object formats differ.
- The macros that select the assembly (`OPENSSL_CPUID_OBJ`, `AES_ASM`, `SHA256_ASM`, `X25519_ASM` and the others) are
  defined at the top of every C source under the condition of their architecture. A C source that not every variant
  builds (`armcap.c` and `ecp_nistz256.c` with the assembly; `mem_clr.c`, `chacha_enc.c` and `keccak1600.c` without
  it) is empty in the others.
- The assembly obeys the symbol rules below. Its own symbols are hidden (`.private_extern` or `.hidden`), and the public
  functions it defines (`OPENSSL_cleanse`, `CRYPTO_memcmp`, `AES_encrypt`, `RC4`, ...), like every reference to a
  public function, get the `SwiftSFTP_OpenSSL_` linker names the C headers use.
- Most x86-64 perlasm scripts run `$CC` to ask what its assembler supports, and write different code for the answer
  (with or without AVX-512 and IFMA, as instructions or as `.byte` encodings). The snapshot must not depend on the
  machine that generates it, so the generator runs `make` with a `CC` of its own (`FIXED_CC`) that always reports an
  assembler with every feature, and `--check` gives the same result on macOS and on Linux. clang, the assembler
  SwiftPM uses on every destination, supports all of it; the CPU's features are still checked at run time.
- On Mach-O the generator writes the one common symbol (`OPENSSL_ia32cap_P`) as a zero-filled definition. Apple's
  linker crashes in the partial link SwiftPM makes of a C target when an object with debug information holds a common
  symbol and code.
- SM2 P-256 assembly is left out of the 64-bit Arm variant, because SSH does not use it and `ECP_SM2P256_ASM` selects
  it. SM3 and SM4 stay: the C code of the stitched AES-CBC-HMAC assembly refers to their symbols whatever the macros
  say.

To check a change, build and test on Apple Silicon, build with `swift build --arch x86_64` and run an executable of the
result under Rosetta, and look at `nm -gU` of the built `libSwiftSFTP.dylib`: the only exports named after OpenSSL are
`SwiftSFTP_OpenSSL_*`. Assembling every `.S` with `clang -target` for the four Mach-O and ELF targets finds mistakes in
the flavours the host does not build. The ELF flavours are otherwise built only by Linux CI.

Dynamic provider loading and automatic loading of a system OpenSSL configuration
are disabled. Providers are built in; cryptographic operations do not depend on
files or libraries installed outside the app. OpenSSL async contexts are disabled,
as required on iOS; SwiftSFTP's Swift concurrency APIs are unaffected. Apple builds
use CommonCrypto's random generator for OS entropy.

The `OpenSSLCrypto` target uses SwiftPM's `.disableWarning("conversion")` and
`.disableWarning("double-promotion")` settings to suppress Clang's implicit-conversion
warnings, including integer narrowing, signedness, floating-point, boolean and enum
conversions, as well as promotion from `float` to `double`. Other warnings remain
enabled. Libssh2, SwiftSFTP and consuming applications keep their normal diagnostics.
These settings are available since Swift tools 6.2 and do not require warning pragmas
or unsafe SwiftPM compiler flags.

## Headers and symbol visibility

Public headers live under `SwiftSFTP_OpenSSL/`. Every canonical OpenSSL include in
the prepared C sources/headers is qualified to that tree, and the libssh2 adapter
is generated with the same qualification. This prevents an SDK with its own
`openssl/` headers from silently changing the declarations used for our build.

The prepared public headers assign SDK-private linker names with Clang's
`redefine_extname` pragma, preserving the existing C and Swift function names. Internal
symbols use hidden visibility; system library imports retain their normal visibility.
This also works when Swift Build partially links C targets before linking the final
product. OpenSSL is linked inside SwiftSFTP, and another SDK cannot replace its calls.
No unsafe compiler/linker flags
are needed in the package manifest. Keep the standalone crypto coexistence test:
the root test target alone does not verify a consumer's product linkage.

## Windows

The prepared OpenSSL sources build on Windows with the defines OpenSSL's own `Configure` passes there
(`WIN32_LEAN_AND_MEAN`, `UNICODE`, `_UNICODE`, `_WINSOCK_DEPRECATED_NO_WARNINGS`) and `_WIN32_WINNT=0x0A00`, so the
random generator seeds from `BCryptGenRandom`. `Package.swift` links `ws2_32`, `crypt32`, `advapi32`, `user32` and
`bcrypt`. libssh2 is built without its POSIX `HAVE_*` defines there, and its own Winsock code paths apply.

Windows has no system zlib. SSH compression is built from an unmodified copy of zlib (madler/zlib, a stable release
tag) in the pinned `Vendor/SwiftSFTP-libssh2` submodule, at `Vendor/zlib`, compiled as the `SwiftSFTPZlib` target:
its sources and its `zlib.h` and `zconf.h` are one-line forwarders in the submodule's `Sources/SwiftSFTPZlib`, because
zlib has no include directory. Only libssh2's Windows build depends on the target; the other platforms link the system's zlib.
zlib is updated in [SwiftSFTP-libssh2](https://github.com/RuiNelson/SwiftSFTP-libssh2); after moving the submodule
here, run `CompressionTests`.

## libssh2 changes

libssh2 is compiled from [RuiNelson/libssh2](https://github.com/RuiNelson/libssh2), a fork of upstream pinned in
`Vendor/SwiftSFTP-libssh2/Vendor/libssh2`. The changes SwiftSFTP needs are commits in the fork, each a small change to
upstream's files, with the upstream license preserved. SwiftPM compiles the fork's `src/` and `include/` as they are.
The sections below describe them; when taking a newer upstream, rebase the fork's commits onto it and drop any that
upstream has made unnecessary.

Upstream's incoming packet decompression already checks the remote endpoint's negotiated algorithm, so
server-to-client compression works independently of the client-to-server preference.
`Tests/SwiftSFTPTests/SFTPClient/Compression.swift` exercises preference order, all four directional combinations,
file transfers, and fork inheritance against the Docker test server.

### Package-qualified OpenSSL headers

With `LIBSSH2_SWIFTSFTP_OPENSSL` defined, the fork's `src/openssl.h` includes OpenSSL as `<SwiftSFTP_OpenSSL/...>`
instead of `<openssl/...>`, so another `openssl/` tree earlier in the search path (Xcode's shared include directory can
contain one) is never used. Builds without the define are unchanged.
`Tests/Packaging/CryptoIsolation/check-header-isolation.sh` checks it.

### SwiftSFTP accessors

`include/libssh2_swiftsftp.h` and `src/swiftsftp.c` add two functions that upstream keeps internal:
`libssh2_session_server_sign_algorithms()` returns the RFC 8308 `server-sig-algs` list, used to choose among several
user keys, and `libssh2_swiftsftp_bcrypt_pbkdf()` derives the key of passphrase-protected OpenSSH private keys, which
OpenSSL cannot. `include/module.modulemap` exposes them in the `libssh2` module with the SFTP and public key headers.

### Interrupted sends during teardown

`src/transport.c` clears a pending outgoing packet when retrying it fails with a fatal socket-send error. Upstream
retains that packet, so every call with a different packet returns `EAGAIN` before touching the socket, including the
channel-close calls needed to free the session.

After shutting down the socket, `SFTPClient` re-enters an interrupted write once. The fatal send releases the pending
transport packet; the normal handle, SFTP, and session cleanup paths can then free their resources locally. A short
timeout alone would return without freeing them. `WriteAheadTests.closeWithHalfSentPacket` keeps the peer blocked
throughout cancellation and teardown and checks that closing succeeds within its budget, including when
`operationsTimeOut` is infinite.

### Waiting while a packet is half sent (Windows)

On Windows, `src/transport.c` also makes a pending packet that the socket will not take wait for the socket to take
data and nothing else. Upstream leaves libssh2's inbound wait bit set from an earlier read that ended in EAGAIN, and
clears it only on the next read. While a packet is half sent nothing reads, so any unread server data (an SFTP status, a
window adjustment) made the wait return at once and a blocking call spun until its timeout. The change is inside
`#ifdef _WIN32`, so the other platforms keep upstream's behaviour.
`WriteAheadTests.halfSentPacketTimesOutWithoutSpinning` measures it, and `SWIFTSFTP_SPIN_PROBE=1` prints the wait
directions, the unread bytes and the socket's readiness around its timed call.

### Known-host checks with raw keys

Upstream's `knownhost_check()` compares keys with `memcmp()` and the key length since libssh2 commit 44cd1c28, but
kept the raw key's length after converting a raw key to base64. Every check with `LIBSSH2_KNOWNHOST_KEYENC_RAW`, the
form `SFTPClient` uses for the server's host key, then reported a mismatch. The fork's `src/knownhost.c` compares at the
base64 length. The known-host tests in `Tests/SwiftSFTPTests/SFTPClient/HostkeyAndAuth.swift` cover it.

### Per-handle SFTP read state

Upstream, `sftp_read()` keeps the state of an interrupted call in the SFTP session, shared by every handle. A read
that is cancelled or times out while waiting for responses leaves that state mid-call, and `libssh2_sftp_seek64()` does
not reset it. The next read on a handle with nothing in flight then failed with `sftp_read() internal error`. That
handle is either the same one after a seek or another handle of the client. The fork's `src/sftp.c` and `src/sftp.h`
keep the state in each file handle and reset it when a seek discards the pending requests.
`Tests/SwiftSFTPTests/SFTPClient/AbandonedRead.swift` cancels or times out a read on a stalled connection, then reads
after a seek, on another handle, and on the same handle from its position.

## Updating the pin

OpenSSL maintenance takes place in SwiftSFTP-OpenSSL. Its daily GitHub Actions workflow
opens one Issue when the official upstream publishes a newer stable release. It does
not update either repository automatically. A maintainer updates the OpenSSL pin,
regenerates the snapshot, runs that repository's CI and publishes the verified commit.
See the [companion repository's maintenance instructions](https://github.com/RuiNelson/SwiftSFTP-OpenSSL#updating-openssl).

Then update this repository:

1. Fetch the verified SwiftSFTP-OpenSSL commit and check it out in
   `Vendor/SwiftSFTP-OpenSSL`. Keep the submodule pinned to a commit; consumer builds
   never follow the current upstream branch.
2. Initialize the nested OpenSSL checkout and refresh the parent manifest fingerprint:

   ```sh
   git -C Vendor/SwiftSFTP-OpenSSL submodule update --init --checkout Vendor/openssl
   python3 Scripts/update-openssl-manifest.py
   ```

   SwiftPM evaluates remote Git manifests before materializing their source tree.
   The helper copies the generated source directories and exclusions into
   `Package.swift`, so it can be evaluated without reading the submodule's files.
   Its SHA-256 stamp identifies the snapshot. Commit this manifest block and the
   submodule pin together.
3. libssh2 is maintained in [SwiftSFTP-libssh2](https://github.com/RuiNelson/SwiftSFTP-libssh2), which pins the
   [RuiNelson/libssh2](https://github.com/RuiNelson/libssh2) fork with the changes described above in its
   `Vendor/libssh2`, and zlib in its `Vendor/zlib`. To take a new version, check out the verified commit in
   `Vendor/SwiftSFTP-libssh2` and run `git submodule update --init --recursive`. If its target settings changed,
   copy them into this `Package.swift`.
4. Verify the prepared files and build/test both the library and consumer:

   ```sh
   python3 Vendor/SwiftSFTP-OpenSSL/Scripts/generate-openssl-sources.py --check
   python3 Scripts/update-openssl-manifest.py --check
   bash Tests/Packaging/CryptoIsolation/check-header-isolation.sh
   swift build --scratch-path /private/tmp/SwiftSFTP-source-build
   swift test --scratch-path /private/tmp/SwiftSFTP-source-test
   swift test --package-path Tests/Packaging/CryptoIsolation --scratch-path /private/tmp/SwiftSFTP-source-consumer
   ```

5. Check iOS and the other supported Apple destinations as well as Linux/Android CI.
   Review changes to configuration, dependency graphs and privacy API usage. The
   privacy manifest declares file metadata use for app-container and user-selected
   files (`C617.1`, `3B52.1`) and elapsed-time/timer calculations (`35F9.1`); it declares
   no SDK tracking or developer-controlled data collection.

Check out all submodules recursively in CI and manual clones. SwiftPM also initializes
nested submodules when fetching this package as a Git dependency. Package users compile
the committed prepared sources; generation is not part of their build and needs no
plugin approval, Perl or Make.
The companion repository's original OpenSSL submodule uses `update = none`, so consumers
fetch the prepared files only. Initialize that upstream checkout explicitly for source
verification as shown above; its unrelated upstream test submodules are not needed.
