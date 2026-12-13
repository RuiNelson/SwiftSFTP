# Cryptographic Utilities

Generate, convert, and validate SSH keys and host key entries, offline.

## Overview

SwiftSFTP includes OpenSSL-backed key utilities. They cover four tasks:

1. [Generating key pairs](doc:CryptographicUtilities#Generating-Key-Pairs) — create new keys and save them in OpenSSH, PKCS#8, PEM, or DER form,
   including [post-quantum composite keys](doc:CryptographicUtilities#Composite-post-quantum-keys).
2. [Deriving public keys from private keys](doc:CryptographicUtilities#Deriving-Public-Keys-from-Private-Keys) — the equivalent of
   `ssh-keygen -y`.
3. [Validating existing key pairs](doc:CryptographicUtilities#Validating-Existing-Key-Pairs) — check user authentication keys, and whether a
   private and a public key belong together.
4. [Validating host key entries](doc:CryptographicUtilities#Validating-Host-Key-Entries) — check `known_hosts` lines.

Everything here runs offline: no API contacts a server. A [reference](doc:CryptographicUtilities#Reference) of algorithms, formats, and errors
follows the four tasks.

The main types are:

| Type | Role |
|------|------|
| `AsymmetricCryptography` | One namespace per algorithm (`EdDSA.Ed25519`, `ECDSA.P256`, `RSA`, …), each able to generate keys. |
| `AsymmetricAlgorithm` | The protocol those algorithms conform to; a key's `algorithm` is one of them. |
| `CompositeAlgorithm` | An `AsymmetricAlgorithm` whose keys pair a traditional key with a post-quantum one, such as `Composite.MLDSA44Ed25519`. |
| `PrivateKey` | A private key of any supported algorithm, together with its `publicKey`. |
| `PublicKey` | A public key of any supported algorithm. |
| `AsymmetricKeyPair` | A `privateKey` and its `publicKey`, as returned by key generation. |
| `String.isValid_HostKey` | `Bool` check for `known_hosts` lines. |

## Generating Key Pairs

Pick an algorithm namespace and call `generateKeyPair()`. The result is an `AsymmetricKeyPair`; encode each half in
the format you need:

```swift
import SwiftSFTP

let pair = try AsymmetricCryptography.EdDSA.Ed25519.generateKeyPair()

let privateKeyFile = try pair.privateKey.encode(format: .openSSH, passphrase: "passphrase")
// "-----BEGIN OPENSSH PRIVATE KEY-----…"
let authorizedKey = try pair.publicKey.encode(format: .openSSH)
// "ssh-ed25519 AAAA…", ready for authorized_keys
```

### Choosing an algorithm

For SSH user authentication, generate one of the keys OpenSSH defines:

| Namespace | Notes |
|-----------|-------|
| `AsymmetricCryptography.EdDSA.Ed25519` | Recommended default: small, fast keys, as `ssh-keygen` generates by default. |
| `AsymmetricCryptography.ECDSA.P256` / `P384` / `P521` | For servers or policies that require NIST curves. |
| `AsymmetricCryptography.RSA` | For servers that accept only RSA. 3072 bits by default. |
| `AsymmetricCryptography.Composite.MLDSA44Ed25519` | Post-quantum: ML-DSA-44 + Ed25519 (`ssh-mldsa44-ed25519`), for servers running OpenSSH 10.6 or later. See [Composite post-quantum keys](doc:CryptographicUtilities#Composite-post-quantum-keys). |

RSA takes an optional modulus size between `RSA.minimumBits` (2048) and `RSA.maximumBits` (16384); other sizes throw
`invalidKeySize`:

```swift
let rsaPair = try AsymmetricCryptography.RSA.generateKeyPair(bits: 4096)
```

Ed448, ML-DSA, and SLH-DSA keys can be generated too, but OpenSSH does not define them on their own, so they cannot be
used to log in to an SSH server. ML-DSA-44 reaches SSH only inside the ML-DSA-44 + Ed25519 composite. See
[Algorithms](doc:CryptographicUtilities#Algorithms) for the full list.

Every namespace conforms to `AsymmetricAlgorithm`, so code can take the algorithm as a parameter:

```swift
func makeKey(_ algorithm: any AsymmetricAlgorithm.Type) throws -> AsymmetricKeyPair {
    try algorithm.generateKeyPair()
}
```

### Encoding the private key

`PrivateKey.encode(format:passphrase:)` returns text in one of three formats. A non-empty passphrase encrypts the
key; `nil` or an empty string leaves it unencrypted.

| Format | Output | Encryption with a passphrase | Key types |
|--------|--------|------------------------------|-----------|
| `.openSSH` | `BEGIN OPENSSH PRIVATE KEY` | aes256-ctr with bcrypt, as `ssh-keygen` does | Ed25519, ECDSA, RSA, ML-DSA-44 + Ed25519 |
| `.pkcs8` | `BEGIN PRIVATE KEY` | `BEGIN ENCRYPTED PRIVATE KEY` (PBES2, AES-256-CBC) | all |
| `.pem` | `BEGIN RSA PRIVATE KEY` / `BEGIN EC PRIVATE KEY` | legacy PEM encryption (AES-256-CBC) | RSA, ECDSA |

Use `.openSSH` for keys that SSH clients will read, and `.pkcs8` for other tools; `.pem` exists for software that
needs the legacy algorithm-specific form. `privateKey.derRepresentation` holds the key as unencrypted DER PKCS#8.

Asking for a format the key type does not have throws `unsupportedPrivateKeyFormat`, for example `.openSSH` for an
Ed448 key.

### Encoding the public key

`PublicKey.encode(format:)` returns:

- `.openSSH` — a one-line key such as `ssh-ed25519 AAAA…`, for `authorized_keys`. Only Ed25519, ECDSA, RSA, and
  ML-DSA-44 + Ed25519 keys have one; other key types throw `unsupportedPublicKeyFormat`.
- `.pem` — `BEGIN PUBLIC KEY` (SubjectPublicKeyInfo), for every key type.

`publicKey.derRepresentation` holds the DER-encoded SubjectPublicKeyInfo.

The OpenSSH line has no comment. Append one, such as `user@host`, if you want it to appear in `authorized_keys`.

### Saving a key file

OpenSSH refuses private key files that other users can read, so write them with `0600` permissions:

```swift
let pair = try AsymmetricCryptography.EdDSA.Ed25519.generateKeyPair()
let keyFile = try pair.privateKey.encode(format: .openSSH, passphrase: "passphrase")
let authorizedKey = try pair.publicKey.encode(format: .openSSH) + " user@host"

FileManager.default.createFile(
    atPath: "/path/to/id_ed25519",
    contents: Data(keyFile.utf8),
    attributes: [.posixPermissions: 0o600]
)
try (authorizedKey + "\n").write(toFile: "/path/to/id_ed25519.pub", atomically: true, encoding: .utf8)
```

### Storing keys with `Codable`

`PrivateKey`, `PublicKey`, and `AsymmetricKeyPair` are `Codable`. They encode as their DER form; decoding checks the
key again, and `AsymmetricKeyPair` rejects a pair whose halves do not match. A `PrivateKey` encodes unencrypted, so
protect the encoded data as you would the key itself.

### Composite post-quantum keys

`AsymmetricCryptography.Composite.MLDSA44Ed25519` keys pair an ML-DSA-44 key (post-quantum) with an Ed25519 key
(traditional), as RFC 10073 `id-MLDSA44-Ed25519-SHA512` and OpenSSH's `ssh-mldsa44-ed25519` define them. A composite
signature is valid only when both component signatures are, so the key stays secure while either algorithm does.

They generate, encode, parse, and validate like any other key, and authenticate with `SFTPClient` as user keys and as
host keys. The server must run OpenSSH 10.6 or later; earlier releases name the algorithm
`ssh-mldsa44-ed25519@openssh.com` and do not accept these keys.

```swift
let pair = try AsymmetricCryptography.Composite.MLDSA44Ed25519.generateKeyPair()

let privateKeyFile = try pair.privateKey.encode(format: .openSSH, passphrase: "passphrase")
let authorizedKey = try pair.publicKey.encode(format: .openSSH)
// "ssh-mldsa44-ed25519 AAAA…"
```

PKCS#8 and `BEGIN PUBLIC KEY` hold RFC 10073's encoding: the private key is the 32-byte ML-DSA-44 seed followed by the
32-byte Ed25519 private key, and the public key is the ML-DSA-44 public key followed by the Ed25519 public key. There
is no `.pem` private key encoding.

Composite algorithms conform to `CompositeAlgorithm`, which names the component algorithms (`classicalAlgorithm`,
`postQuantumAlgorithm`) and splits and joins keys:

```swift
typealias Composite = AsymmetricCryptography.Composite.MLDSA44Ed25519

// A composite key pair into its Ed25519 and ML-DSA-44 key pairs, and back.
let (classical, postQuantum) = try Composite.decompose(pair)
let same = try Composite.compose(classical: classical, postQuantum: postQuantum) // same == pair

// The same for public keys alone.
let (ed25519PublicKey, mlDSAPublicKey) = try Composite.decompose(pair.publicKey)
let publicKey = try Composite.compose(classical: ed25519PublicKey, postQuantum: mlDSAPublicKey)
```

Separately generated or imported Ed25519 and ML-DSA-44 keys compose too. Composing private keys needs the ML-DSA-44
seed, which keys generated by SwiftSFTP and by OpenSSL 3.5 carry; an ML-DSA-44 private key stored only in its expanded
form throws `seedUnavailable`. Components of the wrong algorithm, and keys of another algorithm passed to `decompose`,
throw `algorithmMismatch(expected:actual:)`.

## Deriving Public Keys from Private Keys

Every `PrivateKey` carries its public key. Deriving the public key of an existing private key — what
`ssh-keygen -y` does — is a parse followed by a property access:

```swift
import SwiftSFTP

let keyFile = try String(contentsOfFile: "/Users/me/.ssh/id_ed25519", encoding: .utf8)
let privateKey = try PrivateKey(string: keyFile, passphrase: "passphrase") // or nil for an unencrypted key

let publicKey = privateKey.publicKey
let authorizedKey = try publicKey.encode(format: .openSSH) // "ssh-ed25519 AAAA…"
let pem = try publicKey.encode(format: .pem)               // "-----BEGIN PUBLIC KEY-----…"
let der = publicKey.derRepresentation                      // DER-encoded SubjectPublicKeyInfo
```

`privateKey.algorithm` tells you which algorithm the key uses.

### What `PrivateKey(string:passphrase:)` reads

- OpenSSH private keys (`BEGIN OPENSSH PRIVATE KEY`), unencrypted or encrypted with aes128/192/256-ctr,
  aes128/192/256-cbc, aes128/256-gcm@openssh.com, chacha20-poly1305@openssh.com, or 3des-cbc: every cipher
  `ssh-keygen -Z` accepts.
- PKCS#8 (`BEGIN PRIVATE KEY`, or `BEGIN ENCRYPTED PRIVATE KEY`).
- Algorithm-specific PEM (`BEGIN RSA PRIVATE KEY`, `BEGIN EC PRIVATE KEY`), unencrypted or with legacy PEM encryption.

Text before the `BEGIN` line and after the `END` line, such as a file name or a comment, is ignored. Binary keys go
through `PrivateKey(derRepresentation:)`, which takes unencrypted PKCS#8, PKCS#1 (RSA), or SEC 1 (EC) DER.

The passphrase is used as its exact UTF-8 bytes. An encrypted key throws `passphraseRequired` when the passphrase is
`nil` or empty, and `incorrectPassphrase` when it does not decrypt the key. Unencrypted keys ignore the passphrase.

OpenSSH keys whose bcrypt KDF asks for more than 1024 rounds throw `unsupportedEncryption`. Each round costs about
9 ms on Apple silicon, so the limit keeps decryption under about 10 seconds, where a crafted file could otherwise stall
it indefinitely. `ssh-keygen` uses 16 rounds by default.

### Requiring a particular algorithm

When the key must be of one algorithm, derive the pair through that algorithm's namespace.
`derivePublicKey(from:)` returns the `AsymmetricKeyPair` and throws `algorithmMismatch` for a key of any other
algorithm:

```swift
let pair = try AsymmetricCryptography.EdDSA.Ed25519.derivePublicKey(from: privateKey)
let authorizedKey = try pair.publicKey.encode(format: .openSSH)
```

### The derived key is always the right one

Parsing checks that the private key's halves belong together. A tampered key file whose embedded public key belongs
to another key is rejected with `invalidKeyData`, so `privateKey.publicKey` is always the key that verifies
`privateKey`'s signatures.

## Validating Existing Key Pairs

Before using keys you did not create — imported by a user, read from disk, pasted into a form — parse them with the
throwing initializers `PrivateKey(string:passphrase:)` and `PublicKey(string:)`. A key that parses is valid, and the
error says why one that does not was rejected. Use the failable `PrivateKey(_:)` and `PublicKey(_:)` for a quick yes
or no. None of them tells you whether a server will authorize a key; see
[What these APIs do not check](doc:CryptographicUtilities#What-these-APIs-do-not-check).

### Valid keys and keys SSH accepts

There are two levels of validity:

| Level | Checks | Accepts |
|-------|--------|---------|
| Valid | `PrivateKey`, `PublicKey` | A well-formed, valid key of any [supported algorithm](doc:CryptographicUtilities#Algorithms). No policy applies: a 768-bit RSA key is a valid key. |
| Accepted by SSH | `validForSSHAuth` on `PrivateKey` and `PublicKey` | A valid key that OpenSSH will also use: Ed25519, ECDSA P-256/P-384/P-521, RSA with a 1024- to 16384-bit modulus and a public exponent above 1, or ML-DSA-44 + Ed25519. Ed448, ML-DSA, and SLH-DSA keys are rejected. |

A key is valid when:

- it parses in one of the [supported formats](doc:CryptographicUtilities#Formats);
- its public key is valid for its algorithm — for example, an EC point lies on its curve and is not the point at
  infinity;
- for a private key, its private and public halves belong together.

Keys of algorithms SwiftSFTP does not support (DSA, X25519, Brainpool curves, …) are never valid.

Use the SSH level for keys that `SFTPClient` will authenticate with, and the plain level when the key is meant for
something else.

### Private keys

```swift
import SwiftSFTP

let keyText = try String(contentsOfFile: "/Users/me/.ssh/id_ecdsa", encoding: .utf8)

let key = try PrivateKey(string: keyText, passphrase: "passphrase")
key.algorithm       // e.g. AsymmetricCryptography.ECDSA.P256.self
key.validForSSHAuth // true when SFTPClient can log in with it

PrivateKey(keyText) // nil when the key is invalid or encrypted
```

Passphrases follow one rule everywhere: unencrypted keys parse whatever the passphrase, and encrypted keys must
decrypt with it. A `nil` or empty passphrase therefore rejects every encrypted key.

OpenSSH keys encrypted with more than 1024 bcrypt rounds are rejected, since SwiftSFTP will not decrypt them.
`SFTPClient` still tries such keys last during authentication, when libssh2 decrypts them itself.

### Public keys

Public keys can be PEM (`BEGIN PUBLIC KEY`) or OpenSSH one-line keys, as found in `authorized_keys`, with or without
a trailing comment but without leading options:

```swift
let line = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIMQcpIxd7XrCEeqjqair0YJgbOJzhna+0ZqQKFp/w1s user@host"

let key = try PublicKey(string: line)
key.algorithm       // AsymmetricCryptography.EdDSA.Ed25519.self
key.validForSSHAuth // true
```

### Checking for a particular algorithm

Compare the key's `algorithm` with the algorithm you expect:

```swift
if let key = try? PrivateKey(string: keyText, passphrase: "passphrase"),
   key.algorithm == AsymmetricCryptography.EdDSA.Ed25519.self {
    // a decryptable Ed25519 private key
}
```

`algorithm` reports validity only: it is `AsymmetricCryptography.RSA.self` for a 768-bit RSA key. Check
`validForSSHAuth` as well when the key is meant for SSH.

In Swift Testing, `#expect(key.algorithm == AsymmetricCryptography.EdDSA.Ed25519.self)` does not compile, because
the macro cannot take an `any AsymmetricAlgorithm.Type` operand. Compare outside the macro, or with a function of your
own that does. Filter algorithms with a closure such as `{ $0.isAvailable }`, not a key path: with Swift 6.4,
`\.isAvailable` on `any AsymmetricAlgorithm.Type` crashes the compiler.

### Checking that a private and a public key belong together

To confirm that a public key — an `authorized_keys` line, a `.pub` file — matches a private key, parse both and
compare the private key's public half with it:

```swift
let privateKey = try PrivateKey(string: keyText, passphrase: "passphrase")
let publicKey = try PublicKey(string: line)

if privateKey.publicKey == publicKey {
    // the public key belongs to this private key
}
```

`PublicKey` values compare by their DER form, so the comparison ignores the text format (OpenSSH or PEM) and any
comment.

### Finding out why a key is rejected

The throwing initializers report the reason as an `AsymmetricCryptographyError`:

```swift
do {
    let privateKey = try PrivateKey(string: keyText, passphrase: passphrase)
    // use privateKey
} catch AsymmetricCryptographyError.passphraseRequired {
    // ask the user for the passphrase
} catch AsymmetricCryptographyError.incorrectPassphrase {
    // ask again
} catch AsymmetricCryptographyError.unsupportedAlgorithm(let name) {
    // a key of an algorithm SwiftSFTP does not support, such as "X25519"
} catch {
    // invalidKeyData, unsupportedEncryption, …
}
```

`PrivateKey` and `PublicKey` apply no SSH policy. Check `validForSSHAuth` as well when the key is meant for SSH.

### Keys configured for `SFTPClient`

The key types `SFTPClient` authenticates with apply the same checks:

- `SSHUserKeyAlgorithm(privateKey:)` returns a `PrivateKey`'s family (`.ed25519`, `.ecdsaP256`, …, `.rsa`), or `nil`
  for a key SSH will not use. `SFTPClient` rejects such keys with `SFTPClientInvalidConfig.invalidPrivateKey`.
- `SSHUserKeyAlgorithm.detect(from:passphrase:)` does the same for key text.

## Validating Host Key Entries

A host key entry is a `known_hosts` line: the hosts it belongs to, then the server's public host key, then an optional
comment. Check entries with `String.isValid_HostKey` before storing them or passing them to
`.loadKnownHostsFile` or `.loadKnownHostsString`, so that a malformed entry is caught early instead of failing at login.

```swift
import SwiftSFTP

let line = "example.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIMQcpIxd7XrCEeqjqair0YJgbOJzhna+0ZqQKFp/w1s"
line.isValid_HostKey // true

let keyWithoutHost = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIMQcpIxd7XrCEeqjqair0YJgbOJzhna+0ZqQKFp/w1s"
keyWithoutHost.isValid_HostKey // false
"\(TCPLocation(hostname: "example.com").knownHostsFormat) \(keyWithoutHost)".isValid_HostKey // true
```

A key stored without its host becomes a line once prefixed with `TCPLocation.knownHostsFormat`.

### Host key algorithms

- `ssh-ed25519`
- `ecdsa-sha2-nistp256`, `ecdsa-sha2-nistp384`, `ecdsa-sha2-nistp521`
- `ssh-rsa`
- `ssh-mldsa44-ed25519`
- `ssh-dss`

Certificate types (`…-cert-v01@openssh.com`), security keys (`sk-…@openssh.com`), and marker lines
(`@cert-authority`, `@revoked`) are rejected.

### What the checks verify

- The key field is valid base64, and the decoded key blob names the same algorithm as the entry and carries exactly
  that algorithm's components.
- The key is valid for its algorithm: EC points lie on their curve and are not the point at infinity, and DSA public
  values lie in their subgroup.
- OpenSSH would accept the key: RSA moduli are 1024 to 16384 bits, with a public exponent above 1.

### Host field

The first field of a full line names the hosts. It may be one host or a comma-separated list
(`127.0.0.1,example.com`) of:

- hostnames (`example.com`, `localhost`);
- IPv4 and IPv6 addresses (`10.0.0.1`, `2001:db8::1`);
- bracketed hosts with a port, as OpenSSH writes hosts on a port other than 22 (`[example.com]:2222`,
  `[2001:db8::1]:443`);
- IPv4 addresses with a port (`10.0.0.1:2222`);
- hashed hosts (`|1|<base64 salt>|<base64 hash>`).

Wildcard patterns (`*.example.com`) and negations (`!host`) are not accepted.

## Reference

### Algorithms

| Algorithm | OpenSSH name |
|-----------|--------------|
| `AsymmetricCryptography.EdDSA.Ed25519` | `ssh-ed25519` |
| `AsymmetricCryptography.EdDSA.Ed448` | — |
| `AsymmetricCryptography.ECDSA.P256` / `P384` / `P521` | `ecdsa-sha2-nistp256` / `384` / `521` |
| `AsymmetricCryptography.RSA` | `ssh-rsa` |
| `AsymmetricCryptography.MLDSA.MLDSA44` / `MLDSA65` / `MLDSA87` | — |
| `AsymmetricCryptography.Composite.MLDSA44Ed25519` | `ssh-mldsa44-ed25519` |
| `AsymmetricCryptography.SLHDSA.SHA2_128s` … `SHAKE_256f` (12 parameter sets) | — |

`AsymmetricCryptography.allAlgorithms` lists every algorithm. Each conforms to `AsymmetricAlgorithm`, whose static
`openSSHName` returns the OpenSSH name, or `nil` when OpenSSH does not define keys of the algorithm, and whose
`canBeUsedForSSHAuth` is `true` for the algorithms OpenSSH accepts. A single RSA key serves both PKCS#1 v1.5 and PSS
signatures. SLH-DSA `s` parameter sets make small signatures slowly; `f` sets sign fast with larger signatures.

ML-DSA (the ML-DSA-44 + Ed25519 composite included) and SLH-DSA need OpenSSL 3.5 or later. SwiftSFTP compiles its
pinned OpenSSL sources on every supported platform, so every algorithm is available on Apple platforms, Linux, and
Android. The static `isAvailable` of each algorithm reports availability at runtime.

### Formats

| Format | Private key | Public key | Key types |
|--------|-------------|------------|-----------|
| `.openSSH` | `BEGIN OPENSSH PRIVATE KEY` | `ssh-ed25519 AAAA… [comment]` | Ed25519, ECDSA, RSA, ML-DSA-44 + Ed25519 |
| `.pkcs8` | `BEGIN PRIVATE KEY` / `BEGIN ENCRYPTED PRIVATE KEY` | — | all |
| `.pem` | `BEGIN RSA PRIVATE KEY` / `BEGIN EC PRIVATE KEY` | `BEGIN PUBLIC KEY` (SubjectPublicKeyInfo) | private: RSA, ECDSA; public: all |
| DER | `derRepresentation` (PKCS#8) | `derRepresentation` (SubjectPublicKeyInfo) | all |

Parsing accepts every format above. Encoding encrypts as described in
[Encoding the private key](doc:CryptographicUtilities#Encoding-the-private-key); parsing also reads the extra OpenSSH ciphers listed in
[What `PrivateKey(string:passphrase:)` reads](doc:CryptographicUtilities#What-PrivateKeystringpassphrase-reads).

### Errors

Key generation, parsing, and encoding throw `AsymmetricCryptographyError`:

| Case | Thrown when |
|------|-------------|
| `invalidKeyData` | The input is not a well-formed, valid key. |
| `passphraseRequired` | The key is encrypted and the passphrase is `nil` or empty. |
| `incorrectPassphrase` | The passphrase does not decrypt the key. |
| `unsupportedEncryption(_:)` | An OpenSSH key uses an unsupported cipher or KDF, or more than 1024 bcrypt rounds. |
| `unsupportedAlgorithm(_:)` | The key's algorithm is not supported; carries its name, such as `X25519` or `ssh-dss`. |
| `unsupportedPrivateKeyFormat(_:_:)` / `unsupportedPublicKeyFormat(_:_:)` | Keys of the algorithm have no encoding in that format. |
| `algorithmMismatch(expected:actual:)` | `derivePublicKey(from:)`, `decompose(_:)`, or `compose(classical:postQuantum:)` received a key of another algorithm. |
| `seedUnavailable` | `compose(classical:postQuantum:)` received an ML-DSA-44 private key without its seed. |
| `invalidKeySize(_:)` | `RSA.generateKeyPair(bits:)` received a size outside 2048…16384. |
| `openSSLFailure(_:)` | OpenSSL failed unexpectedly; carries its error queue. |

### What these APIs do not check

- Whether a server will accept a key for user authentication (its `authorized_keys`).
- Whether a host key belongs to the host you mean to connect to.
- Certificates, their expiry, or revocation.
- Key strength beyond OpenSSH's own rules — for example, whether a 2048-bit RSA key is strong enough for you.

Connection-time trust is decided by `SFTPClient`'s `HostKeyAcceptance` setting and by the server's own authorization.
