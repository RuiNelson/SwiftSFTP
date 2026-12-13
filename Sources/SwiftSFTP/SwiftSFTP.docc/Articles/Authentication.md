# Authentication and Host Keys

Prove who the user is to the server, and make sure the server is the one you meant to reach.

## Overview

Before an ``SFTPClient`` can do anything, two things are checked during login. The client checks the server's host
key against a ``HostKeyAcceptance``, so that it knows it reached the right server. Then the server checks the
client's ``UserAuthentication``: a password, or one or more private keys. Both are passed to the initializer, and
either failure ends the login with an error of its own.

## Authentication

Credentials are a `UserAuthentication` value: the remote user name, and a `UserAuthenticationMode` that proves it.

| Mode | Authenticates with |
|------|--------------------|
| `.password(_:)` | A password |
| `.privateKey(_:)` | One private key, a `PrivateKey` |
| `.privateKeys(_:)` | The first of several private keys that the server accepts, a `[PrivateKey]` |

The initializer authenticates right after it has verified the server's host key. An empty user name or password throws
`SFTPClientInvalidConfig.invalidUsername` or `.invalidPassword` before anything is sent.

SwiftSFTP uses only the credentials you pass: it does not scan `~/.ssh`, read `ssh_config`, or ask ssh-agent.
Keyboard-interactive authentication is not supported.

### Password

```swift
let credentials = UserAuthentication(name: "alice", auth: .password("s3cr3t"))
```

### Private keys

Read a key from a file, with its passphrase if it is encrypted:

```swift
let key = try PrivateKey(file: URL(fileURLWithPath: "/Users/alice/.ssh/id_ed25519"), passphrase: "correct horse")
let credentials = UserAuthentication(name: "alice", auth: .privateKey(key))
```

Or from text you keep yourself, for example in the Keychain:

```swift
let key = try PrivateKey(string: keyText)    // "-----BEGIN OPENSSH PRIVATE KEY-----\n…"
```

A `PrivateKey` is parsed, decrypted, and checked when you create it, before any connection is made. A missing file
throws the file system's error, an encrypted key without a passphrase throws
`AsymmetricCryptographyError.passphraseRequired`, and a wrong passphrase throws `.incorrectPassphrase`. The public key
is derived from the private key, so you never need the `.pub` file. `PrivateKey(derFile:)` reads a binary DER key.

### Several private keys

Pass every key the user might have. The client picks the ones the server can use and tries them in turn:

```swift
let ssh = URL(fileURLWithPath: "/Users/alice/.ssh")
let keys = try ["id_ed25519", "id_ecdsa", "id_rsa"]
    .map { ssh.appendingPathComponent($0) }
    .filter { FileManager.default.fileExists(atPath: $0.path) }
    .map { try PrivateKey(file: $0) }

guard !keys.isEmpty else { throw SetupError.noKeys }    // an empty list stops the process
let credentials = UserAuthentication(name: "alice", auth: .privateKeys(keys))
```

### How the client chooses a key

With `.privateKey` or `.privateKeys`, the client:

1. Reads the signature algorithms the server lists in `server-sig-algs` (RFC 8308), when it sends that list.
2. Leaves out every key that cannot produce one of those algorithms. When no key is left,
   `UserAuthenticationError.noKeyMatchesServerAlgorithms` is thrown and no key is tried.
3. Orders the remaining keys by the server's preference, or by a default order when the server sent no list. Keys of
   the same algorithm keep the order you gave them.
4. Tries each key until one is accepted. When none is, `UserAuthenticationError.rejected` carries the last key's
   error.

`server-sig-algs` lists the algorithms the server supports, not the keys in the user's `authorized_keys`. A key of a
supported algorithm can still be rejected because it is not authorized for that user.

### Supported keys

| | |
|--|--|
| **Formats** | OpenSSH (`BEGIN OPENSSH PRIVATE KEY`), PKCS#8 (`BEGIN PRIVATE KEY`, `BEGIN ENCRYPTED PRIVATE KEY`), PEM (`BEGIN RSA PRIVATE KEY`, `BEGIN EC PRIVATE KEY`), and DER through `PrivateKey(derFile:)` |
| **Algorithms** | Ed25519, ECDSA P-256 / P-384 / P-521, RSA, ML-DSA-44 + Ed25519 (post-quantum `ssh-mldsa44-ed25519`, OpenSSH 10.6 or later on the server) |

