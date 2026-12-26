<!-- SPDX-License-Identifier: LGPL-3.0-only -->
<!-- SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev> -->

# Remote hosts and safety

## Another machine

`remoteHost` runs `VBoxManage` on another machine through the
[`@deckyard/ssh`](https://deckyard.github.io/deck-ssh/) deck, from an
`ssh.Host`. Add that deck to your program too (`jvc add @deckyard/ssh`) to
build one:

```jennifer
import "@deckyard/ssh/" as ssh;

def h as ssh.Host init ssh.Host{destination: "admin@vmhost", port: 2222};
def vb as virtualbox.Host init virtualbox.open(virtualbox.remoteHost($h));
```

Every call is one `ssh.run`, so the ssh deck's rules apply: `BatchMode=yes`
(a missing key fails at once instead of waiting for a password) and
`StrictHostKeyChecking=yes` (the host's key must be in `known_hosts`;
`hostKeys: "accept-new"` also takes a host not listed yet).
Many calls share one login through a ControlMaster:

```jennifer
import "@deckyard/ssh/" as ssh;

def m as ssh.Master init ssh.openMaster(ssh.Host{destination: "admin@vmhost"}, false);
defer ssh.closeMaster($m);
def vb as virtualbox.Host init virtualbox.open(virtualbox.remoteHost($m.host));
```

`remote` takes a prefix instead, for the common cases: `["ssh", options...,
"[user@]host"]` with the options `-p PORT`, `-i FILE`, `-J JUMP`, `-l USER`,
`-F FILE` and `-o KEY=VALUE`, each once and each with its value as the next
element. `-o BatchMode=yes` and `-o StrictHostKeyChecking=yes` are what the
ssh deck sets anyway; `-o StrictHostKeyChecking=accept-new` is
the `hostKeys` field. Anything else is refused with an error that points to
`remoteHost`: another program (a wrapper, `sshpass`, a path to `ssh`), any
other option or a joined form such as `-p2222`, a value the ssh deck
refuses, or words after the host.

```jennifer
def c as virtualbox.Config init virtualbox.remote(["ssh", "-o", "BatchMode=yes", "admin@vmhost"]);
```

`ssh` joins the arguments after the host into one command line for the
remote user's login shell, so each of them is quoted for POSIX `sh` by the
ssh deck: a machine named `it's mine; rm -rf /` stays one argument. That
holds when the login shell is sh, bash, dash, ksh or zsh. fish reads `\`
inside single quotes and csh `!`, so any argument holding either is
refused; a Windows™ host's cmd or PowerShell™ does not take `sh` quoting at
all and is not supported. Paths are paths on the remote host. To run
`VBoxManage` through `sudo` there, point `withBinary` at a remote wrapper
script that runs `sudo VBoxManage "$@"`.

The call's deadline (`withTimeout`, `withLongTimeout`) replaces the
`ssh.Host`'s own. At the deadline the ssh deck stops the local `ssh`
(SIGTERM, then SIGKILL two seconds later). sshd sends the remote command no
signal for it, so `VBoxManage` on the other side runs on until it next
writes, and an operation it started inside VirtualBox™ (a clone, an import)
finishes regardless: check the machine's state before trying again. Output
past the host's output cap (16 MiB by default) stops the call with kind
`"limit"`. The calls that need a guest password (`guestRun`, `copyTo`,
`copyFrom`) are refused over ssh.

The deck is before 1.0, where a minor release may break callers: in 0.3.0
`remote` stopped running an arbitrary command prefix, and runs only what
maps to an `ssh.Host`, as above.

For a host without `ssh`, VirtualBox's SOAP web service is the other way
in; it is not part of this deck.

## What the deck checks

`VBoxManage` is started with an argument list, never through a local shell,
and every value is checked before it reaches it:

- machine, snapshot, controller, folder and rule names: not empty, at most
  255 characters, no control characters, not starting with `-` (which
  `VBoxManage` would read as an option);
- paths: the same, at most 4096 characters; write `./-file` for a file whose
  name starts with `-`;
- numbers (processors, memory, ports, NIC slots, sizes) within VirtualBox's
  ranges;
- fixed choices (NIC attachments, buses, firmware, start modes, protocols)
  from their lists; rule names without commas; forward addresses as IP
  addresses.

Error messages quote what `VBoxManage` printed, cut to 300 characters, with
control characters and the bidi controls that reorder a terminal line
replaced. `attachDisk` and `attachDvd` refuse paths that `VBoxManage` reads
as keywords (`none`, `additions`, `iscsi`, `host:...`; `emptydrive` except
in a DVD drive): write `./none` for a file of that name.

A guest's output reaches you as data, never as the deck's decisions:
`guestRun` tells a failure of `VBoxManage` from the program's own result by
the exit code alone, so a guest printing `VBoxManage: error:` cannot make it
throw.

`virtualbox.run` passes its arguments as they are, options included: build
them from trusted values only.
