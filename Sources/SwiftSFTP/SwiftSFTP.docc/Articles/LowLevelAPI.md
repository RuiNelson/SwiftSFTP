# The libssh2 Layer

Call libssh2 directly, through thin Swift wrappers, for SSH work that the high-level API does not cover.

## Overview

``SFTPClient`` and the rest of the high-level API are built on a public layer that wraps the libssh2 C API one call at
a time. Use it for what SSH can do beyond SFTP and the shell agent: port forwarding, SCP, ssh-agent, keyboard-interactive
authentication, or a session you drive yourself.

The layer follows libssh2 closely, so libssh2's own [documentation](https://libssh2.org/docs.html) applies to it:

- **Handles** are `LibSSH2*` structures around libssh2's pointers: ``LibSSH2Session``, ``LibSSH2Channel``,
  ``LibSSH2SFTP``, ``LibSSH2SFTPHandle``, ``LibSSH2KnownHosts``, ``LibSSH2Agent``, and others. They own nothing:
  free each one with the call libssh2 has for it, such as ``SessionFree(session:)`` or ``ChannelFree(channel:)``.
- **Functions** are named after the C call they wrap, without the `libssh2_` prefix: `libssh2_session_init_ex` is
  ``SessionInit()``, `libssh2_channel_open_ex` is ``ChannelOpen(session:channelType:windowSize:packetSize:message:)``,
  and `libssh2_sftp_open_ex` is ``SFTPOpen(sftp:filename:flags:mode:openType:)``.
- **Errors** are thrown: a negative return code becomes a ``LibSSH2Error``, and an SFTP status a
  ``LibSSH2Error/sftp(status:)`` with its ``LibSSH2SFTPStatus``.
- **Constants** are Swift enumerations and option sets, such as ``LibSSH2SFTPFileOpenFlags`` and
  ``LibSSH2SessionMethodType``.
- **Threads.** The calls libssh2 documents as not thread-safe, such as ``SSHInit(noCrypto:)``, ``SessionInit()``, and
  ``SessionFree(session:)``, are serialized for you. Everything else follows libssh2's rule: use a session from one
  thread at a time.

The calls block, like the C functions they wrap, unless you make the session non-blocking with
``SessionSetBlocking(session:blocking:)``; a call that would block then throws ``LibSSH2Error/wouldBlock(_:)``. Call
them from a thread of your own rather than from Swift's cooperative thread pool.

### Running a command

This example connects, authenticates with a password, and runs a command over an `exec` channel:

```swift
import Foundation
import SwiftSFTP

try SSHInit()
defer { SSHExit() }

let session = try SessionInit()
let socket = try SessionHandshakeTCP(session: session, host: "sftp.example.com", port: 22)
defer {
    try? SessionFree(session: session)
    try? CloseSocket(socket)
}

// Compare this with the fingerprint you expect before sending any credentials.
let fingerprint = HostKeyHash(session: session, hashType: .sha256)

try UserAuthPassword(session: session, username: "alice", password: "s3cr3t")

let channel = try ChannelOpen(session: session, channelType: "session")
try ChannelProcessStartup(channel: channel, request: "exec", message: "uname -a")

var output = Data()
while true {
    let chunk = try ChannelRead(channel: channel, maximumLength: 32 * 1024)
    if chunk.isEmpty, ChannelEOF(channel: channel) { break }
    output.append(chunk)
}

try ChannelClose(channel: channel)
try ChannelWaitClosed(channel: channel)
let exitStatus = ChannelGetExitStatus(channel: channel)
try ChannelFree(channel: channel)

try SessionDisconnect(session: session, description: "Done")
print(exitStatus, String(decoding: output, as: UTF8.self))
```

Unlike the high-level API, nothing here checks the host key, honours task cancellation, or times out unless you set
a timeout with ``SessionSetTimeout(session:timeOut:)``.

### Compression

SSH compression is negotiated during the handshake, so turn it on before: call
``SessionFlag(session:flag:value:)`` with ``LibSSH2SessionFlag/compress`` after ``SessionInit()``, and before
``SessionHandshake(session:socket:)`` or ``SessionHandshakeTCP(session:host:port:noDelay:)``.
