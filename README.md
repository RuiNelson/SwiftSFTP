# SwiftSFTP

[![License](https://img.shields.io/badge/License-Apache%202.0-blue.svg)](LICENSE)

[![Apple](https://img.shields.io/badge/Apple-macOS%2012%2B%20%7C%20Mac%20Catalyst%2015%2B%20%7C%20iOS%2015%2B%20%7C%20visionOS%201%2B%20%7C%20watchOS%209%2B%20%7C%20tvOS%2015%2B-lightgrey?logo=apple&logoColor=white)](Package.swift)

[![Linux](https://img.shields.io/badge/Linux-glibc%20%7C%20musl-lightgrey?logo=linux&logoColor=white)](Scripts/LinuxBuild/build.sh) [![Android](https://img.shields.io/badge/Android-28+-lightgrey?logo=android&logoColor=white)](Scripts/AndroidBuild/build.sh) [![Windows](https://img.shields.io/badge/Windows-supported-lightgrey?logo=data:image/svg%2Bxml;base64,PHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAyNCAyNCI%2BPHBhdGggZmlsbD0id2hpdGUiIGQ9Ik0wIDBoMTEuNHYxMS40SDB6TTEyLjYgMEgyNHYxMS40SDEyLjZ6TTAgMTIuNmgxMS40VjI0SDB6TTEyLjYgMTIuNkgyNFYyNEgxMi42eiIvPjwvc3ZnPg%3D%3D)](.github/workflows/ci.yml)

[![Swift Package Manager](https://img.shields.io/badge/SPM-supported-orange.svg)](https://swift.org/package-manager/)
[![Release](https://img.shields.io/github/v/release/RuiNelson/SwiftSFTP)](https://github.com/RuiNelson/SwiftSFTP/releases)
[![CI](https://github.com/RuiNelson/SwiftSFTP/actions/workflows/ci.yml/badge.svg)](https://github.com/RuiNelson/SwiftSFTP/actions/workflows/ci.yml)

![SwiftSFTP Banner](Sources/SwiftSFTP/SwiftSFTP.docc/Resources/banner.svg)

SwiftSFTP is a modern, ergonomic Swift Package Manager library that wraps `libssh2` and `OpenSSL`. It provides a high-level `async/await` API for seamless SFTP file transfers and SSH-based interactions, while also exposing the underlying C APIs for advanced use cases.

Whether you need to quickly upload files, manage a remote filesystem, or build anything on top of SSH, SwiftSFTP offers a robust and asynchronous interface built on industry-standard libraries.

**Features:**

- **Ergonomic API**: High-level abstractions over SFTP and SSH functionalities using modern Swift concurrency (`async/await`).
- **Solid Base**: Built on top of `libssh2` and OpenSSL, compiled from pinned C sources by SwiftPM on every supported platform.
- **Fast**: Outperforms other Swift SFTP clients — 5.0× upload and 2.9× download over one connection, keeping up to 2 MiB in flight per connection; a swarm spreads large transfers over several connections when a link has headroom; see [Benchmarks](#benchmarks).
- **Resumable Transfers**: `upload` / `download` continue an interrupted transfer with `resume: true`. An `SFTPClient` writes the destination directly and appends what it is missing; a swarm sends a file above its `smallFileThreshold` (10 MiB by default) in stripes into a temporary file, renamed into place once complete, which the next call continues where it stopped; see [Uploading and Downloading](https://ruinelson.github.io/SwiftSFTP/documentation/swiftsftp/uploadsanddownloads).
- **Connection Swarms**: `SFTPSwarm` keeps several connections to one server open and uses them as one client: each operation goes to a free connection, large transfers are split into stripes across all of them, broken connections are replaced, and auto-tune finds the number of connections that is fastest; see [Swarms of Connections](https://ruinelson.github.io/SwiftSFTP/documentation/swiftsftp/swarms).
- **Block-Level Cache (optional)**: Keeps what a client reads from the server so that reading it again costs nothing: attach a `ReferenceCache` in two lines, choose the memory budget, replace the storage backend, or plug in a custom cache; see [Block-Level Cache](https://ruinelson.github.io/SwiftSFTP/documentation/swiftsftp/blocklevelcache).
- **Shell Agent**: Server-side copy, move, concatenation, hash, archive, download, nanosecond-resolution `stat` and related work over a persistent shell on the same session, without hauling the payload over the network; see [Shell Agent](https://ruinelson.github.io/SwiftSFTP/documentation/swiftsftp/shellagent).
- **AVFoundation Playback**: The optional `SwiftSFTPAVFoundation` product streams remote media into `AVPlayer` over one connection or a swarm, with seeking, parallel reads and read-ahead; see [AVFoundation Playback](#avfoundation-playback).
- **EXIF Metadata**: The optional `SwiftSFTPEXIFKit` product reads, edits and removes the EXIF of remote images with [EXIFKit](https://github.com/RuiNelson/EXIFKit), reading only the byte ranges that hold metadata; see [EXIF Metadata](#exif-metadata).
- **Cryptographic Utilities**: OpenSSL helpers to validate user keys and `known_hosts` host keys, plus key generation and conversion for Ed25519, Ed448, ECDSA, RSA, ML-DSA, SLH-DSA and the post-quantum ML-DSA-44 + Ed25519 composite (`ssh-mldsa44-ed25519`), which also authenticates as a user and host key; see [Cryptographic Utilities](https://ruinelson.github.io/SwiftSFTP/documentation/swiftsftp/cryptographicutilities).
- **Low-Level Access**: Fully exposed `libssh2` wrappers (Layer 0), allowing users to expand functionality or perform other non-SFTP related SSH tasks.

## Cookbook

Here is a quick-start example showing how to connect, navigate, and upload files using SwiftSFTP:

```swift
import SwiftSFTP
import Foundation

// - Instantiate an SFTP client: this connects and logs in
let myClient = try await SFTPClient("sftp://bulbasaur:pass123@localhost:6922")
    // supports IPv4, IPv6,
    //          host key validation,
    //          private key auth (one or more),
    //          client-to-server and server-to-client compression
    //          client-to-server and server-to-client cipher
    //          timeouts, etc.
    // check reference documentation!

// - Check server banner
let banner = try await myClient.banner
print(banner)

// - Get the home directory
let home = try await myClient.currentWorkingDirectory
print(home)

// - List a directory
let contents = try await myClient.listDirectory(path: "./Fixtures")

// - Open a file handle
if let largestFile = contents.bySize.last {
    let myFileHandle = try await myClient.openFile([.read], path: largestFile.fullPath)

    // Read first bytes
    let firstBytes = try await myFileHandle.read(upTo: 1024)
    
    // Seek
    myFileHandle.offset = 2048
    // ...

    // Optional: a released handle closes itself. Close it when the outcome matters, such as before a rename.
    try await myFileHandle.close()
}

// - Upload a file with progress tracking
let localFile = URL(fileURLWithPath: "myfile.zip")
try await myClient.upload(from: localFile, to: "/home/bulbasaur/myfolder/myfile.zip") 
    { doneBytes, totalBytes, lastBlockBytes, lastBlockTime in
        // Return true/false to continue/terminate the upload

        let progress = ((Double(doneBytes) / Double(totalBytes)) * 100).rounded()
        let speed = (Double(lastBlockBytes) / Double(lastBlockTime)).rounded()

        print("Completed \(progress)% at \(speed) B/s")

        return true
    }

// - Delete a file or directory with everything in it (less radical methods available)
try await myClient.delete(path: "myfolder")

// - Close the connection (optional: a released client closes itself, without waiting for the server)
try await myClient.close()
```

The example requests zlib compression in both directions, with automatic fallback to `.none` if the server does not
support it. Check `myClient.compression` for the negotiated algorithms.

Closing is optional for clients, files, and shell agents: release one and it closes itself, reporting any failure to the
client's `deinitErrorHandler`. Using one after `close()` is a bug in the calling code, so debug
builds stop there with an assertion failure, and release builds throw `MisuseError`. See
[Closing and releasing](https://ruinelson.github.io/SwiftSFTP/documentation/swiftsftp/connections#Closing-and-Releasing) and
[Errors, misuse, and impossible values](https://ruinelson.github.io/SwiftSFTP/documentation/swiftsftp/errorhandling#Errors-misuse-and-impossible-values).

The full documentation, with guides and the API reference, is at
[ruinelson.github.io/SwiftSFTP](https://ruinelson.github.io/SwiftSFTP/documentation/swiftsftp). The guides:

- [Getting Started](https://ruinelson.github.io/SwiftSFTP/documentation/swiftsftp/gettingstarted) — adding the package, and a first connection.
- [Connections](https://ruinelson.github.io/SwiftSFTP/documentation/swiftsftp/connections) — every option, timeouts, compression, ciphers, closing, and keepalive.
- [Authentication and Host Keys](https://ruinelson.github.io/SwiftSFTP/documentation/swiftsftp/authentication) — passwords, private keys, and verifying the server.
- [Managing Remote Files](https://ruinelson.github.io/SwiftSFTP/documentation/swiftsftp/filemanagement) — listing, attributes, renaming, deleting, and symlinks.
- [Working with File Handles](https://ruinelson.github.io/SwiftSFTP/documentation/swiftsftp/filehandles) — reading and writing at any offset, read-ahead and write-ahead.
- [Uploading and Downloading](https://ruinelson.github.io/SwiftSFTP/documentation/swiftsftp/uploadsanddownloads) — progress, cancellation, resuming, and verifying.
- [Swarms of Connections](https://ruinelson.github.io/SwiftSFTP/documentation/swiftsftp/swarms) — several connections used as one client, and striped transfers.
- [Shell Agent](https://ruinelson.github.io/SwiftSFTP/documentation/swiftsftp/shellagent) — server-side copy, move, archives, hashes, and `stat`.
- [Block-Level Cache](https://ruinelson.github.io/SwiftSFTP/documentation/swiftsftp/blocklevelcache) — caching what a client reads.
- [Cryptographic Utilities](https://ruinelson.github.io/SwiftSFTP/documentation/swiftsftp/cryptographicutilities) — generating, converting, and validating keys.
- [Error Handling](https://ruinelson.github.io/SwiftSFTP/documentation/swiftsftp/errorhandling) — what each error means, and how to react to it.
- [The libssh2 Layer](https://ruinelson.github.io/SwiftSFTP/documentation/swiftsftp/lowlevelapi) — calling libssh2 directly.
- [Migrating from SwiftSFTP 3.24 to 4.0](https://ruinelson.github.io/SwiftSFTP/documentation/swiftsftp/migratingto4)
- [Playing Media](https://ruinelson.github.io/SwiftSFTP/documentation/swiftsftpavfoundation/playingmedia) and
  [Reading and Editing Image Metadata](https://ruinelson.github.io/SwiftSFTP/documentation/swiftsftpexifkit/readingandeditingimagemetadata) — the optional
  integrations.

## AVFoundation Playback

Add the `SwiftSFTPAVFoundation` product to play remote audio or video on macOS, iOS, tvOS, visionOS, and Mac Catalyst:

```swift
import AVFoundation
import SwiftSFTP
import SwiftSFTPAVFoundation

// Use an authenticated client or swarm, and keep it open throughout playback. The connections of a swarm
// read different parts of the file at the same time.
let swarm = try await SFTPSwarm(client, numberOfForksToCreate: 3)
let item = await swarm.makePlayerItem(path: "/Videos/holiday.mp4")
let player = AVPlayer(playerItem: item)
player.play()

// Use an asset for metadata, asset options, or custom AVFoundation workflows. A plain SFTPClient works too,
// over its one connection.
let asset = await swarm.makeAsset(path: "/Videos/holiday.mp4")
```

Both methods are `async`, because an asset made from a swarm asks it for its connections: it gets one worker per
connection that takes work when it is created, and one from a plain client gets one worker. Each worker opens the file
read-only when it first fetches, through the swarm, which spreads the workers over its connections. The workers fetch
2 MiB pieces in parallel and read 8 MiB ahead of playback; pass `bufferSize:` and `readAhead:` to change either.
Playback and seeking never create a local copy. Releasing an asset or its player item cancels its pending reads and
closes its file handles. The caller still owns the client or swarm: keep it open until playback ends, since closing it
under a playing asset is a misuse. The media type is inferred from the filename; pass `contentType: .mpeg4Movie` for an
extensionless MP4. The adapter is unavailable on watchOS, Linux, and Android. See
[Integrations](https://ruinelson.github.io/SwiftSFTP/documentation/swiftsftpavfoundation/playingmedia) for read-ahead, lifetime, and error handling
details.

The [sample app](SampleApp/README.md) includes a SwiftUI player for macOS, iOS, and visionOS, using this checkout's
local package. Open `SampleApp/SFTP+AV/MediaPlayerOverSFTP.xcodeproj` in Xcode to run it.

## EXIF Metadata

Enable the package's `EXIFKit` trait and add the `SwiftSFTPEXIFKit` product to read, edit, and remove image metadata
with [EXIFKit](https://github.com/RuiNelson/EXIFKit). Reading fetches only the ranges that hold metadata, instead of
downloading the image:

```swift
import SwiftSFTP
import SwiftSFTPEXIFKit // Re-exports EXIFKit.

// Opens the file, reads the metadata and its thumbnail, and closes the file.
var metadata = try await client.imageMetadata(path: "/Photos/IMG_0001.HEIC")
print(metadata.make, metadata.dateTimeOriginal)
let thumbnail = try await metadata.readThumbnail()

// Edit in place, through a temporary file renamed over the original.
metadata.ifd0.set(tagID: Tag.artist, value: .ascii("Photographer"))
try await client.writeImageMetadata(metadata, path: "/Photos/IMG_0001.HEIC")

// Or remove the EXIF into another file.
try await client.removeImageMetadata(path: "/Photos/IMG_0001.HEIC", to: "/Shared/IMG_0001.HEIC")
```

The same operations exist on `SFTPFileProtocol` for handles you open yourself.
The product builds on every platform SwiftSFTP supports, including Linux and Android. See
[Integrations](https://ruinelson.github.io/SwiftSFTP/documentation/swiftsftpexifkit/readingandeditingimagemetadata) for editing, read options, lifetime, and errors.

## Adding SwiftSFTP to your Project

### Swift Package Manager

Add the following dependency to your `Package.swift` file:

```swift
dependencies: [
    .package(url: "https://github.com/RuiNelson/SwiftSFTP.git", from: "4.2.1")
]
```

Then, add `SwiftSFTP` to the dependencies of your target:

```swift
targets: [
    .target(
        name: "YourTargetName",
        dependencies: [
            .product(name: "SwiftSFTP", package: "SwiftSFTP"),
        ]
    )
]
```

For AVFoundation playback, use `.product(name: "SwiftSFTPAVFoundation", package: "SwiftSFTP")` as your target's
dependency. This product supplies both the `SwiftSFTP` and `SwiftSFTPAVFoundation` modules in one dynamic library.

For EXIF metadata, enable the `EXIFKit` trait and use `.product(name: "SwiftSFTPEXIFKit", package: "SwiftSFTP")`:

```swift
dependencies: [
    .package(url: "https://github.com/RuiNelson/SwiftSFTP.git", from: "4.2.1", traits: ["EXIFKit"])
]
```

The product supplies the `SwiftSFTP` and `SwiftSFTPEXIFKit` modules, with EXIFKit linked in and re-exported; don't add
EXIFKit's own product to the same target, which would link a second copy. The trait is disabled by default, so
packages that don't enable it never resolve or fetch EXIFKit; without it, the `SwiftSFTPEXIFKit` module is empty.

To reach very old servers (for example OpenSSH 5.x), enable the `LegacyAlgorithms` trait. It builds libssh2 with the
methods it disables by default: SHA-1 key exchange, `ssh-rsa` and `ssh-dss` host keys, SHA-1, MD5 and RIPEMD-160 MACs,
MD5-encrypted PEM keys, and the 3DES, Blowfish, RC4 and CAST ciphers.

```swift
dependencies: [
    .package(url: "https://github.com/RuiNelson/SwiftSFTP.git", from: "4.2.1", traits: ["LegacyAlgorithms"])
]
```

These methods are weak. The trait is disabled by default; when you enable it, restrict what a session offers with
`SessionMethodPreference` wherever the server does not need them. libssh2 has announced that it will remove these
methods in a later release, and the trait will stop having an effect then.

### Xcode

If you are using Xcode, you can directly add this repository as a Swift Package dependency in your project settings:

1. Navigate to **File > Add Package Dependencies...**
2. Enter the repository URL: `https://github.com/RuiNelson/SwiftSFTP.git`
3. Choose the version rule you prefer (e.g., "Up to Next Major Version") and click **Add Package**.
4. Make sure the `SwiftSFTP` product is added to your app target.

For AVFoundation playback, select `SwiftSFTPAVFoundation` as the product; it includes the `SwiftSFTP` module too.
For EXIF metadata, select `SwiftSFTPEXIFKit` and enable the package's `EXIFKit` trait (Xcode 26.4 or later); the
product includes the `SwiftSFTP` and EXIFKit modules too.

### Source distribution

SwiftPM builds libssh2 and the prepared OpenSSL C sources for the destination platform and architecture.
Consumers need neither system OpenSSL nor Perl/Make, build plugins, or an SDK signing
certificate. Xcode signs the built product as part of the application's normal signing.
The first build compiles OpenSSL; subsequent builds are incremental.

Libssh2 is built with SSH zlib compression support and links the platform's `libz`.
Apple SDKs, the Android NDK and Swift's Static Linux SDK (musl) provide it; glibc Linux builds require the zlib development
package (for example, `sudo apt-get install zlib1g-dev` on Debian/Ubuntu). Windows has no system zlib,
so SwiftPM compiles the pinned [zlib](https://github.com/madler/zlib) source (`Vendor/SwiftSFTP-libssh2/Vendor/zlib`, under the zlib license)
into SwiftSFTP, and Windows consumers need nothing installed.
Compression is disabled by default per session. Configure it with `compressionPreference` when creating an
`SFTPClient`; see [SSH compression](https://ruinelson.github.io/SwiftSFTP/documentation/swiftsftp/connections#SSH-compression). Layer 0 callers can enable it with
`SessionFlag(session: session, flag: .compress, value: true)` before the SSH handshake.

libssh2 asks for ChaCha20-Poly1305 first, which it computes in portable C. Where OpenSSL builds its assembly (64-bit Arm and
x86-64 on Apple platforms, Linux and Android), AES-GCM is faster and lighter on the CPU, so the default `cipherPreference`
asks for `.aes256GCM` there, and for `.chacha20Poly1305` on Windows and on 32-bit Arm and x86; see
[SSH cipher](https://ruinelson.github.io/SwiftSFTP/documentation/swiftsftp/connections#SSH-cipher).

OpenSSL preparation and its generated sources are maintained in
[SwiftSFTP-OpenSSL](https://github.com/RuiNelson/SwiftSFTP-OpenSSL), included here as
`Vendor/SwiftSFTP-OpenSSL`. SwiftPM fetches the nested submodules automatically;
use `git clone --recurse-submodules` when checking out this repository manually.

The package includes a privacy manifest for the SDK's file metadata access. Applications
remain responsible for their own data practices and privacy declarations.
See [OpenSSL source maintenance](Documentation/OpenSSLSourceBuild.md) for the pinned
configuration, the assembly, updating instructions, and the portable C fallback.

### Crypto coexistence

The `SwiftSFTP` product remains dynamically linked. Its OpenSSL public symbols use
SDK-private linker names, and its internal symbols are hidden, so another SDK's crypto
implementation cannot replace the calls inside SwiftSFTP. The OpenSSL headers use a
private package namespace rather than the
canonical `openssl/` include tree. Xcode embeds the SwiftSFTP framework for normal
SwiftPM product dependencies; there are no separate OpenSSL frameworks to embed.
See [packaging regression tests](Tests/Packaging/README.md) for a standalone
consumer test and the optional official MEGA artifact check.

## Benchmarks

On a Wi-Fi network, SwiftSFTP uploaded a 100 MiB file 5.0× faster and downloaded it 2.9× faster than
[Citadel 0.12.1](https://github.com/orlandos-nl/Citadel), another Swift SFTP library, over a single
connection. Much of that gap comes from how the two clients use the connection: SwiftSFTP keeps up to
2 MiB of data in flight per connection, while the Citadel transfer path used in this benchmark waits
for each request to be answered before sending the next. The numbers below show the difference; the
rest of the section explains when it matters, and when more connections help.

Citadel can achieve transfer speeds comparable to SwiftSFTP, but doing so requires substantial
implementation and tuning effort from the library's consumer. SwiftSFTP provides request pipelining
and its default 2 MiB read-ahead and write-ahead windows out of the box through `upload` / `download`,
so consumers get these optimizations without having to implement them themselves. These benchmarks
compare the transfer paths used here; they do not establish Citadel's maximum achievable throughput.

<p>
  <img src="Documentation/benchmark-upload.svg" alt="Animated upload throughput as a share of the raw TCP throughput iperf3 measured on the same link: iperf3 24.91 MiB/s (baseline, 100%), SwiftSFTP over one connection 24.88 MiB/s (99.9%), SwiftSFTP over a swarm of 3 connections 25.59 MiB/s (102.7%), Citadel 4.94 MiB/s (19.8%)" width="380" />
  <img src="Documentation/benchmark-download.svg" alt="Animated download throughput as a share of the raw TCP throughput iperf3 measured on the same link: iperf3 22.77 MiB/s (baseline, 100%), SwiftSFTP over one connection 22.53 MiB/s (99.0%), SwiftSFTP over a swarm of 3 connections 22.38 MiB/s (98.3%), Citadel 7.90 MiB/s (34.7%)" width="380" />
</p>

### How the test was run

The [`Benchmark`](Benchmark) executable transferred a 100 MiB file of random data between a Mac and an
SFTP server on the same Wi-Fi network (client ↔ access point ↔ server). Both libraries used the same
server, credentials, file, and network, and each was driven through its public API, with the exact
buffer sizes and options in the benchmark source. Every configuration ran three times; the fastest run
is reported, so an unrelated Wi-Fi hiccup is less likely to decide the result. Each transfer was
verified to have the expected 100 MiB size.

To show what the link itself can carry, [iperf3](https://iperf.fr) measured raw TCP throughput between the
same two machines for 15 seconds in each direction, with no SSH or SFTP involved. It is the baseline of
each chart. The link is not symmetric: it carried 209 Mbit/s (24.91 MiB/s) from the Mac to the server and
191 Mbit/s (22.77 MiB/s) back, which is why every client downloads more slowly than it uploads.

SwiftSFTP used its default 2 MiB read-ahead and write-ahead windows and was built with portable-C OpenSSL,
before OpenSSL's assembly was built (see [Source distribution](#source-distribution)). Random data
keeps compression from affecting the result.

### Results

Each chart starts with the iperf3 baseline (100%) and shows every client as a share of it. A dot runs back
and forth along its track at a speed proportional to the throughput, the baseline's dot making one round
trip per second, so a faster dot is a faster transfer. The SwiftSFTP dots use
plain `upload` / `download`, over one connection and over an `SFTPSwarm` of three connections, the count
`autoTuneForUpload` and `autoTuneForDownload` chose on this link. The time under each track is for the full
100 MiB file.

Over one connection, SwiftSFTP reaches 99.9% of the link's raw TCP throughput on upload and 99.0% on
download, despite SSH encryption and the SFTP protocol on top; Citadel reaches 19.8% and 34.7%. That makes
SwiftSFTP 5.0× as fast on upload and 2.9× as fast on download. Because one connection already fills this
link, the swarm has little left to gain: 102.7% on upload, a little above iperf3's single TCP stream since
three streams share the link, and 98.3% on download (see
[When more connections help](#when-more-connections-help)). The dots move only in
viewers that play animated SVG; with reduced motion requested, each one rests at the end of its track.

### Why one connection is faster

A **round trip** is the time between sending a request and receiving its reply. A client that sends one
request at a time can move roughly one request's worth of data per round trip. Send 512 KiB per round
trip over a link with 20 ms round trips and you get about 25 MiB/s, even if the link could carry much
more: the connection sits idle while each reply is in transit. Larger requests help, but only up to the
server's limits and SSH's flow-control window. Citadel's 0.12.1 upload path also splits each write into
32,000-byte requests, so it makes more round trips than its download path does; that helps explain why
the upload gap is larger than the download gap.

SwiftSFTP keeps a window of requests in flight instead:

- [`writeAhead`](https://ruinelson.github.io/SwiftSFTP/documentation/swiftsftp/filehandles#Write-ahead) (2 MiB by default) sends write requests before
  earlier writes are acknowledged.
- [`readAhead`](https://ruinelson.github.io/SwiftSFTP/documentation/swiftsftp/filehandles#Read-ahead) (2 MiB by default) requests bytes ahead of the
  position being read.

The server works on later requests while earlier replies travel back, so the round trip carries data
instead of leaving the link empty. The 2 MiB default is about what
[OpenSSH's `sftp`](https://man.openbsd.org/sftp.1) keeps outstanding (64 requests of up to 32 KiB).
Pipelining does not make the link itself faster; it keeps the link busy. On a short, fast connection the
gain is small. Over Wi-Fi or a long-distance link it can be the difference between a few MiB/s and tens
of MiB/s.

### When more connections help

An [`SFTPSwarm`](https://ruinelson.github.io/SwiftSFTP/documentation/swiftsftp/swarms) keeps several connections to one server
open and spreads each large transfer over them in stripes, each connection with its own in-flight window and TCP
congestion window. One connection's throughput is capped by its window:

    throughput ≈ window size ÷ round-trip time

At the 2 MiB default, one connection cannot exceed about 67 MiB/s on a 30 ms link or 20 MiB/s on a
100 ms link, however much bandwidth the link offers. The actual rate is the lower of that window limit
and the link's own capacity. More connections add windows, so they help when round trips are long, when
a server limits a single session, or when the link has more bandwidth than one window can keep busy.

Where the link itself is the limit, as on a busy Wi-Fi network, more connections share the same capacity
and add handshakes and coordination, so they can make a transfer slower. The right count is worth
measuring rather than assuming.

### What resumability costs

`upload` and `download` on an `SFTPClient`, and on a swarm for a file of `smallFileThreshold` (10 MiB by
default) or less, write the destination directly and keep no bookkeeping: `resume: true` continues from
the destination's current size. A swarm sends a larger file in stripes into a temporary file beside the
destination and renames it into place once complete. The temporary file is preallocated and carries a
small trailer past the payload, recording how many bytes from the start have arrived. That count is
rewritten at most once a second: eight bytes, sent on a connection the upload already uses, or written to
the local file of a download. The trailer is cut off with one truncation before the rename.

### Measure your own link

The best number of connections depends on the network, so `autoTuneForUpload` and `autoTuneForDownload`
measure it: they transfer a test file over a growing number of connections, leave the swarm at the
fastest, and return every measurement. Started from one connection on a link that one connection already
saturates, they normally stay at one. The [`Benchmark`](Benchmark) package ships the benchmark as the
`swift-sftp-benchmark` executable, now comparing SwiftSFTP over one connection and over a swarm with
Citadel, and auto-tune as `swift-sftp-autotune`:

```sh
swift build --package-path Benchmark -c release
swift run --package-path Benchmark -c release swift-sftp-benchmark --help
swift run --package-path Benchmark -c release swift-sftp-autotune --help
```

Use release builds for throughput measurements. See
[Finding the best number of connections](https://ruinelson.github.io/SwiftSFTP/documentation/swiftsftp/swarms#Finding-the-best-number-of-connections)
for the auto-tune API and [the Benchmark README](Benchmark/README.md) for server setup and options.

These figures describe one Wi-Fi network, one server, and one moment in November 2026. Interference,
round-trip time, server disk speed, SSH cipher, and other traffic all move them, so treat them as a
demonstration of the mechanism rather than a promise for your deployment.

## Documentation

The documentation is built with DocC from the catalogs in `Sources/*/*.docc`, and published at
[ruinelson.github.io/SwiftSFTP](https://ruinelson.github.io/SwiftSFTP/) by `.github/workflows/docs.yml`. To build the
same website locally and read it in a browser:

```bash
HOSTING_BASE_PATH= ./build-docs.sh .build/docs
python3 -m http.server 8000 --directory .build/docs
```

Then open <http://localhost:8000/documentation/swiftsftp/>.

## License

SwiftSFTP is available under the [Apache License 2.0](LICENSE).

### Third-party licenses

SwiftSFTP depends on the following libraries. Their licenses apply when you use or redistribute SwiftSFTP, including its prepared OpenSSL sources.

| Component | Role | License | Source |
| --- | --- | --- | --- |
| **SwiftSFTP** | This package | [Apache License 2.0](LICENSE) | [LICENSE](LICENSE) |
| **libssh2** | SSH/SFTP protocol (vendored C sources from a fork, compiled by SwiftPM) | [BSD-3-Clause](https://github.com/RuiNelson/libssh2/blob/main/COPYING) | [SwiftSFTP-libssh2](https://github.com/RuiNelson/SwiftSFTP-libssh2) |
| **OpenSSL** | Cryptography (pinned source snapshot, compiled by SwiftPM) | [Apache License 2.0](https://github.com/RuiNelson/SwiftSFTP-OpenSSL/blob/main/Sources/OpenSSLCrypto/LICENSE.txt) | [SwiftSFTP-OpenSSL](https://github.com/RuiNelson/SwiftSFTP-OpenSSL) |
| **PathWorks** | Path utilities (SwiftPM dependency) | [MIT](https://github.com/RuiNelson/PathWorks/blob/main/LICENSE) | [PathWorks](https://github.com/RuiNelson/PathWorks) |

### Use in commercial closed-source software

All of the licenses above are **permissive**. They allow use of SwiftSFTP and its dependencies in proprietary, commercial, closed-source applications (including apps distributed through the App Store and other app stores), **without requiring you to open-source your own code**.

In practice, that means you may:

- Link SwiftSFTP (and the bundled libssh2 / OpenSSL) into closed-source products
- Sell or distribute those products without publishing your application source
- Modify SwiftSFTP or its dependencies for your own use (subject to each license’s terms)

You remain responsible for meeting each license’s **attribution and notice** requirements. Typical obligations when you distribute a binary that includes this software:

- **Apache 2.0** (SwiftSFTP, OpenSSL): include a copy of the license; retain copyright and attribution notices; if you modify the licensed work, state that you changed it; if a `NOTICE` file is present, include its attribution notices as required by the license
- **BSD-3-Clause** (libssh2): retain the copyright notice, conditions, and disclaimer in source redistributions; reproduce them in documentation and/or other materials provided with binary redistributions; do not use the copyright holders’ names to endorse your product without permission
- **MIT** (PathWorks): include the copyright notice and permission notice in all copies or substantial portions of the software

A common way to satisfy these is an **About**, **Acknowledgments**, or **Open Source Licenses** screen (or a licenses file shipped with the product) that lists the components above and includes the corresponding license texts.

None of these licenses is copyleft (unlike the GPL family): linking against them does not force your application’s source code to be released under an open-source license.

This section is a practical summary, not legal advice. For compliance questions specific to your product or jurisdiction, consult a lawyer and the full license texts linked above.

[![Swift Version](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2FRuiNelson%2FSwiftSFTP%2Fbadge%3Ftype%3Dswift-versions)](https://swiftpackageindex.com/RuiNelson/SwiftSFTP)
[![macOS | iOS | visionOS | watchOS | tvOS](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2FRuiNelson%2FSwiftSFTP%2Fbadge%3Ftype%3Dplatforms)](https://swiftpackageindex.com/RuiNelson/SwiftSFTP)
