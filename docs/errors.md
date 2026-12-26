<!-- SPDX-License-Identifier: LGPL-3.0-only -->
<!-- SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev> -->

# Errors

Every failure is a `virtualbox.VirtualboxError` (kind `"virtualbox"`), its
message starting with `virtualbox: `, except a reached cap (kind `"limit"`,
below) and a cancelled task (kind `"cancelled"`; its local `VBoxManage` gets
SIGTERM and up to 5 seconds to stop):

- an argument the deck refuses before running anything: an empty name, a
  name or path starting with `-`, a control character, a number out of range,
  an unknown option value;
- `VBoxManage` cannot be started, or runs past its deadline. It then gets
  SIGTERM; during an import, export, clone or snapshot it catches that and
  cancels the operation first, so it gets 5 more seconds, after which the
  call gives up and says it left `VBoxManage` running, with its pid. The
  error's `reason` is `"timeout"`, as when `waitForIp` finds no address in
  time;
- over ssh, OpenSSH itself fails (exit 255: no connection, no login, a host
  key not in `known_hosts`, a missing ControlMaster socket). The error's
  `reason` is `"ssh"`, `exitCode` 255, and the message ends with the last
  line `ssh` printed. A deadline over ssh is `"timeout"` too, but the ssh
  deck stops the local `ssh` (SIGTERM, then SIGKILL) and there is no grace
  period; the remote `VBoxManage` may run on;
- `VBoxManage` printed more than 4 Mi characters or 50 000 lines, which no
  real answer does, so the parsers stay within a few hundred MiB. This one is
  a plain `Error` of kind `"limit"`, not a `VirtualboxError`;
- `VBoxManage` fails. The message carries its first error line, its
  `VBOX_E_*` / `E_*` / `NS_ERROR_*` code and the exit code:
  `virtualbox: startvm web: Could not find a registered machine named 'web'
  (VBOX_E_OBJECT_NOT_FOUND, exit 1)`. The error's `reason` is `"exit"`, `code`
  holds the code (`virtualbox.errorCode(e)` returns it too) and `exitCode` the
  exit code.

```jennifer
use io;

try {
    virtualbox.start($vb, "web");
} catch (e) {
    if ($e.kind == "virtualbox" and $e.code == "VBOX_E_INVALID_OBJECT_STATE") {
        io.printf("web is already running\n");
    } else {
        io.printf("%s\n", $e.message);
    }
}
```