[Cryptographic Utilities](doc:CryptographicUtilities#What-PrivateKeystringpassphrase-reads) lists the ciphers of encrypted
keys that are supported. `PrivateKey` also parses keys that SSH cannot authenticate with (Ed448, ML-DSA on its own, SLH-DSA, and
RSA keys under 1024 bits); the client initializer rejects them with `SFTPClientInvalidConfig.invalidPrivateKey`. To find
out beforehand, read the key's `validForSSHAuth`; see [Validating SSH Keys (Offline)](doc:Authentication#Validating-SSH-Keys-Offline).

## Host Key Verification

The host key is how a client knows that it is talking to the right server and not to someone in between. The
initializer checks the key the server presents, right after the SSH handshake, against `hostKeyAcceptance`:

| `HostKeyAcceptance` | Accepts |
|---------------------|---------|
| `.publicKey(key)` | This key, as the host key of the server you connect to |
| `.publicKeys(keys)` | Any of these keys, for example while the server rotates its key; an empty list stops the process |
| `.loadKnownHostsFile(url)` | The keys listed for the server in an OpenSSH `known_hosts` file |
| `.loadKnownHostsString(lines)` | The keys listed for the server in `known_hosts` lines that you store yourself |
| `.acceptAny` | Any key. For development only: it leaves the connection open to man-in-the-middle attacks |

When the server presents a key other than those accepted, the initializer throws
`HostKeyVerificationError.keyMismatch`. When no key at all is listed for the server, it throws
`HostKeyVerificationError.unknownHostKey`.

### Pinning the server's key

When you know the server's key in advance, for example because its administrator gave it to you, pin it:

```swift
// The contents of the server's /etc/ssh/ssh_host_ed25519_key.pub
let serverKey = try PublicKey(
    string: "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGdXPfrLc5X/R/2jV2Pd3FdaaoqGh3c4Yagzo3zmhSip"
)

let client = try await SFTPClient(
    "sftp.example.com",
    hostKeyAcceptance: .publicKey(serverKey),
    authentication: credentials
)
```

Otherwise, trust the key on first use: fetch it, have the user confirm it, store it, and pin it from then on.
`PublicKey` is `LosslessStringConvertible`, so it stores as its one-line OpenSSH text:

```swift
let location: TCPLocation = "sftp.example.com"
let storageKey = "hostKey.\(location)"

let hostKey: PublicKey
if let stored = UserDefaults.standard.string(forKey: storageKey) {
    hostKey = try PublicKey(string: stored)
}
else {
    hostKey = try await SFTPClient.getServerPublicKey(location)
    // Show hostKey.description to the user, and continue only if they trust it.
    UserDefaults.standard.set(hostKey.description, forKey: storageKey)
}

let client = try await SFTPClient(location, hostKeyAcceptance: .publicKey(hostKey), authentication: credentials)
```

`getServerPublicKey` connects only long enough to read the key: it neither authenticates nor verifies anything.

A key of an algorithm that OpenSSH does not define makes the configuration invalid:
`SFTPClientInvalidConfig.invalidHostKeyFormat`.

### When the key does not match

A mismatch is either an attack or a server that was reinstalled or got a new key. The client cannot tell which, so
do not retry or fall back to `.acceptAny`:

```swift
do {
    let client = try await SFTPClient(location, hostKeyAcceptance: .publicKey(hostKey), authentication: credentials)
    // …
}
catch HostKeyVerificationError.keyMismatch {
    // Warn the user that the server's identity changed, and ask them to confirm the new key with its administrator.
}
```

### `known_hosts` lines

`getServerHostKey` fetches the same key as a `known_hosts` line, ready for `.loadKnownHostsString`:

```swift
let line = try await SFTPClient.getServerHostKey("sftp.example.com:2222")
// "[sftp.example.com]:2222 ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGdXPfrLc5X/R/2jV2Pd3FdaaoqGh3c4Yagzo3zmhSip"

let client = try await SFTPClient(
    "sftp.example.com:2222",
    hostKeyAcceptance: .loadKnownHostsString(line),
    authentication: credentials
)
```

The host field is `TCPLocation.knownHostsFormat`: the bare host for port 22, and `[host]:port` for any other port. A
line matches only that host and port. One string can hold the lines of several servers, one per line.

## Validating SSH Keys (Offline)

To check a key before connecting, for example one a user pastes into your app, parse it and read `validForSSHAuth`,
which says whether OpenSSH would authenticate with it:

```swift
let pasted = """
-----BEGIN OPENSSH PRIVATE KEY-----
b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtzc2gtZW
QyNTUxOQAAACCDEHKSMXe16whHqo6moq9GCYGzic4Z2vtGakChaf8NbAAAAKAA02KJANNi
iQAAAAtzc2gtZWQyNTUxOQAAACCDEHKSMXe16whHqo6moq9GCYGzic4Z2vtGakChaf8NbA
AAAECdOIB7s8sSZfEDF7SYJuSIkbBfhRaaDVwwJS2JUW34UoMQcpIxd7XrCEeqjqair0YJ
gbOJzhna+0ZqQKFp/w1sAAAAFm5lbHNvbkBOZWxzb24tTTQubG9jYWwBAgMEBQYH
-----END OPENSSH PRIVATE KEY-----
"""

let key = try PrivateKey(string: pasted)    // throws for a malformed key
print(key.validForSSHAuth)                   // true: an Ed25519 key
```

For an encrypted key, pass its passphrase:

```swift
let encrypted = """
-----BEGIN ENCRYPTED PRIVATE KEY-----
MIGjMF8GCSqGSIb3DQEFDTBSMDEGCSqGSIb3DQEFDDAkBBDlGU/qgUbBY/pYLtlW
B1lkAgIIADAMBggqhkiG9w0CCQUAMB0GCWCGSAFlAwQBKgQQTAGvU8+jnK3tfWd0
RfbqzQRA+/ABSfb97sHqcc0nZO1q4DG2eZEhgVppdpJ5lnhgqelnCLmF4X5mKrDR
jCJCXPEfKsl6qOLYvzfKn1+LBOj5jw==
-----END ENCRYPTED PRIVATE KEY-----
"""

print(try PrivateKey(string: encrypted, passphrase: "testpassword123").validForSSHAuth)    // true
```

A missing passphrase throws `AsymmetricCryptographyError.passphraseRequired`, and a wrong one `.incorrectPassphrase`.
`SSHUserKeyAlgorithm(privateKey:)` names the key's SSH algorithm, or is `nil` for a key that SSH cannot use.

These checks run offline: none of them tells you whether a server will accept the key for a user. Public keys,
`known_hosts` lines, and every supported format are covered in
[Validating Existing Key Pairs](doc:CryptographicUtilities#Validating-Existing-Key-Pairs).
