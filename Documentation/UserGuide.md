# SwiftSFTP — User's Guide

This guide shows how to use SwiftSFTP in an application: connecting and authenticating, verifying the server, working
with remote files and directories, moving files over one connection or several, and handling errors.

Companion documents cover the rest:

- [Shell Agent](ShellAgent.md): server-side copy, move, archive, hash, and other commands over the same SSH session.
- [Block-Level Cache](BlockLevelCache.md): keeping what a client reads, so that reading it again costs nothing.
- [Integrations](Integrations.md): the optional AVFoundation and EXIFKit products.
- [Cryptographic Utilities](CryptographicUtils.md): generating, converting, and validating keys.
- [Migration Guide](MigrationGuide-3.24-To-4.0.md): moving from SwiftSFTP 3.24 to 4.0.

The examples assume `import SwiftSFTP` and `import Foundation`, and run in an `async throws` context.

## Table of Contents

1. [Connecting to a Server](#connecting-to-a-server)
2. [Closing and Releasing](#closing-and-releasing)
3. [Authentication](#authentication)
4. [Host Key Verification](#host-key-verification)
5. [Navigating the Remote Filesystem](#navigating-the-remote-filesystem)
6. [Working with Files](#working-with-files)
7. [Uploading and Downloading](#uploading-and-downloading)
8. [Swarms of Connections](#swarms-of-connections)
9. [Copying, Renaming, and Deleting](#copying-renaming-and-deleting)
10. [Symlinks](#symlinks)
11. [Filesystem Statistics](#filesystem-statistics)
12. [Keeping the Connection Alive](#keeping-the-connection-alive)
13. [Shell Agent (Server-Side Operations)](#shell-agent-server-side-operations)
14. [Validating SSH Keys (Offline)](#validating-ssh-keys-offline)
15. [Error Handling](#error-handling)

---

## Connecting to a Server

### Quick start

```swift
import SwiftSFTP

let client = try await SFTPClient(
    "sftp.example.com",               // a TCPLocation; the port defaults to 22
    hostKeyAcceptance: .acceptAny,    // for a first try only: see Host Key Verification
    authentication: UserAuthentication(name: "alice", auth: .password("s3cr3t"))
)

let home = try await client.currentWorkingDirectory    // "/home/alice"
for entry in try await client.listDirectory(path: home) {
    print(entry.fileName, entry.attributes.fileSize)
}

try await client.close()
```

The initializer does all the work of logging in: it connects, verifies the server's host key, authenticates, and
starts the SFTP subsystem. A client that exists is ready to use. When a step fails, the initializer closes what it
opened and throws; see [Error Handling](#error-handling).

### Every option

```swift
let ssh = URL(fileURLWithPath: "/Users/alice/.ssh")

let client = try await SFTPClient(
    TCPLocation(hostname: "sftp.example.com", port: 2222),
    hostKeyAcceptance: .loadKnownHostsFile(ssh.appendingPathComponent("known_hosts")),
    authentication: UserAuthentication(
        name: "alice",
        auth: .privateKeys([
            PrivateKey(file: ssh.appendingPathComponent("id_ed25519"), passphrase: "correct horse"),
            PrivateKey(file: ssh.appendingPathComponent("id_rsa")),
        ])
    ),
    compressionPreference: (clientToServer: [.zlib], serverToClient: [.zlib]),
    cipherPreference: (clientToServer: [.aes256GCM], serverToClient: [.aes256GCM]),
    loginTimeOut: 15,
    operationsTimeOut: 30,
    deinitErrorHandler: { error in logger.error("SwiftSFTP: \(error.localizedDescription)") }
)
```

| Parameter | Type | Default | Meaning |
|-----------|------|---------|---------|
| *(first, unlabeled)* | `TCPLocation` | — | Host name or IP address, and port; see [Locations and credentials as text](#locations-and-credentials-as-text) |
| `hostKeyAcceptance` | `HostKeyAcceptance` | `.acceptAny` | Which host keys to trust; see [Host Key Verification](#host-key-verification) |
| `authentication` | `UserAuthentication` | — | User name and password or private keys; see [Authentication](#authentication) |
| `compressionPreference` | `(clientToServer: [CompressionAlgorithm], serverToClient: [CompressionAlgorithm])` | `([], [])` | Compression to offer in each direction; see [SSH compression](#ssh-compression) |
| `cipherPreference` | `(clientToServer: [CipherAlgorithm], serverToClient: [CipherAlgorithm])` | `recommendedCipherPreference` | Ciphers to ask for first in each direction; see [SSH cipher](#ssh-cipher) |
| `loginTimeOut` | `TimeInterval` | `10` | Limit for the whole login, in seconds; see [Timeouts](#timeouts) |
| `operationsTimeOut` | `TimeInterval?` | `10` | Limit for each blocking call after login; `nil` or `.infinity` for none |
| `deinitErrorHandler` | `DeinitErrorHandler` | `debugPrintDeinitErrorHandler` | Receives failures of objects that close themselves; see [Closing and Releasing](#closing-and-releasing) |

### Locations and credentials as text

`TCPLocation` and `UserAuthentication` can both be written as string literals:

```swift
let location: TCPLocation = "sftp.example.com:2222"    // "sftp.example.com" for port 22, "[2001:db8::1]:2222" for IPv6
let credentials: UserAuthentication = "alice:s3cr3t"    // the name before the first ":", the password after it

let client = try await SFTPClient(location, authentication: credentials)
```

A literal that does not parse does not stop the process: the whole text becomes the host name, and the client throws
`SFTPClientInvalidConfig.invalidHostname` when it checks the configuration. For text that comes from a user, use the
failable initializer, which returns `nil` for a malformed host or a port outside 1–65535:

```swift
// serverField is the String the user typed into the Server field
guard let location = TCPLocation(serverField) else {
    // Show "Enter a host name or an IP address, optionally followed by :port".
    return
}
```

The failable initializer takes a `String` value. Given a literal, `TCPLocation("…")` is read by Swift as the literal
form, which never returns `nil`.

A location's `description` gives the same notation back (`"sftp.example.com:2222"`), so it can be stored as text.

#### TCP_NODELAY

A `TCPLocation` also has `noDelay`, `true` by default. It sets `TCP_NODELAY` on the connection, so a small request is
sent at once instead of waiting for Nagle's algorithm. SFTP sends many small requests and waits for their replies, and
a request held back for a delayed acknowledgment adds latency; OpenSSH sets the option for the same reason. Turn it
off only to prefer fewer, fuller packets over latency:

```swift
let location = TCPLocation(hostname: "sftp.example.com", port: 2222, noDelay: false)
```

The text notation has no place for `noDelay`: parsing a string always gives `true`, and `description` leaves it out. To
keep `noDelay: false` across launches, store the location as `Codable` (JSON, a property list) instead of as text.

### Connecting with a URL

For password logins, the whole configuration fits in one `sftp://` URL, as a `String` or a `URL`:

```swift
let client = try await SFTPClient("sftp://alice:s3cr3t@sftp.example.com:2222")
```

The port defaults to 22. The user name and the password are percent-decoded, so a reserved character is written as
`%XX` (`p%40ss` for `p@ss`). The URL must not have a path. It cannot carry a private key: use the `TCPLocation`
initializer for key authentication. The other parameters (`hostKeyAcceptance`, the timeouts, and so on) are the same.
A URL that is not usable throws `SFTPURLError`.

### Checking a configuration without connecting

`preflightConfigurationCheck` runs the checks the initializer runs before it connects (host name, port, user name,
authentication material, and host key data) and throws `SFTPClientInvalidConfig` when one fails. Use it to validate a
connection form as the user fills it in:

```swift
do {
    try SFTPClient.preflightConfigurationCheck(
        TCPLocation(hostname: hostField, port: portField),
        hostKeyAcceptance: .loadKnownHostsString(savedKnownHostsLine),
        authentication: UserAuthentication(name: userField, auth: .password(passwordField))
    )
}
catch {
    switch error {
    case .invalidHostname: form.highlight(.host)
    case .invalidPort: form.highlight(.port)
    case .invalidUsername: form.highlight(.user)
    case .invalidPassword: form.highlight(.password)
    case .invalidHostKeyFormat, .invalidPrivateKey, .couldNotCreateSession: form.showError(error)
    }
}
```

The method throws only `SFTPClientInvalidConfig`, so the `catch` above can switch over its cases directly.

### SSH compression

Compression is off by default. Request zlib for either direction, or both:

```swift
let client = try await SFTPClient(
    "sftp.example.com",
    authentication: credentials,
    compressionPreference: (clientToServer: [.zlib], serverToClient: [.zlib])
)
let negotiated = client.compression    // (clientToServer: .zlib, serverToClient: .zlib) if the server agreed
```

Each list runs from most to least preferred. An empty list means `[.none]`, and `.none` is added at the end of any list
that lacks it, so the server can always choose to compress nothing. A server that supports no algorithm you offered,
or a preference that cannot be configured, leaves the connection uncompressed rather than failing the login. Read
`client.compression` to see what was negotiated in each direction.

Compression helps with data that compresses well, such as text and logs, on slow links. It costs CPU time and does not
help with photos, videos, or archives, which are compressed already. zlib is the only algorithm SSH and libssh2 offer
today.

### SSH cipher

libssh2 asks for ChaCha20-Poly1305 first, then the AES ciphers, and a server that supports it, OpenSSH among them,
picks it. Whether that is the fastest choice depends on the platform the client is built for:

| Cipher | Apple Arm64 | Apple x86-64 | Linux Arm64 | Linux x86-64 | Android Arm64 | Android x86-64 | Windows (any arch) | Arm 32-bit | x86 32-bit |
|--------|-------------|--------------|-------------|--------------|---------------|----------------|---------|------------|------------|
| ChaCha20-Poly1305 | Portable C | Portable C | Portable C | Portable C | Portable C | Portable C | **Portable C, faster** | **Portable C, faster** | **Portable C, faster** |
| AES-GCM | **CPU instructions, faster** | **CPU instructions, faster** | **CPU instructions, faster** | **CPU instructions, faster** | **CPU instructions, faster** | **CPU instructions, faster** | Portable C | Portable C | Portable C |

"Portable C" is plain C code, which any CPU runs; "CPU instructions" are the AES instructions of the processor, which
OpenSSL uses in the builds with assembly. ChaCha20-Poly1305 is computed by libssh2's own portable C code on every
platform, while AES goes through OpenSSL, so AES is fast only where OpenSSL has assembly.

So the default `cipherPreference` is `recommendedCipherPreference`, which is chosen when SwiftSFTP is built: AES-256-GCM
on the first six columns, and ChaCha20-Poly1305 on Windows, 32-bit Arm and 32-bit x86. Read `client.cipher` to see what
was negotiated:

```swift
let client = try await SFTPClient("sftp.example.com", authentication: credentials)
let negotiated = client.cipher    // (clientToServer: .aes256GCM, serverToClient: .aes256GCM) on 64-bit Apple platforms
```

Pass `cipherPreference` to ask for another cipher, for example AES-128-GCM, or `([], [])` for libssh2's own order:

```swift
let client = try await SFTPClient(
    "sftp.example.com",
    authentication: credentials,
    cipherPreference: (clientToServer: [.aes128GCM, .aes256GCM], serverToClient: [.aes128GCM, .aes256GCM])
)
```

Each list runs from most to least preferred, and the two directions are negotiated independently: `clientToServer`
covers the data you send, uploads among it, and `serverToClient` the data you receive. Duplicates are removed. The
ciphers a list leaves out follow in libssh2's own order, so a server that offers none of the listed ones still connects
with another cipher: read `client.cipher` when a particular one is required. An empty list keeps libssh2's order in
that direction. The two directions differ only where the server has a separate cipher list for each;
OpenSSH has one `Ciphers` option and picks the same cipher for both. `fork()` and a swarm keep the preference.

Do not ask for AES on Windows, 32-bit Arm and 32-bit x86, where it is a few times slower than ChaCha20-Poly1305. On a
link that is not fast enough for the cipher to matter, for example Wi-Fi, the choice makes no difference to the transfer
time; where the CPU has AES instructions, AES-GCM still leaves more of it free.

### Timeouts

| Timeout | Set with | Default | Limits |
|---------|----------|---------|--------|
| Login | `loginTimeOut:` | 10 s | The whole login: connecting, the handshake, the host key check, authentication, and starting SFTP |
| Operations | `operationsTimeOut:` at login, then `client.timeout` | 10 s | Each blocking call after login |
| Goodbye | `client.teardownGracePeriod` | 1 s | How long `close()` waits for the server to answer; see [Closing a connection that stopped responding](#closing-a-connection-that-stopped-responding) |
| Host key fetch | `timeOut:` of `getServerHostKey` and `getServerPublicKey` | 10 s | The one-off connection that fetches the key |

Every timeout takes a positive number of seconds, or `.infinity` for none. `operationsTimeOut` also takes `nil`, which
means the same as `.infinity`. Zero, negative, and NaN values stop the process (see [Preconditions](#preconditions)).

`client.timeout` changes the operations timeout of a connected client, for example around a call you know is slow:

```swift
client.timeout = 120    // listing a large tree takes a while on this server
let everything = try await client.listDirectory(path: "/srv/archive", recursive: true)
client.timeout = 10
```

Reading `timeout` returns `.infinity` when there is none. Reading or setting it after `close()` is a misuse: a debug
build stops, and a release build reads zero or ignores the new value.

### Forking a client

`fork()` opens another connection with the same configuration, logged in when it returns:

```swift
let worker = try await client.fork()
async let listing = client.listDirectory(path: "/srv/media")
async let download: Void = worker.download(from: "/srv/media/intro.mov", to: movieURL) { _, _, _, _ in true }
let (entries, _) = try await (listing, download)
```

The fork has its own SSH session, socket, SFTP subsystem, identity, and keepalive. It inherits the server location,
host key acceptance, authentication, compression preferences, timeouts, teardown grace period, read-ahead,
write-ahead, and `deinitErrorHandler`, and shares the client's [block-level cache](BlockLevelCache.md), if one is
attached.

To keep several connections open and share work between them, use an [`SFTPSwarm`](#swarms-of-connections) rather
than managing forks yourself.

---

## Closing and Releasing

`close()` is optional on a client, a file handle, and a shell agent. Call it when the outcome matters: it waits for the
server, and throws when releasing something failed. An object released without `close()` closes itself:

- A **client** drops its socket and frees everything at once, without the polite goodbye that `close()` gives the
  server. Releasing a client never waits for the network.
- A **file handle** sends its `SSH_FXP_CLOSE` from a task of its own, which keeps the client alive until the server
  answers.
- A **shell agent** closes its channel on the client's session queue.

A failure while an object closes itself has no caller to be thrown to, so it goes to the client's `deinitErrorHandler`,
which the client's file handles, shell agents, and forks share. The handler receives a `DeinitError`, whose `source`
says what was closing (`.sftpClient`, `.sftpFile`, or `.sshShellAgent`) and whose `underlyingError` says why it failed.
The default handler, `debugPrintDeinitErrorHandler`, prints it in debug builds and ignores it in release builds. Pass
your own to log it. It can be called from any thread.

Closing twice is allowed, and so is closing or releasing a file handle or shell agent after its client closed: the
client's `close()` released them already. `closed` says whether an object has been closed.

### When to close explicitly

Close a file handle before anything that depends on the file being closed:

- before renaming a file you have just written (Windows servers refuse to rename an open file);
- before another connection or program reads it;
- when a write error that the server reports only at close must not go unnoticed.

```swift
let partial = "/home/alice/reports/.q3.csv.part"
let file = try await client.openFile([.write, .create, .exclusive], path: partial)
try await file.write(Data(csv.utf8))
try await file.close()    // the server has every byte, and the file is closed
try await client.rename(from: partial, to: "/home/alice/reports/q3.csv")
```

Close the client when the moment of disconnection matters, or to unblock a call that is stuck on a server that stopped
answering.

### Closing a connection that stopped responding

`close()` sends a goodbye that the server has to answer: `SSH_FXP_CLOSE` for a file handle, and the SFTP and SSH
shutdown for a client. A server that has stopped answering reads and writes will not answer that either. The goodbye
therefore gets a grace period, `client.teardownGracePeriod` (one second by default), after which SwiftSFTP drops the
socket regardless. Dropping the socket is what actually cleans up: the server then tears down its side of the
connection, file handles included. Once any call has given up waiting for the server, later closes skip the goodbye and
drop the socket straight away.

Two guarantees follow:

- **Closing takes at most the grace period, whatever `operationsTimeOut` is.** Cancelling a stalled download and
  closing its handle and its client takes about one second, whether `operationsTimeOut` is 5 seconds or 30.
- **`client.close()` works while another task is blocked inside libssh2.** It does not wait for that call: it shuts
  the socket down, which ends the call with an error. Any operation that task starts afterwards is a misuse, so cancel
  the task first when it would carry on.

```swift
let handle = try await client.openFile([.read], path: "/srv/media/large.bin")
let transfer = Task { try await handle.read(to: localURL) { _, _, _, _ in true } }

transfer.cancel()
_ = await transfer.result    // about 100 ms, even with the server silent

try? await handle.close()    // at most the grace period
try? await client.close()    // skips the goodbye and drops the socket
```

`close()` throws only when releasing a resource failed. A goodbye that ran out of time is not reported, because
everything was released anyway.

Raise `teardownGracePeriod` for links slow enough that a legitimate goodbye needs more than a second, or set it to
`.infinity` to let the goodbye run under `operationsTimeOut` alone. Zero, negative, and NaN values stop the process.
Forks inherit the value.

```swift
client.teardownGracePeriod = 3            // satellite link: give the goodbye a fair chance
client.teardownGracePeriod = .infinity    // no cap: bounded by operationsTimeOut alone
```

> **Warning:** With `.infinity`, `close()` waits for a call that is still blocked inside libssh2 instead of dropping
> the socket to get past it. With `operationsTimeOut: nil` as well, `close()` can then block for as long as the server
> stays silent.

---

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

[Cryptographic Utilities](CryptographicUtils.md#what-privatekeystringpassphrase-reads) lists the ciphers of encrypted
keys that are supported. `PrivateKey` also parses keys that SSH cannot authenticate with (Ed448, ML-DSA on its own, SLH-DSA, and
RSA keys under 1024 bits); the client initializer rejects them with `SFTPClientInvalidConfig.invalidPrivateKey`. To find
out beforehand, read the key's `validForSSHAuth`; see [Validating SSH Keys (Offline)](#validating-ssh-keys-offline).

---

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

---

## Navigating the Remote Filesystem

A relative path is relative to the working directory, which is usually the user's home directory. An empty path means
`"."`. Paths are normalized before use, and whitespace inside names is kept.

### Windows SFTP servers and path notation

SFTP always separates path components with `/`. **OpenSSH for Windows** exposes a drive path as `/C:/Users/...`, not
`C:\Users\...`. Convert Windows notation with `sftpPathFromWindows` before passing it to the client:

```swift
let remote = #"C:\Users\alice\Documents\report.pdf"#.sftpPathFromWindows
// "/C:/Users/alice/Documents/report.pdf"

try await client.upload(from: localURL, to: remote) { _, _, _, _ in true }
let entries = try await client.listDirectory(path: #"D:\data"#.sftpPathFromWindows)    // lists "/D:/data"
```

A relative Windows path stays relative (`#"docs\file.txt"#` becomes `"docs/file.txt"`), and a path that is already in
SFTP notation is only normalized. The client never rewrites drive letters on its own, so a Unix path such as
`/var/log` is never mistaken for a drive. `windowsPathFromSFTP` converts the other way, for commands sent to a Windows
shell; see [Paths on Windows](ShellAgent.md#paths-on-windows).

When you do not know how a server lays out its files, start from `currentWorkingDirectory` and list `"."`.

### Listing a directory

```swift
let documents = try await client.listDirectory(path: "Documents")    // relative to the working directory
let library = try await client.listDirectory(path: "/srv/media", recursive: true)
```

`listDirectory` returns a `[FileMetadata]`, in the order the server lists the entries, without `.` and `..`. With
`recursive: true`, each subdirectory's entries follow the subdirectory's own entry. Every entry is kept, including names
that differ only in Unicode normalization (`café` with a precomposed `é`, and with `e` followed by a combining accent):
servers hold those as different files, although `String` compares them as equal.

Each entry has:

| Property | Type | Example |
|----------|------|---------|
| `fileName` | `String` | `"intro.mov"` |
| `directory` | `String` | `"/srv/media/clips"` |
| `fullPath` | `String` | `"/srv/media/clips/intro.mov"` |
| `fileExtension` | `String?` | `"mov"`; the last extension only, so `"gz"` for `backup.tar.gz` |
| `attributes` | `FileAttributes` | Size, permissions, owner, and access and modification times |
| `isRegularFile`, `isDirectory`, `isSymLink` | `Bool` | The entry's type |

### Filtering and sorting listings

Arrays of `FileMetadata` have shortcuts for the usual filters and orders:

```swift
let photos = library.regularFiles
    .nonHidden
    .filter { ["jpg", "jpeg", "heic"].contains($0.fileExtension?.lowercased() ?? "") }
    .byName

let largestFirst = documents.regularFiles.bySize.reversed()
```

| Shortcut | Keeps or sorts |
|----------|----------------|
| `regularFiles`, `directories`, `nonDirectories` | Entries of that type, in their order |
| `nonHiddenInDirectory` | Entries whose own name does not start with `.` |
| `nonHidden` | Entries with no component of their path starting with `.`, so the contents of hidden directories go too |
| `byName`, `byPath`, `bySize` | Entries sorted by file name, full path, or size, ascending |
| `directoriesFirst` | Directories, then the rest, each group sorted by name |

The filters are also available on a `Set<FileMetadata>`.

### Inspecting a path

```swift
if let movie = try await client.statFile(path: "/srv/media/intro.mov", followLink: true) {
    let modified = Date(timeIntervalSince1970: TimeInterval(movie.attributes.modificationTime))
    print("\(movie.attributes.fileSize) bytes, modified \(modified)")
}
```

| Method | Returns `nil` when the path |
|--------|-----------------------------|
| `stat(path:followLink:)` | Does not exist |
| `statFile(path:followLink:)` | Does not exist, or is not a regular file |
| `statDirectory(path:followLink:)` | Does not exist, or is not a directory |

Any other failure, such as a permission error, is thrown. With `followLink: true`, a symbolic link reports the file it
points to; with `false`, it reports the link itself.

`currentWorkingDirectory` is the working directory as an absolute path, and `realPath(path:)` resolves any path to its
canonical absolute form, with `.`, `..`, and symbolic links resolved.

### Measuring a directory

```swift
let bytes = try await client.directorySize("/home/alice/backups")
print(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))
```

`directorySize(_:)` adds up the sizes of the regular files under a directory, in every subdirectory. An empty directory
measures `0`. Symbolic links are neither followed nor counted. A path that does not exist or is not a directory throws
`FileTransferErrors.remoteDirectoryNotFound`.

### Changing attributes

`setAttributes(path:…)` changes the attributes of a file, directory, or symbolic link. Only the arguments you pass are
sent:

```swift
// chmod 644
try await client.setAttributes(
    path: "/home/alice/site/index.html",
    permissions: [.ownerRead, .ownerWrite, .groupRead, .otherRead]
)

// Give an uploaded copy the original's modification date
let modified = try archive.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate ?? Date()
try await client.setAttributes(
    path: "/home/alice/backups/photos-2026.zip",
    date: (modification: modified, access: Date())
)
```

The other arguments are `size:` and `owner: (uid:, gid:)`. To build the request yourself, fill in a `FileAttributes`
and say which of its fields to send with `flags`:

```swift
var attributes = FileAttributes()
attributes.flags = [.permissions]
attributes.permissions = [.ownerRead, .ownerWrite]
try await client.setAttributes(path: "/home/alice/notes.txt", attributes: attributes)
```

SFTP timestamps are whole seconds. For an open file handle, use `file.set(…)`; see [File attributes](#file-attributes).

### Server information

```swift
let banner = try await client.banner     // "SSH-2.0-OpenSSH_9.9"
let latency = try await client.latency   // seconds for one round trip of a light SFTP request
```

---

## Working with Files

### Opening a file

`openFile(_:path:permissions:)` returns a file handle, an `any SFTPFileProtocol`. The flags say what it can do:

| Flag | Meaning |
|------|---------|
| `.read` | Open for reading |
| `.write` | Open for writing |
| `.append` | Write at the end of the file, wherever the position is |
| `.create` | Create the file if it does not exist |
| `.truncate` | Empty the file when opening it |
| `.exclusive` | Fail if the file exists already; use with `.create` |

The usual combinations are:

| To | Flags |
|----|-------|
| Read a file | `[.read]` |
| Create a new file, and fail if it exists | `[.write, .create, .exclusive]` |
| Create a file, or replace an existing one | `[.write, .create, .truncate]` |
| Add to the end of a file, creating it if needed | `[.write, .create, .append]` |

`permissions` apply only when the file is created; they default to the server's choice. Opening a directory throws
`FileTransferErrors.remotePathIsADirectory`, and opening a missing file without `.create` throws
`.remoteFileNotFound`.

### Reading

`readAll()` reads everything from the handle's position to the end of the file:

```swift
let file = try await client.openFile([.read], path: "/home/alice/config/settings.json")
let json = try await file.readAll() ?? Data()    // nil when there is nothing left to read
try await file.close()
```

To process a large file without holding all of it in memory, read it in chunks. `read(upTo:)` reads from the handle's
position and moves it forward. It returns fewer bytes at the end of the file, and `nil` once there is nothing left:

```swift
let log = try await client.openFile([.read], path: "/var/log/app.log")
var lineCount = 0
while let chunk = try await log.read(upTo: 1024 * 1024) {
    lineCount += chunk.reduce(0) { $1 == UInt8(ascii: "\n") ? $0 + 1 : $0 }
}
try await log.close()
```

`read()`, without an argument, reads up to `client.readAhead` bytes: 2 MiB by default.

`offset` is the position, and setting it seeks. Seeking sends nothing to the server: the next read or write starts
there.

```swift
// The last 4 KiB of a log
let log = try await client.openFile([.read], path: "/var/log/app.log")
let size = try await log.stat.fileSize
log.offset = size > 4096 ? size - 4096 : 0
let tail = try await log.read(upTo: 4096)
```

### Writing

`write(_:)` writes at the handle's position, moves it forward, and returns once the server has acknowledged every byte:

```swift
let log = try await client.openFile([.write, .create, .append], path: "/home/alice/logs/sync.log")
try await log.write(Data("\(Date()) sync finished\n".utf8))
try await log.fsync()    // ask the server to flush the file to its disk
try await log.close()
```

`read(upTo:)` and `write(_:)` take any size: libssh2 splits it into SFTP requests of about 32 KiB, and keeps several in
flight (see [Read-ahead](#read-ahead) and [Write-ahead](#write-ahead)). `fsync()` needs the `fsync@openssh.com`
extension; other servers throw `LibSSH2Error.sftp(status: .operationUnsupported)`.

### Positional reads and writes

`pread(upTo:at:)` and `pwrite(_:at:)` read and write at a given offset and leave `offset` where it was, like their
POSIX namesakes:

```swift
let tarball = try await client.openFile([.read], path: "/srv/backups/2026.tar")
let size = try await tarball.stat.fileSize
let firstHeader = try await tarball.pread(upTo: 512, at: 0)
let endMarker = try await tarball.pread(upTo: 1024, at: size - 1024)    // a tar file ends with two empty blocks
```

On a handle from an `SFTPClient` or an `SFTPSwarm`, the move, the read or write, and the move back happen without any
other call on the connection in between, so several tasks can share one handle safely. On a handle opened with
`.append`, the server decides where a `pwrite` lands; OpenSSH puts it at the end of the file.

### Read-ahead

Reads keep requests in flight ahead of the position, so one connection is not limited to one request per round trip.
`client.readAhead` is how many bytes: 2 MiB by default, as much as OpenSSH's `sftp` keeps in flight, and clamped to
the range 128 KiB to 8 MiB. A read keeps at most four times its own size ahead, so read at least `readAhead / 4` bytes
at a time to use all of it; the default download step, 512 KiB, is exactly that.

Requests sent ahead cannot be taken back. After a seek, a cancelled read, or a close, what was requested is still
transferred, and then dropped. When you know where your reads stop, pass that offset as `readAheadLimit`, and nothing
past it is requested, as the transfer methods do:

```swift
client.readAhead = 8 * 1024 * 1024    // a distant, fast server: keep libssh2's maximum in flight

// Read bytes 100 MiB ..< 164 MiB of a large file, and request nothing past them
let start: FileOffset = 100 * 1024 * 1024
let end: FileOffset = start + 64 * 1024 * 1024
file.offset = start
var range = Data()
while file.offset < end {
    let wanted = Int(min(end - file.offset, 4 * 1024 * 1024))
    guard let chunk = try await file.read(upTo: wanted, readAheadLimit: end) else { break }
    range.append(chunk)
}
```

On a link slower than about `readAhead` per second, closing a handle right after cancelling its read can take longer
than `teardownGracePeriod`: lower `readAhead`, or raise `teardownGracePeriod`. Forks inherit the value.

### Write-ahead

Writes keep requests on their way to the server ahead of its acknowledgements, so an upload is not limited to one
32 KiB request per round trip. `client.writeAhead` is how many bytes: 2 MiB by default, as much as OpenSSH's `sftp`
keeps in flight, and clamped to the range 32 KiB to 8 MiB. The SSH channel window that the server grants is a limit
too; OpenSSH grants 2 MiB.

Because `write(_:)` returns only once the server has acknowledged every byte, each call ends with the pipeline empty.
Write several times `writeAhead` per call to keep the connection busy. That is why the upload methods read 8 MiB per
step by default: at 30 ms of latency, that reaches about 40 MB/s on one connection, where 32 KiB writes reach about 1.

```swift
client.writeAhead = 8 * 1024 * 1024    // a distant, fast server that grants a wider window than OpenSSH
try await file.write(largeData)        // one call keeps the pipeline full until its last bytes
```

Requests already sent cannot be taken back either. A cancelled write leaves up to `writeAhead` bytes on their way to
the remote file, so resume from the remote file's size, not from the handle's position.

If the cancellation arrives while the socket is full, libssh2 may be in the middle of sending a packet, and sending any
other packet first would corrupt the session. The write therefore keeps sending that packet for up to
`teardownGracePeriod`. If the server takes nothing in that time, the client keeps the rest of the packet and sends it
first in its next call that sends anything, under that call's own timeout and cancellation. While the server still
takes no data, those calls fail with a timeout; once it takes data again, the connection carries on. Forks inherit the
value.

### File attributes

```swift
let attributes = try await file.stat    // size, permissions, owner, and times of the open file

try await file.set(
    owner: (uid: 1000, gid: 1000),
    date: (modification: Date(), access: Date()),
    permissions: [.ownerRead, .ownerWrite]
)

try await file.truncate(toSize: 0)    // or extend; the position moves back if it was past the new end
```

As with `setAttributes`, only the arguments you pass to `set` are sent. `file.set(_:)` takes a whole
`FileAttributes`, and `file.statFilesystem` describes the file system the file is on (see
[Filesystem Statistics](#filesystem-statistics)).

### Between a handle and a local file

A handle can stream to or from a local file, from its current position, for transfers that cover only part of a file:

```swift
// Save the first 2 MiB of a video, enough for a preview
let video = try await client.openFile([.read], path: "/srv/media/intro.mov")
try await video.read(to: previewURL, upTo: 2 * 1024 * 1024) { _, _, _, _ in true }
try await video.close()

// Write a local file into a remote one, from the handle's position on
let remote = try await client.openFile([.write, .create, .truncate], path: "/home/alice/data.bin")
try await remote.write(from: localURL) { _, _, _, _ in true }
try await remote.close()
```

`read(to:append:upTo:bufferSize:continuation:)` creates the local file, or appends to an existing one with
`append: true`. `write(from:startFromFileOffset:upTo:bufferSize:continuation:)` reads the local file from any offset.
Both return the number of bytes moved and report progress like the [transfer methods](#reporting-progress).
`read(from:)` and `write(to:)` copy between two remote handles the same way.

---

## Uploading and Downloading

`upload` and `download` move a whole file between the local file system and the server, with progress reports and the
option to resume. An `SFTPClient` writes the destination directly, over its one connection. An
[`SFTPSwarm`](#swarms-of-connections) does the same for small files, and sends larger ones in stripes over all of its
connections; see [Transfers over a swarm](#transfers-over-a-swarm).

### Upload

```swift
let archive = URL(fileURLWithPath: "/Users/alice/Backups/photos-2026.zip")

try await client.upload(from: archive, to: "/home/alice/backups/photos-2026.zip") { sent, total, _, _ in
    print("\(total > 0 ? sent * 100 / total : 100)%")
    return true    // return false to stop
}
```

- Missing parent directories of the destination are created first, and are **not** removed if the upload fails.
- With `resume: false`, the default, the destination must not exist: an existing file throws
  `FileTransferErrors.remoteFileAlreadyExists`, and a directory throws `.remotePathIsADirectory`. For `resume: true`,
  see [Resuming an interrupted transfer](#resuming-an-interrupted-transfer).
- `permissions` are requested when the remote file is created; by default, the server chooses.
- `bufferSize` is how much of the local file each step reads, 8 MiB by default. Each step waits for the server to
  acknowledge it, so steps several times `writeAhead` keep the connection busy (see [Write-ahead](#write-ahead)).

The full form takes all three of `resume`, `bufferSize`, and `permissions`, and overloads leave out any of them:

```swift
try await client.upload(
    from: archive,
    to: "/home/alice/backups/photos-2026.zip",
    resume: true,
    bufferSize: 16 * 1024 * 1024,
    permissions: [.ownerRead, .ownerWrite]    // 600
) { _, _, _, _ in true }
```

### Download

```swift
let destination = URL(fileURLWithPath: "/Users/alice/Downloads/photos-2026.zip")

try await client.download(from: "/home/alice/backups/photos-2026.zip", to: destination) { _, _, _, _ in true }
```

- The source must be a file; symbolic links are followed. A missing source throws
  `FileTransferErrors.remoteFileNotFound` (as does, on a swarm, one that is not a regular file), and a directory
  throws `.remotePathIsADirectory`.
- The destination's directory must exist. With `resume: false`, the default, the destination itself must not exist:
  an existing file throws `FileTransferErrors.localFileAlreadyExists`.
- `bufferSize` is how much each step reads from the server, 512 KiB by default.
- The overloads leave out `resume`, `bufferSize`, or both.

### Reporting progress

The last argument of every transfer is a `TransferProgress` callback:

```swift
public typealias TransferProgress = (FileSize, FileSize, Int, TimeInterval) async -> Bool
// (bytesTransferred, totalBytes, bytes since the previous call, seconds since the previous call)
```

Return `true` to carry on, or `false` to stop the transfer, which then throws `FileTransferErrors.transferCancelled`.
The callback is `async`, so it can update your interface on the main actor:

```swift
@MainActor final class TransferProgressModel {
    var fraction = 0.0
    var bytesPerSecond = 0.0
    var stopRequested = false
}

let model = TransferProgressModel()

try await client.download(from: "/srv/media/intro.mov", to: movieURL) { done, total, chunkBytes, chunkSeconds in
    await MainActor.run {
        model.fraction = total > 0 ? Double(done) / Double(total) : 1
        if chunkSeconds > 0 { model.bytesPerSecond = Double(chunkBytes) / chunkSeconds }
        return !model.stopRequested
    }
}
```

When the callback runs depends on the kind of transfer:

- A **transfer in place**, on an `SFTPClient` or a swarm, calls it after each step and waits for it before the next
  one, so keep it short. The handle methods, such as `read(to:)` and `write(from:)`, do the same.
- A swarm's **striped transfer** calls it from a task of its own, one call at a time and in order. No connection waits
  for it while moving a stripe: a connection waits only between stripes, for the callback to have seen the bytes it
  moved. A slow callback therefore slows the transfer only at stripe boundaries, and it can itself use the swarm, for
  example to `stat` a file. Bytes sent again after a broken connection are counted again, but `bytesTransferred` never
  exceeds `totalBytes`.

### Resuming an interrupted transfer

A transfer that `SFTPClient` did not finish (because it was cancelled, stopped by its callback, cut off by a dropped
connection, or killed with the process) leaves the destination holding what had arrived. Pass `resume: true` to
continue it: when the destination exists, its size is where the transfer starts again, and only the rest of the source
is read and appended to it. When the destination does not exist, `resume: true` changes nothing.

Neither method retries on its own: a failure that ends the call is thrown. A client whose connection dropped stays
broken, so each attempt below opens a client of its own:

```swift
func uploadPersistently(_ file: URL, to remotePath: String, attempts: Int = 5) async throws {
    for attempt in 1 ... attempts {
        do {
            let client = try await SFTPClient(
                location,
                hostKeyAcceptance: .publicKey(hostKey),
                authentication: credentials
            )
            try await client.upload(from: file, to: remotePath, resume: true) { _, _, _, _ in true }
            try await client.close()
            return
        }
        catch where attempt < attempts && !(error is CancellationError) {
            try await Task.sleep(nanoseconds: UInt64(attempt) * 2_000_000_000)    // 2 s, 4 s, 6 s, …
        }
    }
}
```

The same loop works with a swarm, which replaces broken connections itself and resumes in its own way; see
[Resuming a striped transfer](#resuming-a-striped-transfer).

> **Warning: resuming in place trusts the destination.** Its size is the only record of what arrived. Nothing checks
> that its bytes came from the same source, so resuming onto a file that holds something else, or after the source
> changed, appends to it and leaves a mixture of both. Where that matters, delete the destination and start over, or
> [verify the result](#verifying-a-transfer).

### Verifying a transfer

`compareFiles(local:remote:)` compares a local file with a remote one, byte for byte, on servers that offer no way to
hash a file:

```swift
let identical = try await client.compareFiles(local: archive, remote: "/home/alice/backups/photos-2026.zip")
```

It compares the sizes first, then reads both files in blocks of up to 1 MiB until a block differs. It returns `false`
when the sizes or a block differ, or when either file is missing or not a regular file. `compareFiles(_:_:)` compares
two remote files the same way.

Reading a whole large file back can take as long as sending it. For a spot check, compare part of it:

```swift
// Compare 5% of the file: the first block, the last, the middle, then the middles of each half, and so on
let looksIdentical = try await client.compareFiles(
    local: archive,
    remote: "/home/alice/backups/photos-2026.zip",
    scan: .bisection,
    minimumCoverage: 0.05
)
```

Below a `minimumCoverage` of `1.0`, `true` vouches only for the blocks compared. The `.bisection` order, the default,
spreads them evenly, and finds the usual ways two copies drift apart (truncation, an interrupted transfer, an append, a
changed header) early. On servers with a shell, the [shell agent](ShellAgent.md#calculating-a-remote-hash) can hash
the remote file without sending it back.

### Cancelling a transfer

There are two ways to stop a transfer, and they mean different things.

Returning `false` from the progress callback is a **cooperative stop**: the transfer stops before its next step, or, in
a swarm's striped transfer, within one stripe per connection. It unwinds cleanly and throws
`FileTransferErrors.transferCancelled`. Since it takes effect only between steps, it cannot stop a transfer whose
server has stopped sending data.

Cancelling the Swift task is a **hard stop**, and works even then:

```swift
let transfer = Task {
    try await client.download(from: "/srv/media/large.bin", to: localURL) { _, _, _, _ in true }
}

// Later, when the user taps Cancel:
transfer.cancel()

do {
    try await transfer.value
}
catch is CancellationError {
    // The transfer stopped.
}
```

libssh2 cannot interrupt a blocking call from another thread, so SwiftSFTP runs blocking reads and writes in short
slices of 100 ms on a dedicated queue, and checks for cancellation between them. Cancellation therefore takes effect
within about one slice, not after `operationsTimeOut`, and blocking libssh2 calls never occupy a thread of Swift's
cooperative pool. `read`, `write`, `fsync`, `stat`, and the transfer methods all work this way.

What a stopped transfer leaves behind:

| | |
|---|---|
| Transfers in place | The destination holds what arrived, and its size is where `resume: true` continues. A download writes the data it already received to the local file before the error is thrown; an upload's requests already sent still reach the remote file. |
| Striped transfers | The destination is untouched, because it appears only with the final rename. The temporary file stays, with how far it got recorded before the call returns, for a call with `resume: true` to continue; it is deleted if nothing usable arrived. See [Resuming a striped transfer](#resuming-a-striped-transfer). |
| Uploads | A write cut short in the middle of a packet first finishes sending it, for at most `teardownGracePeriod`, and otherwise before the next call that sends anything. |
| The connection | Still usable, once the server recovers. |

### Client-side remote copy

`copyClientSide` copies a remote file to another remote path by reading it into the client and writing it back:

```swift
try await client.copyClientSide(
    from: "/home/alice/reports/q3.csv",
    to: "/home/alice/archive/2026/q3.csv",    // missing directories are created
    permissions: [.ownerRead, .ownerWrite]
) { _, _, _, _ in true }
```

The destination must not exist. The data crosses the network twice, so for large files prefer a
[server-side copy](ShellAgent.md#server-side-copy) with the shell agent, where the bytes never leave the server.

---

## Swarms of Connections

An `SFTPSwarm` is a set of SFTP connections to one server, kept open and used as one client. It conforms to
`SFTPClientProtocol`, so code written against the protocol works with a client and a swarm alike.

One connection's throughput is capped by the data it keeps in flight: roughly `readAhead` or `writeAhead` per round
trip. At the 2 MiB default, that is about 67 MiB/s on a 30 ms link and 20 MiB/s on a 100 ms link, however fast the
link is. More connections add more data in flight, so they help where round trips are long, where the server limits
what one session can do, or where the link carries more than one connection keeps busy. On a link that one connection
already fills, more connections only add handshakes; [auto-tune](#finding-the-best-number-of-connections) measures
which case you are in.

### Creating a swarm

```swift
let client = try await SFTPClient(location, hostKeyAcceptance: .publicKey(hostKey), authentication: credentials)
let swarm = try await SFTPSwarm(client, numberOfForksToCreate: 3)    // four connections in all

try await swarm.upload(from: movie, to: "/home/alice/videos/holiday.mp4") { _, _, _, _ in true }
```

The swarm owns `client` from then on, and closes it with the others. Forks that fail to log in are retried as the
swarm's [options](#broken-connections) say. When one still fails, the forks already made are closed, `client` stays
yours and open, and the error is thrown. Forks are opened at most four at a time, because sshd drops connections that
have not logged in yet beyond its `MaxStartups` (10 by default).

Two other initializers:

```swift
// From clients you already have: logged in to the same server, and each listed once
let second = try await client.fork()
let pair = try await SFTPSwarm([client, second])

// One new connection, with the parameters of SFTPClient's initializer; add more with increaseClients(_:)
let single = try await SFTPSwarm(location, hostKeyAcceptance: .publicKey(hostKey), authentication: credentials)
```

An empty list, a client listed twice, or a swarm inside a swarm stops the process; a closed client is a misuse.

Some `SFTPClient` methods have default arguments that a swarm, or any value typed `any SFTPClientProtocol`, does not
have. Pass them in full there: `listDirectory(path:recursive:)`, `stat(path:followLink:)`,
`openFile(_:path:permissions:)`, `createDirectory(path:makePath:mode:)`, and `renameNonPosix(from:to:options:)`. The
transfer methods have their shorter forms everywhere.

### Settings shared by every connection

`timeout`, `teardownGracePeriod`, `readAhead`, `writeAhead`, and the keepalive apply to every connection, including
those that join later:

```swift
swarm.readAhead = 8 * 1024 * 1024    // every connection, now and later
try await swarm.setKeepAlive(every: 30)
```

Setting one returns at once. An idle connection takes the new value straight away, a busy one once its call ends, and
one that joins later before its first operation. A new swarm takes its settings from its first client, except the
keepalive, which you set on the swarm itself.

A [block-level cache](BlockLevelCache.md) is shared by every connection too. Attach it with `swarm.attachCache(_:)`, or
make the swarm from a client that has one: a new swarm takes the cache of its first client, and its other clients drop
theirs. The connections track their open files together, so a rename or delete through one reaches the files open
through the others. `swarm.detachCache()` and `close()` detach the cache from all of them.

`smallFileThreshold` and `stripeSize` belong to the swarm rather than to its connections, and decide how it transfers
files; see [Transfers over a swarm](#transfers-over-a-swarm).

### Sharing out operations

Every operation, from a `stat` to one stripe of a transfer, goes to a connection that no other operation is using.
While every connection is busy, operations wait their turn, first come, first served:

```swift
// The three run at the same time, on different connections
async let photos = swarm.listDirectory(path: "/srv/photos", recursive: false)
async let videos = swarm.listDirectory(path: "/srv/videos", recursive: false)
async let backup: Void = swarm.download(from: "/srv/backups/2026.tar", to: archiveURL) { _, _, _, _ in true }
let (photoList, videoList, _) = try await (photos, videos, backup)
```

A transfer of a file larger than `smallFileThreshold` is split into stripes, each sent to the next free connection, so
one transfer uses every connection, and a short operation waits for one stripe at most, never for a whole transfer. A
striped transfer keeps as many stripes in flight as the swarm had working connections when it started. A transfer in
place holds one connection from start to end, as it would on a client.

Operations started at the same time run in no particular order, as they would on separate clients: renaming a file
while deleting it does whatever the server does with the two. Operations awaited one after the other run in that order.

### File handles

A handle from `openFile` stays on the connection it was opened on, without reserving it: other operations still use
that connection between the handle's own calls. The swarm opens a handle on the idle connection with the fewest open
handles, and does not close a connection while handles opened through it are open, except in `close()`.

### Transfers over a swarm

A swarm chooses how to move each file:

- A file of `smallFileThreshold` bytes or less, 10 MiB by default (`SFTPSwarm.defaultSmallFileThreshold`), moves **in
  place** over one connection, exactly as on an `SFTPClient`: there is no temporary file, and `resume: true` appends.
- A larger file whose destination exists already is continued in place over one connection when `resume` is `true`,
  as an `SFTPClient` would continue it. With `resume: false`, the call throws
  `FileTransferErrors.remoteFileAlreadyExists` for an upload and `.localFileAlreadyExists` for a download, as on a
  client.
- Any other file moves **in stripes** of `stripeSize` bytes, 8 MiB by default (`SFTPSwarm.defaultStripeSize`), handed
  out in order to whichever connection is free, so every connection takes part. The stripes go into a temporary file
  beside the destination, which is renamed onto the destination once complete: the destination appears only whole.
  An interrupted striped transfer can be [resumed](#resuming-a-striped-transfer) from that temporary file.

```swift
swarm.smallFileThreshold = 64 * 1024 * 1024    // stripe only files above 64 MiB
swarm.smallFileThreshold = 0                   // stripe every file that is not empty
swarm.smallFileThreshold = .max                // never stripe: move every file in place
swarm.stripeSize = 16 * 1024 * 1024            // each connection moves 16 MiB at a time
```

`stripeSize` is the unit that one connection moves at a time, and also the unit of resuming: the stripes in flight when
a transfer is interrupted are sent again by the next call, so larger stripes repeat more. Values below one stop the
process. `bufferSize` keeps its meaning inside a stripe, as the size of each read and write step. Both properties
belong to the swarm, not to its connections, and the swarm's `fork()` copies them.

#### Temporary files

The temporary file is named `<hash>.rmt.tmp`, where the hash is the first 128 bits of the SHA-256 of the destination's
file name, written in uppercase Crockford Base32 (26 characters). It lives in the destination's directory: on the
server for an upload, and on disk for a download. Because the name depends only on the destination, a retry finds the
file an interrupted attempt left, and a thousand failed attempts at one file leave one temporary file behind. While
the transfer runs, a listing of the directory shows the temporary file instead of the destination.

The temporary file is allocated at full size, and carries a trailer past the payload. The trailer records the
destination's name, the payload's size, the source's modification time, and how much of the payload has arrived. It is
cut off before the rename, and the destination is checked again just before the rename.
[Resumable trailer format](ResumableTrailerFormat.md) describes its layout. `permissions` are requested when the
temporary file is created, and the rename keeps them.

A striped upload needs a server that shrinks a file with `SETSTAT`, to cut the trailer off. When the server refuses, or
accepts the request and does nothing, the upload throws `FileTransferErrors.resumableTruncateUnsupported`: the file is
not renamed into place, and its temporary file is kept with the whole payload marked as arrived, so once the server is
fixed, the next upload with `resume: true` finishes it without sending the payload again. With such a server, set
`smallFileThreshold` to `.max`. Every file then moves in place, which needs no truncation; what you give up is resuming
from a temporary file, and spreading one transfer over the swarm.

#### Resuming a striped transfer

A striped transfer that is interrupted (cancelled, stopped by its callback, cut off by a dropped connection, or killed
with the process) leaves its temporary file behind on purpose. The next call with the same source and destination and
`resume: true` sends only what is missing; with `resume: false`, it deletes the temporary file and starts over:

```swift
try await swarm.download(from: "/home/alice/backups/photos-2026.zip", to: destination, resume: true) { _, _, _, _ in
    true    // continues the temporary file that an interrupted download left, if there is one
}
```

A swarm sends a stripe that failed on a broken connection again on another connection, up to three times in all (see
[Broken connections](#broken-connections)). A failure that ends the call is thrown, as on a client.

A partial file is continued only when the destination name, the payload size, and the source's modification time
recorded in its trailer still match: the local file's modification time for an upload, and the remote file's for a
download. Anything else is treated as another transfer's leftovers: the partial file is deleted and the transfer starts
from zero, without an error.

Stripes are handed out in order, so the gaps an interruption leaves are near the end of the payload, and one number in
the trailer, the *valid prefix*, says how many bytes from the start can be trusted. It grows only once every stripe
before that point is on the destination (acknowledged by the server for an upload, written to the local file for a
download), and it is written at most once a second. An interruption therefore costs the stripes that were in flight,
plus, after an error or a crash, those finished since the last update. Progress starts where the partial file left
off: a transfer resumed at 80% reports about 80% on its first callback.

What happens to the temporary file:

| What happened | The temporary file |
|---------------|--------------------|
| A stop: the task was cancelled, or the callback returned `false` | Kept, with the valid prefix written once more |
| An error: network, server, local I/O, short read or write | Kept, with the valid prefix as last written |
| A crash or a kill | Kept, with the valid prefix as last written |
| A stop or an error while the valid prefix is still zero | Deleted: there is nothing to resume |
| The next call passes `resume: false` | Deleted by that call, which starts from zero |
| The trailer is corrupt, or the source no longer matches | Deleted by the next call with `resume: true`, which starts from zero without an error |
| The trailer is of a version this release does not read | Kept by a call with `resume: true`, which throws `FileTransferErrors.resumableTrailerVersionUnsupported` |
| Every byte arrived, but the server would not cut the trailer off | Kept with the whole payload marked valid; the call throws `FileTransferErrors.resumableTruncateUnsupported` |
| The transfer completed | Trailer cut off, then renamed onto the destination |

To start over on purpose, pass `resume: false`, or delete the temporary file: the `path` of
`resumableTrailerVersionUnsupported` names it, and the sweeps [below](#cleaning-up-abandoned-temporaries) remove those
left too long.

> **Warning: a source that changed but kept its size and modification time resumes as if unchanged.** A transfer is
> identified by name, size, and modification time, never by a hash of the content. SFTP reports modification times in
> whole seconds, so a remote file replaced within the same second by another of the same size passes the check, and
> the resumed download mixes old content with new. Where that matters, pass `resume: false`, or
> [verify the result](#verifying-a-transfer).

#### Transfers to the same destination

Two transfers to one destination at the same time corrupt each other, unless SwiftSFTP sees both:

- A second striped upload to a destination that the same swarm is uploading to, and a second striped download to a
  local file that the same process is downloading to, fail at once with `FileTransferErrors.transferAlreadyInProgress`.
- Transfers through other swarms, other processes, or other machines are not detected up front. They find the same
  temporary file, and replace or interleave each other's stripes.
- Before publishing, an upload checks that the temporary file still belongs to a transfer of its own source, by the
  name, size, and modification time in its trailer, and throws `transferAlreadyInProgress` when it does not. That check
  cannot tell apart two uploads of the same source, which is the usual case. One of them can then publish the other's
  temporary file before every stripe reached it, with zeros where stripes are missing, while the other's writes still
  in flight land in the published file, past its end too.
- Transfers in place are not checked at all.

Keeping transfers to one destination from overlapping is the caller's job: serialize them yourself.

#### Cleaning up abandoned temporaries

```swift
let week: TimeInterval = 7 * 24 * 60 * 60

// Remote: temporary files that striped uploads into this directory left behind
let sweptRemote: [String] = try await swarm.cleanupResumableUploads(in: "/home/alice/backups", olderThan: week)

// Local: temporary files that striped downloads into this directory left behind
let downloads = URL(fileURLWithPath: "/Users/alice/Downloads")
let sweptLocal: [URL] = try swarm.cleanupResumableDownloads(in: downloads, olderThan: week)
```

Each method lists one directory, without descending into subdirectories. It deletes every regular file that is named
like a striped transfer's temporary file (26 characters followed by `.rmt.tmp`) and was last modified more than `age`
seconds ago, and returns what it deleted. A file listed without a modification time is left alone, since its age is
unknown. A file that cannot be deleted is skipped, and the sweep goes on; only a failure to list the directory throws.
`age` must be finite and not negative.

Both methods are available on any `SFTPClientProtocol`, a plain client included. `cleanupResumableDownloads` uses no
connection; it lives on the client only because `.rmt.tmp` is a SwiftSFTP convention that `FileManager` knows nothing
about.

> **Warning:** Neither method reads the trailers of the files it deletes, so neither can tell a transfer abandoned for
> good from one that another process is writing right now. That is why `age` has no default. A running transfer keeps
> its temporary file's modification time fresh; an interrupted one does not, and staying resumable for days is the
> point. Choose `age` by how long an interrupted transfer should stay resumable, in hours or days, never by how long a
> transfer takes. Temporary files kept because their trailer is of another version are swept like any other once they
> are old enough. For the remote sweep, `age` is measured on the client's clock against modification times from the
> server's clock, so a server whose clock runs behind makes fresh temporary files look old enough to delete.

### Broken connections

A connection that fails with a network or session error (a socket error, a timeout, a lost session or SFTP channel) is
taken out of the swarm and replaced by a fork of a working connection. The operation that hit the error throws it, with
one exception: a striped transfer sends the failed stripe again on another connection, and does the same with the
steps that set the transfer up and finish it, up to three times in all. Every other operation throws, a transfer in
place included. An SFTP status such as a missing file or a refused permission, a local file error, and a cancellation
leave the connection in place.

The swarm never repeats a rename, a delete, or any other change on its own: the server may have applied it before the
connection broke. Repeat one yourself only when doing it twice is harmless.

`SwarmOptions.replaceBrokenConnections` says how a replacement is made: `tries` forks, `delay` seconds apart, the first
as soon as the connection breaks. The default is one try with no delay, and zero tries leaves broken connections
unreplaced. A negative `tries`, or a negative or non-finite `delay`, stops the process.

```swift
let swarm = try await SFTPSwarm(
    client,
    numberOfForksToCreate: 3,
    options: SwarmOptions(replaceBrokenConnections: (tries: 5, delay: 2))
)
```

File handles on a broken connection keep failing until you close them. When every connection broke and none could be
replaced, operations throw `SwarmError.noConnections(lastError:)`. With replacement on, each operation that arrives
then starts another round of replacement, so the swarm recovers once the server does.

`setKeepAlive` on a swarm configures every connection. A connection whose keepalive fails is replaced, and then
`onFailure` is called with the error.

### Growing and shrinking

```swift
let (healthy, setNumber) = await swarm.clientCount()
try await swarm.increaseClients(2)
try await swarm.decreaseClients(1)
```

`clientCount()` returns the connections taking work now, and the number the swarm keeps. `healthy` is lower than
`setNumber` while a broken connection waits for its replacement, and after every attempt to replace it failed.

`increaseClients(_:)` forks new connections from a working one, each retried as `replaceBrokenConnections` says. It
keeps the connections it could make; when some could not be made, it throws the last error, and `setNumber` grows only
by the ones that joined.

`decreaseClients(_:)` removes connections, the least busy first. Idle connections close before it returns; one still
running an operation, or holding open file handles, takes no new work and closes once it is free. Both methods take a
positive count, and the swarm keeps at least one connection; other values stop the process.

### Finding the best number of connections

`autoTuneForUpload` and `autoTuneForDownload` measure instead of guessing. Each round transfers a test file in stripes
of `stripeSize` bytes, whatever `smallFileThreshold` says, and times it:

```swift
let speeds = try await swarm.autoTuneForUpload(
    localFile: sample,                             // at least clientCountLimit × stripeSize bytes
    testFilePath: "/home/alice/tune-probe.bin",    // must not exist yet
    clientCountLimit: 8,
    maximumBackAndForths: 2
)
for (count, bytesPerSecond) in speeds.sorted(by: { $0.key < $1.key }) {
    print("\(count) connections: \(Int(bytesPerSecond / 1_048_576)) MiB/s")
}
let (_, best) = await swarm.clientCount()    // the swarm is left at the fastest count
```

The search starts at the swarm's number of connections, or at `clientCountLimit` if that is lower, and measures it.
Then it measures one connection more, and keeps adding one for as long as that is faster. When one more is not faster,
it measures the current number again, since the first result may have been a fluke, and moves up after all if the
repeat is slower than one more. Each such repeat is a *back and forth*, and `maximumBackAndForths` caps how many the
whole search makes. The search never goes below its starting number nor above `clientCountLimit`, and stops where the
server refuses another connection; to let it settle lower than the swarm is now, shrink the swarm with
`decreaseClients(_:)` first. The result holds the bytes per second measured for each number of connections, the last
measurement of each, and the swarm is left at the number the search found fastest.

For an upload, `testFilePath` must not exist (`FileTransferErrors.remoteFileAlreadyExists` otherwise); each round
uploads `localFile` there and deletes it, and missing parent directories are created and left. For a download,
`testFilePath` is the remote file that every round downloads into a local temporary file:

```swift
let speeds = try await swarm.autoTuneForDownload(
    testFilePath: "/home/alice/tune-probe.bin",
    createTestFileIfDoesNotExist: (create: true, size: 256 * 1024 * 1024),
    clientCountLimit: 8,
    maximumBackAndForths: 2
)
```

With `create: true`, a missing test file is first uploaded, filled with random bytes so that compression cannot flatter
the result, and deleted at the end. With `create: false`, a missing one throws `FileTransferErrors.remoteFileNotFound`.

Use a test file of at least `clientCountLimit` stripes (8 MiB each by default), ideally several times that, or there is
not enough work to share. Other operations on the swarm meanwhile share its connections and skew the measurements.
Each round is a full transfer, so tune once per network and keep the result: a later swarm can start at that number
with `numberOfForksToCreate: best - 1`.

### Closing a swarm

```swift
try await swarm.close()
```

`close()` closes every connection, busy ones included, and fails the operations waiting for one with
`SwarmError.closed`. File handles opened through the swarm close with their connections. Once every connection is
closed, it throws the first error that closing one raised, if any. Calling it again is allowed, and using a swarm after
`close()` is a misuse, as for a client. A swarm released without `close()` releases its connections, which close
themselves as released clients do.

`fork()` on a swarm creates an independent swarm with as many connections, the same options and settings
(`smallFileThreshold` and `stripeSize` included), and the same cache.

---

## Copying, Renaming, and Deleting

### Creating directories

```swift
try await client.createDirectory(
    path: "/home/alice/photos/2026/11",
    makePath: true,                                                  // create missing parents, like mkdir -p
    mode: [.ownerReadWriteExecute, .groupRead, .groupExecute]        // 750
)
```

A directory that exists already counts as success, and an existing file or link at the path throws
`FileTransferErrors.remotePathIsAFile`. On an `SFTPClient`, `mode` defaults to the server's choice.

### Renaming and moving

`rename(from:to:)` uses OpenSSH's `posix-rename@openssh.com` extension, which replaces an existing destination in one
step, as POSIX `rename` does. That makes it the way to publish a file only once it is complete:

```swift
let partial = "/home/alice/reports/.q3.pdf.part"
try await client.upload(from: report, to: partial) { _, _, _, _ in true }
try await client.rename(from: partial, to: "/home/alice/reports/q3.pdf")    // readers never see half a file
```

On a server without the extension, it throws `LibSSH2Error.sftp(status: .operationUnsupported)`. There,
`renameNonPosix(from:to:options:)` uses the standard SFTP rename:

```swift
try await client.renameNonPosix(from: "/uploads/old.txt", to: "/uploads/new.txt", options: [.overwrite, .atomic])
```

The options (`.overwrite`, `.atomic`, `.native`) exist only from version 5 of the SFTP protocol. OpenSSH and most other
servers speak version 3, which ignores them and refuses to rename onto an existing file.

### Deleting

```swift
try await client.deleteFile(path: "/home/alice/tmp/old.txt")       // a file or a symbolic link
try await client.deleteDirectory(path: "/home/alice/tmp/empty")    // an empty directory
try await client.delete(path: "/home/alice/tmp")                   // anything; a directory with all it contains
```

`delete(path:)` removes a directory with everything inside it, so use it with care. It does not follow symbolic links:
a link is deleted as a link, and what it points to stays. A path that does not exist is not an error.

### Copying

- [`copyClientSide`](#client-side-remote-copy) copies through the client, so it works on any server.
- The shell agent's [server-side copy](ShellAgent.md#server-side-copy) copies on the server, so the bytes never cross
  the network; it needs a shell on the server.

---

## Symlinks

```swift
try await client.createSymLink(path: "/srv/app/current", destination: "/srv/app/releases/2026-11-29")

let target = try await client.followLink(path: "/srv/app/current")
// "/srv/app/releases/2026-11-29"

let resolved = try await client.realPath(path: "/srv/app/current/config.yml")
// "/srv/app/releases/2026-11-29/config.yml"
```

`createSymLink(path:destination:)` creates the link at `path`, pointing to `destination`. `followLink(path:)` reads the
link's target as stored, which can be relative; `realPath(path:)` resolves a whole path, every link in it included.
`realPath` is a method of `SFTPClient`; the other two belong to `SFTPClientProtocol`.

---

## Filesystem Statistics

`filesystemStat(path:)` describes the file system that a path is on, as POSIX `statvfs` does:

```swift
let volume = try await client.filesystemStat(path: "/home/alice")
let freeBytes = volume.availableBlocks * volume.fragmentSize    // what this user may still write
let totalBytes = volume.blocks * volume.fragmentSize

let needed = try FileManager.default.attributesOfItem(atPath: archive.path)[.size] as? UInt64 ?? 0
guard needed < freeBytes else { throw UploadError.notEnoughSpace }
```

`FilesystemStat` also has `blockSize`, `freeBlocks` (including those reserved for the superuser), `files`,
`freeFiles`, `availableFiles`, `fileSystemID`, `flags`, and `maximumNameLength`. An open file handle gives the same
for its own file system with `file.statFilesystem`.

Both need OpenSSH's `statvfs@openssh.com` and `fstatvfs@openssh.com` extensions; on other servers, they throw
`LibSSH2Error.sftp(status: .operationUnsupported)`.

---

## Keeping the Connection Alive

Firewalls and NAT routers drop connections that stay idle too long. Keepalive messages keep a connection in use:

```swift
try await client.setKeepAlive(every: 30)    // seconds without traffic before a keepalive is sent
```

The interval is rounded up to whole seconds, and is at least two seconds. Zero, a negative value, a non-finite value,
or one too large for libssh2 stops the process. The first keepalive is sent before the method returns, and a failure
then is thrown.

A later failure stops the keepalives. To hear about it, pass a callback, which is then called once:

```swift
try await client.setKeepAlive(every: 30) { error in
    await connectionMonitor.connectionLost(error)    // for example, reconnect
}
```

`requestsReply: true` sets the SSH `want-reply` flag on each keepalive, so that the server answers it and traffic
flows in both directions. It does not make the callback wait for the answers, nor add a timeout for them: the callback
reports only failures to send. A connection that fails during an ordinary operation makes that operation throw, as
usual.

```swift
try await client.setKeepAlive(every: 30, requestsReply: true) { error in
    await connectionMonitor.connectionLost(error)
}
```

Calling `setKeepAlive` again replaces the configuration, and `disableKeepAlive()` stops the keepalives. Neither calls
the callback, and neither does closing the client.

```swift
try await client.setKeepAlive(every: 60)
try await client.disableKeepAlive()
```

---

## Shell Agent (Server-Side Operations)

`SSHShellAgent` runs commands on the server over the client's SSH session, in a persistent shell rather than the SFTP
subsystem. Copies, moves, archives, hashes, downloads from URLs, and `stat` with nanosecond timestamps then run on the
server, so the data never crosses the network:

```swift
let agent = try await client.shellAgent()    // detects the server's shell
try await agent.copy(from: "/srv/media/intro.mov", to: "/srv/backup/intro.mov")
let sha256 = try await agent.calculateHash(file: "/srv/backup/intro.mov", algorithm: .sha256)
try await agent.close()
```

The commands, the shells supported, and their requirements are in [Shell Agent](ShellAgent.md).

---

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
[Validating Existing Key Pairs](CryptographicUtils.md#validating-existing-key-pairs).

---

## Error Handling

### Errors, misuse, and impossible values

SwiftSFTP tells three kinds of failure apart:

- **Runtime errors** are thrown. A correct program has to expect them: a dropped connection, a rejected password, a
  missing remote file, an empty path typed by a user.
- **Misuse** of the library is a bug in the calling code. A debug build stops with an assertion failure where it
  happens, so that you find it. A release build throws a `MisuseError` instead, so that neither a made-up value nor a
  step that never ran reaches the caller as a success.
- **Impossible values**, which no correct program passes, stop the process with a precondition failure in every build;
  see [Preconditions](#preconditions).

| Misuse | Debug build | Release build |
|--------|-------------|---------------|
| Using a client, or a file handle or shell agent opened from it, after the client's `close()`, including an operation that was waiting for the connection when another task closed it | Assertion failure | Throws `MisuseError.clientUsedAfterClosing` |
| Using a file handle after its `close()` | Assertion failure | Throws `MisuseError.fileUsedAfterClosing` |
| Using a shell agent after its `close()` | Assertion failure | Throws `MisuseError.shellAgentUsedAfterClosing` |
| Using a swarm after its `close()` | Assertion failure | Throws `MisuseError.clientUsedAfterClosing` |

An operation already running when another task closes the client fails with the socket error that the close caused,
which is a runtime error. A shell agent whose command failed part way closes itself, and its later operations throw
`ShellAgentError.channelClosedAfterFailure`, a runtime error too. SwiftSFTP depends on no logging library and logs
nothing itself.

### Preconditions

These values stop the process in every build:

| Where | Value |
|-------|-------|
| `loginTimeOut`, `operationsTimeOut`, `timeout`, `teardownGracePeriod`, the `timeOut:` of `getServerHostKey` and `getServerPublicKey` | Zero, negative, or NaN; `.infinity` means no timeout |
| `setKeepAlive(every:)` | Zero, negative, NaN, infinite, or too large for libssh2; `nil` disables keepalives |
| `UserAuthentication` | An empty `.privateKeys([])` |
| `HostKeyAcceptance` | An empty `.publicKeys([])` |
| File handles | A `read(upTo:)` or `pread(upTo:at:)` of less than one byte |
| Transfers | A `bufferSize` or `chunkSize` below one; a local URL that is not a `file://` URL; a negative or non-finite `age` for `cleanupResumableUploads` or `cleanupResumableDownloads` |
| `compareFiles` | A `maximumBlockSize` of zero; a `minimumCoverage` outside `0 < minimumCoverage <= 1` |
| `SFTPSwarm` | A negative `numberOfForksToCreate`; an empty client list, a client listed twice, or a swarm inside a swarm; a count below one for `increaseClients` or `decreaseClients`, or one that would leave no connection; a `stripeSize` below one |
| `SwarmOptions`, auto-tune | A negative `tries`, or a negative or non-finite `delay`; a `clientCountLimit` below one, or a negative `maximumBackAndForths` |
| Shell agent | An empty input list (`tar`, `zip`, `sevenZip`, `concat`); a `compressionLevel` outside `0...9` |
| `ReferenceCache` and `InMemoryCacheStorage` | Negative sizes and intervals, and the other out-of-range values their documentation names |

### Configuration errors (`SFTPClientInvalidConfig`)

Thrown by `SFTPClient.preflightConfigurationCheck`, and by the initializer before it connects:

| Case | Cause |
|------|-------|
| `.invalidHostname` | The host name is empty or malformed |
| `.invalidPort` | The port is outside 1–65535 |
| `.invalidUsername` | The user name is empty |
| `.invalidPassword` | The password is empty |
| `.invalidPrivateKey(Error)` | A private key of a type that SSH cannot authenticate with |
| `.invalidHostKeyFormat(Error)` | A malformed `known_hosts` file or line, or a pinned key of an algorithm OpenSSH does not define |
| `.couldNotCreateSession(Error)` | libssh2 could not create a session |

### Authentication errors (`UserAuthenticationError`)

Thrown by the initializer after the handshake and the host key check, when the server does not accept the credentials:

| Case | Cause |
|------|-------|
| `.rejected(Error)` | The server rejected the credentials; with several private keys, the error is the last key's |
| `.noKeyMatchesServerAlgorithms(serverAlgorithms:)` | No private key can produce a signature algorithm that the server lists in `server-sig-algs`, so none was tried |

### Host key verification errors (`HostKeyVerificationError`)

Thrown by the initializer after the handshake, unless `hostKeyAcceptance` is `.acceptAny`:

| Case | Cause |
|------|-------|
| `.keyMismatch` | Keys are listed for the server, but it presented another one: possibly a man-in-the-middle attack |
| `.unknownHostKey` | No key is listed for the server |

### Transfer errors (`FileTransferErrors`)

| Case | Cause |
|------|-------|
| `.transferCancelled` | The progress callback returned `false` |
| `.localFileNotFound` | The local source file does not exist |
| `.localFileAlreadyExists(path:)` | The local destination exists already |
| `.shortWrite(expected:actual:)` | The server accepted fewer bytes than were sent |
| `.shortRead(expected:actual:)` | The source ended before the range to transfer was read, for example a remote file that shrank during a download |
| `.remoteFileNotFound(path:)` | The remote source does not exist, or is not a regular file |
| `.remoteDirectoryNotFound(path:)` | The remote directory does not exist, or is not a directory |
| `.remoteFileAlreadyExists(path:)` | The remote destination exists already |
| `.remotePathIsADirectory(path:)` | A file was expected, and the path is a directory |
| `.remotePathIsAFile(path:)` | A directory was expected, and the path is a file |
| `.resumableTrailerVersionUnsupported(version:path:)` | A swarm's striped transfer with `resume: true` found a temporary file whose trailer is of a version this release does not read, most likely written by another release of SwiftSFTP. The file at `path` is kept; pass `resume: false` or delete it to start over |
| `.resumableTruncateUnsupported(path:)` | A swarm's striped transfer moved every byte, but the server (or, for a download, the local file system) would not cut the trailer off, so the file was not renamed into place. Once the server is fixed, a call with `resume: true` finishes it without sending the payload again |
| `.resumableDestinationNameTooLong(byteCount:maximum:)` | The destination's file name is longer than the 4096 bytes a trailer can record; refused before anything is created |
| `.transferAlreadyInProgress(path:)` | Another striped transfer in this process is writing the same temporary file, or a striped upload found, as it finished, that another swarm or process had replaced its temporary file; see [Transfers to the same destination](#transfers-to-the-same-destination) |

### Swarm errors (`SwarmError`)

Thrown by `SFTPSwarm` operations, besides the errors of the connection an operation ran on:

| Case | Cause |
|------|-------|
| `.closed` | The swarm was closed while the operation waited for a connection |
| `.noConnections(lastError:)` | Every connection broke and none could be replaced; `lastError` is the most recent failure, of a connection or of an attempt to replace one |

### Shell agent errors (`ShellAgentError`)

Thrown by `shellAgent(shellType:)` and by `SSHShellAgent` operations:

| Case | Cause |
|------|-------|
| `.couldNotHeuristicallyDetectShellType` | The server's shell could not be identified as a supported one |
| `.hostDoesNotSupportOperation` | The server's shell family cannot do this, for example a hash algorithm it lacks |
| `.commandFailed(exitCode:stdout:stderr:)` | The remote command exited with a non-zero status |
| `.unexpectedOutput(String)` | The command's output could not be parsed, for example a hash line |
| `.invalidArgument(String)` | An empty path (to `stat`, or an archive or destination path), an empty download URL, or an unknown 7-Zip program name |
| `.channelClosedAfterFailure` | An earlier command failed part way and the agent closed itself; open a new agent |

### libssh2 errors (`LibSSH2Error`)

Errors from the SSH and SFTP layer. The ones you are most likely to meet:

| Case | Cause |
|------|-------|
| `.couldNotResolveHostname(hostname:message:)` | DNS does not know the host name |
| `.badSocket(_:)` | The server could not be reached, for example because it refused the connection |
| `.timeout(_:)` | An operation took longer than its timeout |
| `.keyExchangeFailure(_:)` | The SSH handshake failed, for example because client and server share no algorithm |
| `.socketDisconnect(_:)`, `.socketSend(_:)`, `.socketReceive(_:)` | The connection dropped |
| `.sftp(status:)` | The server refused an SFTP request, with a `LibSSH2SFTPStatus` such as `.noSuchFile`, `.permissionDenied`, `.fileAlreadyExists`, `.noSpaceOnFilesystem`, or `.operationUnsupported` (for an extension such as `fsync` or `statvfs`) |

Every case has a readable `description`.

### Handling errors in practice

When connecting, tell the user what to fix:

```swift
do {
    let client = try await SFTPClient(location, hostKeyAcceptance: .publicKey(hostKey), authentication: credentials)
    // …
}
catch is SFTPClientInvalidConfig {
    // The settings are wrong: point at the field to correct.
}
catch HostKeyVerificationError.keyMismatch {
    // The server's identity changed: warn the user, and do not connect.
}
catch UserAuthenticationError.rejected {
    // Wrong password or key: ask for the credentials again.
}
catch LibSSH2Error.couldNotResolveHostname, LibSSH2Error.badSocket, LibSSH2Error.timeout {
    // The server could not be reached: check the address, or try again later.
}
```

When transferring, tell apart what the user can act on:

```swift
do {
    try await client.upload(from: report, to: "/home/alice/reports/q3.pdf") { _, _, _, _ in true }
}
catch FileTransferErrors.remoteFileAlreadyExists {
    // Ask whether to replace it; if so, delete it and upload again.
}
catch LibSSH2Error.sftp(status: .permissionDenied) {
    // The account may not write there.
}
catch LibSSH2Error.sftp(status: .noSpaceOnFilesystem), LibSSH2Error.sftp(status: .quotaExceeded) {
    // The server's disk, or the account's quota, is full.
}
catch is CancellationError {
    // The user cancelled: nothing to report.
}
```
