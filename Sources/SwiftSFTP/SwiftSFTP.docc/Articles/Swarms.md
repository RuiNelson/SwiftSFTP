# Swarms of Connections

Keep several connections to one server open and use them as one client.

## Overview

An `SFTPSwarm` is a set of SFTP connections to one server, kept open and used as one client. It conforms to
`SFTPClientProtocol`, so code written against the protocol works with a client and a swarm alike.

One connection's throughput is capped by the data it keeps in flight: roughly `readAhead` or `writeAhead` per round
trip. At the 2 MiB default, that is about 67 MiB/s on a 30 ms link and 20 MiB/s on a 100 ms link, however fast the
link is. More connections add more data in flight, so they help where round trips are long, where the server limits
what one session can do, or where the link carries more than one connection keeps busy. On a link that one connection
already fills, more connections only add handshakes; [auto-tune](doc:Swarms#Finding-the-best-number-of-connections) measures
which case you are in.

## Creating a swarm

```swift
let client = try await SFTPClient(location, hostKeyAcceptance: .publicKey(hostKey), authentication: credentials)
let swarm = try await SFTPSwarm(client, numberOfForksToCreate: 3)    // four connections in all

try await swarm.upload(from: movie, to: "/home/alice/videos/holiday.mp4") { _, _, _, _ in true }
```

The swarm owns `client` from then on, and closes it with the others. Forks that fail to log in are retried as the
swarm's [options](doc:Swarms#Broken-connections) say. When one still fails, the forks already made are closed, `client` stays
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

## Settings shared by every connection

`timeout`, `teardownGracePeriod`, `readAhead`, `writeAhead`, and the keepalive apply to every connection, including
those that join later:

```swift
swarm.readAhead = 8 * 1024 * 1024    // every connection, now and later
try await swarm.setKeepAlive(every: 30)
```

Setting one returns at once. An idle connection takes the new value straight away, a busy one once its call ends, and
one that joins later before its first operation. A new swarm takes its settings from its first client, except the
keepalive, which you set on the swarm itself.

A [block-level cache](doc:BlockLevelCache) is shared by every connection too. Attach it with `swarm.attachCache(_:)`, or
make the swarm from a client that has one: a new swarm takes the cache of its first client, and its other clients drop
theirs. The connections track their open files together, so a rename or delete through one reaches the files open
through the others. `swarm.detachCache()` and `close()` detach the cache from all of them.

`smallFileThreshold` and `stripeSize` belong to the swarm rather than to its connections, and decide how it transfers
files; see [Transfers over a swarm](doc:Swarms#Transfers-over-a-swarm).

## Sharing out operations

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

## File handles

A handle from `openFile` stays on the connection it was opened on, without reserving it: other operations still use
that connection between the handle's own calls. The swarm opens a handle on the idle connection with the fewest open
handles, and does not close a connection while handles opened through it are open, except in `close()`.

## Transfers over a swarm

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
  An interrupted striped transfer can be [resumed](doc:Swarms#Resuming-a-striped-transfer) from that temporary file.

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

### Temporary files

The temporary file is named `<hash>.rmt.tmp`, where the hash is the first 128 bits of the SHA-256 of the destination's
file name, written in uppercase Crockford Base32 (26 characters). It lives in the destination's directory: on the
server for an upload, and on disk for a download. Because the name depends only on the destination, a retry finds the
file an interrupted attempt left, and a thousand failed attempts at one file leave one temporary file behind. While
the transfer runs, a listing of the directory shows the temporary file instead of the destination.

The temporary file is allocated at full size, and carries a trailer past the payload. The trailer records the
destination's name, the payload's size, the source's modification time, and how much of the payload has arrived. It is
cut off before the rename, and the destination is checked again just before the rename.
[Resumable trailer format](https://github.com/RuiNelson/SwiftSFTP/blob/main/Documentation/ResumableTrailerFormat.md) describes its layout. `permissions` are requested when the
temporary file is created, and the rename keeps them.

A striped upload needs a server that shrinks a file with `SETSTAT`, to cut the trailer off. When the server refuses, or
accepts the request and does nothing, the upload throws `FileTransferErrors.resumableTruncateUnsupported`: the file is
not renamed into place, and its temporary file is kept with the whole payload marked as arrived, so once the server is
fixed, the next upload with `resume: true` finishes it without sending the payload again. With such a server, set
`smallFileThreshold` to `.max`. Every file then moves in place, which needs no truncation; what you give up is resuming
from a temporary file, and spreading one transfer over the swarm.

### Resuming a striped transfer

A striped transfer that is interrupted (cancelled, stopped by its callback, cut off by a dropped connection, or killed
with the process) leaves its temporary file behind on purpose. The next call with the same source and destination and
`resume: true` sends only what is missing; with `resume: false`, it deletes the temporary file and starts over:

```swift
try await swarm.download(from: "/home/alice/backups/photos-2026.zip", to: destination, resume: true) { _, _, _, _ in
    true    // continues the temporary file that an interrupted download left, if there is one
}
```

A swarm sends a stripe that failed on a broken connection again on another connection, up to three times in all (see
[Broken connections](doc:Swarms#Broken-connections)). A failure that ends the call is thrown, as on a client.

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
`resumableTrailerVersionUnsupported` names it, and the sweeps [below](doc:Swarms#Cleaning-up-abandoned-temporaries) remove those
left too long.

> Warning: A source that changed but kept its size and modification time resumes as if unchanged. A transfer is
> identified by name, size, and modification time, never by a hash of the content. SFTP reports modification times in
> whole seconds, so a remote file replaced within the same second by another of the same size passes the check, and
> the resumed download mixes old content with new. Where that matters, pass `resume: false`, or
> [verify the result](doc:UploadsAndDownloads#Verifying-a-transfer).

### Transfers to the same destination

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

### Cleaning up abandoned temporaries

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

> Warning: Neither method reads the trailers of the files it deletes, so neither can tell a transfer abandoned for
> good from one that another process is writing right now. That is why `age` has no default. A running transfer keeps
> its temporary file's modification time fresh; an interrupted one does not, and staying resumable for days is the
> point. Choose `age` by how long an interrupted transfer should stay resumable, in hours or days, never by how long a
> transfer takes. Temporary files kept because their trailer is of another version are swept like any other once they
> are old enough. For the remote sweep, `age` is measured on the client's clock against modification times from the
> server's clock, so a server whose clock runs behind makes fresh temporary files look old enough to delete.

## Broken connections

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

## Growing and shrinking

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

## Finding the best number of connections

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

## Closing a swarm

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
