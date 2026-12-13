# Connections

Open a connection, choose its algorithms and timeouts, keep it alive, and close it.

## Overview

An ``SFTPClient`` is one SSH session with the SFTP subsystem started on it. Its initializer does all the work of
logging in, so a client that exists is ready to use. This article covers the options of that initializer, what
happens when a client is closed or released, and how to keep an idle connection open. Authentication and host keys
have an article of their own: <doc:Authentication>.

The examples assume `import SwiftSFTP` and `import Foundation`, and run in an `async throws` context.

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
opened and throws; see [Error Handling](doc:ErrorHandling).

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
| *(first, unlabeled)* | `TCPLocation` | — | Host name or IP address, and port; see [Locations and credentials as text](doc:Connections#Locations-and-credentials-as-text) |
| `hostKeyAcceptance` | `HostKeyAcceptance` | `.acceptAny` | Which host keys to trust; see [Host Key Verification](doc:Authentication#Host-Key-Verification) |
| `authentication` | `UserAuthentication` | — | User name and password or private keys; see [Authentication](doc:Authentication#Authentication) |
| `compressionPreference` | `(clientToServer: [CompressionAlgorithm], serverToClient: [CompressionAlgorithm])` | `([], [])` | Compression to offer in each direction; see [SSH compression](doc:Connections#SSH-compression) |
| `cipherPreference` | `(clientToServer: [CipherAlgorithm], serverToClient: [CipherAlgorithm])` | `recommendedCipherPreference` | Ciphers to ask for first in each direction; see [SSH cipher](doc:Connections#SSH-cipher) |
| `loginTimeOut` | `TimeInterval` | `10` | Limit for the whole login, in seconds; see [Timeouts](doc:Connections#Timeouts) |
| `operationsTimeOut` | `TimeInterval?` | `10` | Limit for each blocking call after login; `nil` or `.infinity` for none |
| `deinitErrorHandler` | `DeinitErrorHandler` | `debugPrintDeinitErrorHandler` | Receives failures of objects that close themselves; see [Closing and Releasing](doc:Connections#Closing-and-Releasing) |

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
| Goodbye | `client.teardownGracePeriod` | 1 s | How long `close()` waits for the server to answer; see [Closing a connection that stopped responding](doc:Connections#Closing-a-connection-that-stopped-responding) |
| Host key fetch | `timeOut:` of `getServerHostKey` and `getServerPublicKey` | 10 s | The one-off connection that fetches the key |

Every timeout takes a positive number of seconds, or `.infinity` for none. `operationsTimeOut` also takes `nil`, which
means the same as `.infinity`. Zero, negative, and NaN values stop the process (see [Preconditions](doc:ErrorHandling#Preconditions)).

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
write-ahead, and `deinitErrorHandler`, and shares the client's [block-level cache](doc:BlockLevelCache), if one is
attached.

To keep several connections open and share work between them, use an [`SFTPSwarm`](doc:Swarms) rather
than managing forks yourself.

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

> Warning: With `.infinity`, `close()` waits for a call that is still blocked inside libssh2 instead of dropping
> the socket to get past it. With `operationsTimeOut: nil` as well, `close()` can then block for as long as the server
> stays silent.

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
