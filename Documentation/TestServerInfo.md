# Test Server

Docker-based SSH/SFTP servers for SwiftSFTP integration tests: OpenSSH, which nearly every suite uses, and
[Dropbear](#dropbear), for requests larger than the channel window. Source lives in `TestServer/`; lifecycle scripts are in `Scripts/`.

## Quick start

The test key pairs (`TestServer/KeyPairs/`) and binary fixtures (`TestServer/Fixtures/`) are committed to the
repository, so a fresh checkout is ready to go. From the repository root:

```bash
./Scripts/test-server-up.sh
```

This builds both images (copying the committed keys and fixtures into them) and starts their containers, replacing any
existing ones. Stop and remove the containers (the images are kept):

```bash
./Scripts/test-server-down.sh
```

Connect to `localhost` port **6922** for OpenSSH, or ports **6923** and **6924** for Dropbear.

## Prerequisites

- Docker (for the test server)
- Only to regenerate keys and fixtures: `openssh` (`ssh-keygen`), a real OpenSSL (not macOS's LibreSSL; set
  `OPENSSL_FOR_FIXTURES` if it is not found), and `python3` on the host

## Users and authentication

All users share the password **`pass123`**.

| Username   | Authentication | Algorithm |
| ---------- | -------------- | --------- |
| `bulbasaur`  | password only  | — |
| `charmander` | RSA public key | `rsa` |
| `squirtle`   | P-256 public key | `p256` |
| `caterpie`   | P-384 public key | `p384` |
| `weedle`     | P-521 public key | `p521` |
| `pidgey`     | Ed25519 public key | `ed25519` |
| `rattata`    | ML-DSA-44 + Ed25519 composite public key (`ssh-mldsa44-ed25519`) | `mldsa44ed25519` |

`bulbasaur` has no entry in `authorized_keys`; the other users authenticate with the OpenSSH public key installed at build time.

## Obtaining keys

### On the host (recommended for tests)

Tests read keys and fixtures from the committed files under:

- `TestServer/KeyPairs/`
- `TestServer/Fixtures/`

`./Scripts/generate-test-keys-and-fixtures.sh` (run from the repository root) regenerates them. It deletes and
replaces every file in both directories with new random keys, so it changes the committed key pairs. Run it only when
you mean to replace them, then rebuild the server with `./Scripts/test-server-up.sh` so its `authorized_keys` match.

### Inside the running container

At build time, `KeyPairs/` and `Fixtures/` are copied to **`/home/bulbasaur/`** on the server. Connect as `bulbasaur` (password `pass123`) via SFTP or SSH to read them, for example:

```bash
sftp -P 6922 bulbasaur@localhost
# ls KeyPairs
# get KeyPairs/rsa-private-openssh-clear
```

Other users do not receive a copy of `KeyPairs/`; use `bulbasaur` or the host checkout when you need private key material for every algorithm.

## Key file naming

Each key file follows:

```text
{algorithm}-{public|private}-{format}-{clear|encrypted}
```

| Segment | Values |
| ------- | ------ |
| `algorithm` | `rsa`, `p256`, `p384`, `p521`, `ed25519`, `mldsa44ed25519` |
| `public` / `private` | key visibility |
| `format` | `openssh`, `pem`, `pkcs8` |
| `clear` / `encrypted` | unencrypted vs password-protected material |

Public keys are always `clear`. Only private PKCS#8 files use `encrypted`.

### Files per algorithm

For algorithm `{algo}` (e.g. `p521`):

| File | Description |
| ---- | ----------- |
| `{algo}-private-openssh-clear` | OpenSSH private key |
| `{algo}-public-openssh-clear` | OpenSSH public key (installed in `authorized_keys`) |
| `{algo}-private-pem-clear` | PEM private key. RSA/EC: traditional PEM. Ed25519: PKCS#8 PEM |
| `{algo}-private-pkcs8-clear` | PKCS#8 private key, unencrypted |
| `{algo}-private-pkcs8-encrypted` | PKCS#8 private key, AES-256-CBC encrypted |
| `{algo}-public-pem-clear` | PEM public key |

`mldsa44ed25519` is the exception: ML-DSA-44 + Ed25519 composite keys exist only in OpenSSH's format, so it has just
`mldsa44ed25519-private-openssh-clear` and `mldsa44ed25519-public-openssh-clear`. They need OpenSSH 10.6 or later,
which names the algorithm `ssh-mldsa44-ed25519` (earlier releases call it `ssh-mldsa44-ed25519@openssh.com`, and the
server does not accept those keys). `generate-test-keys-and-fixtures.sh` uses Docker for this key when the host's
`ssh-keygen` is older.

### Passwords for key files

| Purpose | Password |
| ------- | -------- |
| `*-private-pkcs8-encrypted` | `secret123` |
| Server user accounts | `pass123` |

All `clear` private keys have **no** passphrase.

### Example: RSA keys for `charmander`

```text
TestServer/KeyPairs/rsa-private-openssh-clear
TestServer/KeyPairs/rsa-public-openssh-clear      # → charmander authorized_keys
TestServer/KeyPairs/rsa-private-pem-clear
TestServer/KeyPairs/rsa-private-pkcs8-clear
TestServer/KeyPairs/rsa-private-pkcs8-encrypted
TestServer/KeyPairs/rsa-public-pem-clear
```

### Example: P-521 keys for `weedle`

```text
TestServer/KeyPairs/p521-private-openssh-clear
TestServer/KeyPairs/p521-public-openssh-clear     # → weedle authorized_keys
TestServer/KeyPairs/p521-private-pem-clear
TestServer/KeyPairs/p521-private-pkcs8-clear
TestServer/KeyPairs/p521-private-pkcs8-encrypted
TestServer/KeyPairs/p521-public-pem-clear
```

## Binary fixtures

Committed under `TestServer/Fixtures/` (their content is deterministic, so regenerating them gives the same bytes):

| File | Content | Size |
| ---- | ------- | ---- |
| `DEADBEAF.bin` | bytes `0xDE 0xAD 0xBE 0xAF` repeated 1024² times | 4 MiB |
| `SMALL.bin` | byte `0xAA` repeated 1024 times | 1 KiB |
| `TINY.bin` | single byte `0x00` | 1 byte |
| `NO_DATA.bin` | empty file | 0 bytes |

Like `KeyPairs/`, fixtures are available on the host and on the server at `/home/bulbasaur/Fixtures/`. On the server,
`TINY.bin` also carries the extended attribute `user.swiftsftp=hello` for the shell agent `stat` tests. The entrypoint
sets it at each container start, because image layers do not keep extended attributes.

## Server layout (selected homes)

### `charmander` — directories and symlinks

```text
~/documents/report.txt
~/archives/2024/log.txt
~/current              → documents
~/latest-report        → documents/report.txt
```

### `squirtle` — permission and ownership cases

| File | Mode | Owner |
| ---- | ---- | ----- |
| `readable.txt` | 644 | squirtle |
| `writable.txt` | 644 | squirtle |
| `readonly.txt` | 444 | squirtle |
| `noaccess.txt` | 000 | squirtle |
| `executable.sh` | 755 | squirtle |
| `root-owned.txt` | 644 | root:root |

## Docker details

| Setting | Value |
| ------- | ----- |
| Image name | `swiftsftp-testserver` |
| Container name | `swiftsftp-testserver` |
| Host port | `6922` |
| Container port | `22` |
| Base image | `debian:testing` |

Host keys are generated automatically when the container starts (`ssh-keygen -A` in the entrypoint), so they change
whenever the container is recreated. SSH displays a MOTD on interactive shell login (`/etc/motd`); pure SFTP sessions
typically do not show it.

`TestServer/sshd_config` relaxes two OpenSSH defaults for the integration suite, which opens many connections and
makes deliberate failed logins: `PerSourcePenalties no` and `MaxStartups 512`. Without them, connections are refused
partway through a run, and the refusal looks like a client bug ("key exchange failure").

## Dropbear

The container `swiftsftp-testserver-dropbear` runs two Dropbear servers, both with OpenSSH's `sftp-server`, since
Dropbear has none. Users, passwords, keys and home layouts are the same as on the OpenSSH server, except that `rattata`
can only log in with the password and `TINY.bin` has no extended attribute.

| Host port | Container port | Channel window (`-W`) | Used for |
| --------- | -------------- | --------------------- | -------- |
| `6923` | `22` | 6000 bytes | renames of long paths, also right after a large upload |
| `6924` | `23` | 36 bytes | `statvfs`, `fstatvfs` and `fsync` |

The channel window is how much a client may send before the server lets it send more. libssh2 sends a request larger
than what is left of it in parts, and must resume it where it stopped. OpenSSH's 2 MiB window hides mistakes there, so
`SFTPClientShortWrites` runs against these servers. The other suites use only OpenSSH: Dropbear lacks some of what they
test, and with the 36-byte window even a request with an ordinary path is sent in parts, which libssh2 does not handle
for every operation (a plain `SSH_FXP_RENAME`, for example).

## Related scripts and files

| Path | Role |
| ---- | ---- |
| `Scripts/generate-test-keys-and-fixtures.sh` | Regenerate the committed `KeyPairs/` and `Fixtures/` |
| `Scripts/test-server-up.sh` | Build the images and start the containers |
| `Scripts/test-server-down.sh` | Stop and remove the containers |
| `TestServer/Dockerfile` | Server image |
| `TestServer/setup-test-server.sh` | Users, keys, home layouts (run at image build) |
| `TestServer/docker-entrypoint.sh` | Host keys, extended attribute, then `sshd` (run at container start) |
| `TestServer/sshd_config` | Server configuration |
| `TestServer/motd` | MOTD text |
| `TestServer/Dropbear/` | Dropbear image and entrypoint |
