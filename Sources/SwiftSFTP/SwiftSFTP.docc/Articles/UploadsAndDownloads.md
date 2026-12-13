# Uploading and Downloading

Move whole files between the local file system and the server, with progress, cancellation, and resuming.

## Overview

`upload` and `download` move a whole file between the local file system and the server, with progress reports and the
option to resume. An `SFTPClient` writes the destination directly, over its one connection. An
[`SFTPSwarm`](doc:Swarms) does the same for small files, and sends larger ones in stripes over all of its
connections; see [Transfers over a swarm](doc:Swarms#Transfers-over-a-swarm).

## Upload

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
  see [Resuming an interrupted transfer](doc:UploadsAndDownloads#Resuming-an-interrupted-transfer).
- `permissions` are requested when the remote file is created; by default, the server chooses.
- `bufferSize` is how much of the local file each step reads, 8 MiB by default. Each step waits for the server to
  acknowledge it, so steps several times `writeAhead` keep the connection busy (see [Write-ahead](doc:FileHandles#Write-ahead)).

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

## Download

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

## Reporting progress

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

## Resuming an interrupted transfer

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
[Resuming a striped transfer](doc:Swarms#Resuming-a-striped-transfer).

> Warning: Resuming in place trusts the destination. Its size is the only record of what arrived. Nothing checks
> that its bytes came from the same source, so resuming onto a file that holds something else, or after the source
> changed, appends to it and leaves a mixture of both. Where that matters, delete the destination and start over, or
> [verify the result](doc:UploadsAndDownloads#Verifying-a-transfer).

## Verifying a transfer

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
changed header) early. On servers with a shell, the [shell agent](doc:ShellAgent#Calculating-a-remote-hash) can hash
the remote file without sending it back.

## Cancelling a transfer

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
| Striped transfers | The destination is untouched, because it appears only with the final rename. The temporary file stays, with how far it got recorded before the call returns, for a call with `resume: true` to continue; it is deleted if nothing usable arrived. See [Resuming a striped transfer](doc:Swarms#Resuming-a-striped-transfer). |
| Uploads | A write cut short in the middle of a packet first finishes sending it, for at most `teardownGracePeriod`, and otherwise before the next call that sends anything. |
| The connection | Still usable, once the server recovers. |

## Client-side remote copy

`copyClientSide` copies a remote file to another remote path by reading it into the client and writing it back:

```swift
try await client.copyClientSide(
    from: "/home/alice/reports/q3.csv",
    to: "/home/alice/archive/2026/q3.csv",    // missing directories are created
    permissions: [.ownerRead, .ownerWrite]
) { _, _, _, _ in true }
```

The destination must not exist. The data crosses the network twice, so for large files prefer a
[server-side copy](doc:ShellAgent#Server-side-copy) with the shell agent, where the bytes never leave the server.
