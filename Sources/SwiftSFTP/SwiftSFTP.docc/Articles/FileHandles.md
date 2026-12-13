# Working with File Handles

Open a remote file, read and write it at any offset, and keep the connection busy while you do.

## Overview

A file handle is an open remote file, an ``SFTPFileProtocol``, with a position that reads and writes move forward. It
reads and writes in pieces of any size, and keeps several requests in flight so that one connection is not limited to
one request per round trip. To move whole files instead, see <doc:UploadsAndDownloads>.

## Opening a file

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

## Reading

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

## Writing

`write(_:)` writes at the handle's position, moves it forward, and returns once the server has acknowledged every byte:

```swift
let log = try await client.openFile([.write, .create, .append], path: "/home/alice/logs/sync.log")
try await log.write(Data("\(Date()) sync finished\n".utf8))
try await log.fsync()    // ask the server to flush the file to its disk
try await log.close()
```

`read(upTo:)` and `write(_:)` take any size: libssh2 splits it into SFTP requests of about 32 KiB, and keeps several in
flight (see [Read-ahead](doc:FileHandles#Read-ahead) and [Write-ahead](doc:FileHandles#Write-ahead)). `fsync()` needs the `fsync@openssh.com`
extension; other servers throw `LibSSH2Error.sftp(status: .operationUnsupported)`.

## Positional reads and writes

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

## Read-ahead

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

## Write-ahead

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

## File attributes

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
[Filesystem Statistics](doc:FileManagement#Filesystem-Statistics)).

## Between a handle and a local file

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
Both return the number of bytes moved and report progress like the [transfer methods](doc:UploadsAndDownloads#Reporting-progress).
`read(from:)` and `write(to:)` copy between two remote handles the same way.
