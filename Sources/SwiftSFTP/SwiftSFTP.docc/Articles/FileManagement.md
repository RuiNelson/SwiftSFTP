# Managing Remote Files

List, inspect, create, rename, link, and delete files and directories on the server.

## Overview

Everything in this article is a single request to the server, made through an ``SFTPClient`` or any other
``SFTPClientProtocol``. To read and write the contents of files, see <doc:FileHandles> and <doc:UploadsAndDownloads>.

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
shell; see [Paths on Windows](doc:ShellAgent#Paths-on-Windows).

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

SFTP timestamps are whole seconds. For an open file handle, use `file.set(…)`; see [File attributes](doc:FileHandles#File-attributes).

### Server information

```swift
let banner = try await client.banner     // "SSH-2.0-OpenSSH_9.9"
let latency = try await client.latency   // seconds for one round trip of a light SFTP request
```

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

- [`copyClientSide`](doc:UploadsAndDownloads#Client-side-remote-copy) copies through the client, so it works on any server.
- The shell agent's [server-side copy](doc:ShellAgent#Server-side-copy) copies on the server, so the bytes never cross
  the network; it needs a shell on the server.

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
