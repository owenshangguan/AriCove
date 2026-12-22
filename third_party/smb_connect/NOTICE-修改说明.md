# NOTICE: local modifications to smb_connect 0.0.9

Upstream: https://pub.dev/packages/smb_connect (package `smb_connect`, version 0.0.9)
License: Apache License 2.0 (see LICENSE in this directory, kept unchanged)

Why this vendored copy exists (AriCove v0.18.0, SMB/NAS read-only support):
the upstream package always connects to TCP port 445 and exposes no way to
choose another port. Some NAS devices run SMB on a non-standard port, and the
AriCove test device can only reach a host through a forwarded port, so a
configurable port is required.

Modified files (2), minimal and mechanical:

1. lib/src/connect/smb_transport.dart
   - Socket.connect(host, SmbConstants.DEFAULT_PORT, ...)
   + Socket.connect(host, _port, ...)
   (_port is the field the class already had; the upstream code ignored it.)

2. lib/src/connect/smb_connect.dart
   - added optional `int port = 0` to `connectAuth(...)`, `connect(...)` and
     `pingConnection(...)`; the value is passed to `SmbTransport(config, host, port)`.
   `port == 0` keeps the upstream default (445).

No protocol, crypto, authentication or API behaviour was changed. No code was
removed. The package name and version stay the same so `dependency_overrides`
in AriCove's pubspec.yaml can point at this directory.
