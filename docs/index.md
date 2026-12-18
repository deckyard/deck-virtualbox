<!-- SPDX-License-Identifier: LGPL-3.0-only -->
<!-- SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev> -->

# @deckyard/virtualbox

Oracle™ VirtualBox™ 7 from a Jennifer program, through `VBoxManage`, the
command line every VirtualBox install has. The deck covers what scripts that
build and run test machines do by hand:

- **Inventory**: machines, running machines, OS types, disks, host-only
  interfaces, NAT networks, the host.
- **Machines**: their details (state, hardware, NICs, port forwards, storage,
  shared folders); create, register, unregister, delete; processors, memory,
  firmware, NICs, storage controllers, disks and DVDs.
- **Power**: start, power off, ACPI shutdown, pause, resume, reset, save;
  NAT port forwards on running and stopped machines.
- **Snapshots, clones, appliances**: take, list, restore, delete; full and
  linked clones; OVA / OVF import and export.
- **The guest**: guest properties and the IP address it reports, commands and
  file copies inside it (with the Guest Additions), shared folders.

`virtualbox.run` reaches every other `VBoxManage` subcommand.

## Conventions

Snippets assume this import, and add the `use` lines they need:

```jennifer
import "@deckyard/virtualbox/" as virtualbox;
```

The trailing slash resolves to the entry module.

Every call takes the `Host` that `open` returns. `open` runs
`VBoxManage --version` once and refuses VirtualBox older than 7, so a
program fails at its first line instead of halfway through:

```jennifer
use io;

def vb as virtualbox.Host init virtualbox.open(virtualbox.local());
io.printf("VirtualBox %s\n", $vb.version);
```

A machine is named by its name or its UUID. The deck needs the `exec`
capability, so it runs on the default `jennifer` binary, not
`jennifer-tiny`, and a Linux™, macOS™ or other Unix host: it starts
`VBoxManage` through `env LC_ALL=C.UTF-8`, since VirtualBox 7 translates its
output under some locales and the deck reads the English labels, and it
passes a guest password through a named pipe. A host without the `C.UTF-8`
locale still runs every call, but VBoxManage™ refuses arguments outside ASCII
there (`VERR_NO_TRANSLATION`).

## Guides

| Page | What it covers |
|---|---|
| [Machines](machines.md) | looking around, building, power, port forwards, snapshots and clones, appliances |
| [The guest](guest.md) | its IP address, commands and files, shared folders |
| [Remote hosts and safety](remote.md) | another machine, and what the deck checks |
| [Errors](errors.md) | `VirtualboxError` and the error kinds |

## Trademarks

Oracle™ and VirtualBox™ are trademarks of Oracle Corporation and/or its
affiliates. VBoxManage™ and other product and company names may be
trademarks of their respective owners. They are used only to identify the
products this deck works with. This deck is an independent project, not
affiliated with, sponsored or endorsed by Oracle Corporation.
