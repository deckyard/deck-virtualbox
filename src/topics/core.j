# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.31.0

# virtualbox - core: the configuration, the host handle, the argument checks,
# running VBoxManage with a deadline, and its errors. Spliced into
# virtualbox.j via include.

/** How long an ordinary call may run, in milliseconds: one minute. */
export def const DEFAULT_TIMEOUT_MS as int init 60000;

/** How long an import, export, clone, snapshot or guest copy may run, in milliseconds: one hour. */
export def const DEFAULT_LONG_TIMEOUT_MS as int init 3600000;

/** The oldest VirtualBox major version `open` accepts. */
export def const MIN_MAJOR as int init 7;

# the longest argument the deck passes on
def const MAX_ARG as int init 4096;

# the longest machine, snapshot, controller or folder name
def const MAX_NAME as int init 255;

# control characters (C0, DEL, C1), which no argument holds
def const CONTROL as string init '[\x00-\x1f\x7f-\x9f]';

# what an error message never shows: control characters, and the bidi marks,
# embeddings, overrides and isolates that reorder a terminal line
def const UNSHOWN as string init '[\x00-\x1f\x7f-\x9f\x{200e}\x{200f}' +
    '\x{202a}-\x{202e}\x{2066}-\x{2069}]';

# the most output parsed from one call, in characters and in lines: a large
# host's `list hdds` is well under 1 MiB, a machine with 3000 snapshots under
# 10000 lines. Each parsed line costs the interpreter a few KiB, so the line
# cap bounds the parsers' memory at a few hundred MiB.
def const MAX_OUTPUT as int init 4194304;
def const MAX_LINES as int init 50000;

# the most error output read for the message
def const MAX_ERROR_OUTPUT as int init 65536;

# how long a VBoxManage told to stop at its deadline may take to stop: it
# catches SIGTERM during long operations and cancels them first
def const STOP_GRACE_MS as int init 5000;

/**
 * How to reach `VBoxManage`. Build it with `local`, `remote` or `remoteHost`
 * and change it with the `with*` functions.
 *
 * @field binary {string} the program, `"VBoxManage"` from `PATH` by default
 * @field remote {bool} whether it runs on another machine over ssh
 * @field host {ssh.Host} that machine when `remote` is true; unused otherwise
 * @field timeoutMs {int} how long an ordinary call may run
 * @field longTimeoutMs {int} how long an import, export, clone, snapshot or guest copy may run
 */
export def struct Config {
    binary as string,
    remote as bool,
    host as ssh.Host,
    timeoutMs as int,
    longTimeoutMs as int
};

/**
 * A VirtualBox installation that answered, from `open`. Every other call
 * takes one.
 *
 * @field config {Config} how it is reached
 * @field version {string} what `VBoxManage --version` printed, `7.1.4r165100`
 * @field major {int} the major version
 * @field minor {int} the minor version
 */
export def struct Host {
    config as Config,
    version as string,
    major as int,
    minor as int
};

/**
 * A failed call. Every error of kind `"virtualbox"` is one, so its fields are
 * safe to read once the kind matches. (A `VBoxManage` output over the caps is
 * kind `"limit"`; a cancelled task stays kind `"cancelled"`.)
 *
 * @field kind {string} always `"virtualbox"`
 * @field message {string} `virtualbox: ` and what went wrong
 * @field reason {string} `"exit"` (`VBoxManage` ran and failed), `"timeout"` (it did not answer
 *   within the deadline, or `waitForIp` found no address in time), `"ssh"` (OpenSSH itself failed,
 *   exit 255: no connection, no login, a refused host key), or `""` for any other failure (a check
 *   before the call, a program that cannot run, unreadable output)
 * @field code {string} the `VBOX_E_*`, `E_*` or `NS_ERROR_*` code `VBoxManage` named, such as
 *   `VBOX_E_OBJECT_NOT_FOUND`; `""` when it named none
 * @field exitCode {int} `VBoxManage`'s exit code when `reason` is `"exit"`, 255 for `"ssh"`; 0
 *   otherwise
 */
export def struct VirtualboxError {
    kind as string,
    message as string,
    reason as string,
    code as string,
    exitCode as int
};

/**
 * Throw a virtualbox error.
 *
 * @param message {string} what went wrong, without the `virtualbox: ` prefix
 * @throws {VirtualboxError} kind "virtualbox", always
 */
func fail(message as string) {
    failWith($message, "", "", 0);
}

/**
 * Throw a virtualbox error with its reason, code and exit code.
 *
 * @param message {string} what went wrong, without the `virtualbox: ` prefix
 * @param reason {string} `"exit"`, `"timeout"`, `"ssh"` or `""`
 * @param code {string} the `VBoxManage` error code, `""` for none
 * @param exitCode {int} the exit code, 0 for none
 * @throws {VirtualboxError} kind "virtualbox", always
 */
func failWith(message as string, reason as string, code as string, exitCode as int) {
    throw VirtualboxError{
        kind: "virtualbox",
        message: "virtualbox: " + $message,
        reason: $reason,
        code: $code,
        exitCode: $exitCode
    };
}

/**
 * Text quoted for an error message: at most 200 characters, control
 * characters and bidi controls as `?`.
 *
 * @param s {string} the text
 * @return {string} the text in double quotes
 */
func shown(s as string) {
    return "\"" + cleaned($s, 200) + "\"";
}

/**
 * Text cut to a length, with control characters and the bidi controls that
 * reorder a terminal line as `?`.
 *
 * @param s {string} the text
 * @param most {int} the longest result, before the `...`
 * @return {string} the cleaned text
 */
func cleaned(s as string, most as int) {
    def t as string init $s;
    if (len($t) > $most) {
        $t = $t[..$most] + "...";
    }
    return regex.replace(UNSHOWN, $t, "?");
}

# --- configuration ---------------------------------------------------------

/**
 * Run `VBoxManage` from `PATH` on this machine.
 *
 * @return {Config} the configuration
 * @example
 *   def vb as virtualbox.Host init virtualbox.open(virtualbox.local());
 */
export func local() as Config {
    def none as ssh.Host;
    return Config{
        binary: "VBoxManage",
        remote: false,
        host: $none,
        timeoutMs: DEFAULT_TIMEOUT_MS,
        longTimeoutMs: DEFAULT_LONG_TIMEOUT_MS
    };
}

/**
 * Run `VBoxManage` on another machine over ssh, from a prefix of the form
 * `["ssh", options..., "[user@]host"]`, mapped to an `ssh.Host` for
 * `remoteHost`. The options it maps are `-p PORT`, `-i FILE`, `-J JUMP`,
 * `-l USER`, `-F FILE` and `-o KEY=VALUE`, each once and each with its value
 * as the next element; `-o BatchMode=yes` and `-o StrictHostKeyChecking=yes`
 * are what the ssh deck always sets, and `-o StrictHostKeyChecking=accept-new`
 * maps to the `hostKeys` field. Any other prefix is refused: another program,
 * another option or form, a value the ssh deck refuses, anything after the
 * host. Use `remoteHost` for a host the prefix cannot describe, such as one
 * with a shared ControlMaster login.
 *
 * @param prefix {list of string} the command, such as `["ssh", "-p", "2222", "admin@host"]`
 * @return {Config} the configuration
 * @throws {VirtualboxError} kind "virtualbox" if the prefix is empty, an element is empty or holds
 *   a control character, or the prefix does not map to an `ssh.Host`
 * @example
 *   def c as virtualbox.Config init virtualbox.remote(
 *       ["ssh", "-o", "BatchMode=yes", "admin@vmhost"]);
 */
export func remote(prefix as list of string) as Config {
    if (len($prefix) == 0) {
        fail("the command prefix is empty");
    }
    for (def part in $prefix) {
        checkText($part, "a prefix element");
    }
    if ($prefix[0] != "ssh") {
        unmapped("must start with ssh, got " + shown($prefix[0]));
    }
    return remoteHost(hostFromPrefix($prefix));
}

/**
 * Run `VBoxManage` on another machine through `@deckyard/ssh`: every call is
 * `ssh.run` on this host, with the call's deadline (`withTimeout`,
 * `withLongTimeout`) in place of the host's own. The arguments are quoted
 * for the remote login shell, which must be POSIX sh (sh, bash, dash, ksh,
 * zsh); an argument holding `\` or `!` is refused. The host's port,
 * identity, jump host, options, host-key policy, config file, control socket
 * and output cap apply as the ssh deck documents them.
 *
 * @param h {ssh.Host} the host, such as `ssh.Host{destination: "admin@vmhost"}`, or a master's
 *   `host`
 * @return {Config} the configuration
 * @throws {VirtualboxError} kind "virtualbox" if the ssh deck refuses the host
 * @example
 *   def m as ssh.Master init ssh.openMaster(
 *       ssh.Host{destination: "admin@vmhost"},
 *       false);
 *   defer ssh.closeMaster($m);
 *   def vb as virtualbox.Host init virtualbox.open(virtualbox.remoteHost($m.host));
 */
export func remoteHost(h as ssh.Host) as Config {
    try {
        ssh.checkHost($h);
    } catch (e) {
        if ($e.kind != "ssh") {
            throw $e;
        }
        sshFailed($e, "the ssh host");
    }
    def c as Config init local();
    $c.remote = true;
    $c.host = $h;
    return $c;
}

/**
 * Refuse a command prefix `remote` does not map.
 *
 * @param why {string} what is wrong with it
 * @throws {VirtualboxError} kind "virtualbox", always
 */
func unmapped(why as string) {
    fail("the command prefix " + $why +
        "; remote maps only ssh, -p, -i, -J, -l, -F, -o KEY=VALUE and [user@]host, " +
        "use remoteHost with an ssh.Host for anything else");
}

/**
 * The `ssh.Host` a prefix `["ssh", options..., "[user@]host"]` describes.
 *
 * @param prefix {list of string} the prefix, checked as text, `"ssh"` first
 * @return {ssh.Host} the host
 * @throws {VirtualboxError} kind "virtualbox" if it does not map to one
 */
func hostFromPrefix(prefix as list of string) {
    def dest as string init "";
    def values as map of string to string init {};
    def i as int init 1;
    while ($i < len($prefix)) {
        def a as string init $prefix[$i];
        if ($dest != "") {
            unmapped("holds " + shown($a) + " after the host " + shown($dest));
        }
        if (not strings.startsWith($a, "-")) {
            $dest = $a;
            $i = $i + 1;
            continue;
        }
        if (not lists.contains(["-p", "-i", "-J", "-l", "-F", "-o"], $a)) {
            unmapped("holds the ssh option " + shown($a));
        }
        if ($i + 1 >= len($prefix)) {
            unmapped("ends with " + $a + " and no value");
        }
        def key as string init optionKey($a, $prefix[$i + 1]);
        if (maps.has($values, $key)) {
            unmapped("sets " + $key + " twice");
        }
        $values[$key] = $prefix[$i + 1];
        $i = $i + 2;
    }
    if ($dest == "") {
        unmapped("names no host");
    }
    try {
        return hostFromValues($dest, $values);
    } catch (e) {
        if ($e.kind != "ssh") {
            throw $e;
        }
        unmapped("does not map: " + strings.trimPrefix($e.message, "ssh: "));
    }
}

/**
 * The key a prefix option is counted under: the flag, or for `-o` the flag
 * and its keyword in lower case (OpenSSH reads keywords in any case).
 *
 * @param flag {string} the flag
 * @param value {string} its value
 * @return {string} the key, such as `-p` or `-o connecttimeout`
 * @throws {VirtualboxError} kind "virtualbox" for a `-o` value that is not `KEY=VALUE`
 */
func optionKey(flag as string, value as string) {
    if ($flag != "-o") {
        return $flag;
    }
    if (strings.indexOf($value, "=") <= 0) {
        unmapped("holds -o " + shown($value) + ", not KEY=VALUE");
    }
    return "-o " + strings.lower($value[..strings.indexOf($value, "=")]);
}

/**
 * Build the host from a prefix's destination and options.
 *
 * @param dest {string} the destination
 * @param values {map of string to string} each option's value by `optionKey`
 * @return {ssh.Host} the host
 * @throws {VirtualboxError} kind "virtualbox" for a user named twice, a bad port or a
 *   `BatchMode` / `StrictHostKeyChecking` the ssh deck does not take
 * @throws {ssh.SshError} kind "ssh" for a value the ssh deck refuses
 */
func hostFromValues(dest as string, values as map of string to string) {
    def destination as string init $dest;
    if (maps.has($values, "-l")) {
        if (strings.contains($dest, "@")) {
            unmapped("names the user twice, with -l and in " + shown($dest));
        }
        $destination = $values["-l"] + "@" + $dest;
    }
    def h as ssh.Host init ssh.Host{destination: $destination};
    if (maps.has($values, "-p")) {
        # 0 would mean the default port, not port 0
        if (not regex.matches('^0*[1-9][0-9]{0,4}$', $values["-p"])) {
            unmapped("holds -p " + shown($values["-p"]) + ", not a port");
        }
        $h.port = convert.toInt($values["-p"]);
    }
    if (maps.has($values, "-i")) {
        $h.identity = $values["-i"];
    }
    if (maps.has($values, "-J")) {
        $h.jump = $values["-J"];
    }
    if (maps.has($values, "-F")) {
        $h.config = $values["-F"];
    }
    for (def key in $values) {
        if (strings.startsWith($key, "-o ")) {
            $h = withPrefixOption($h, $values[$key]);
        }
    }
    ssh.checkHost($h);
    return $h;
}

/**
 * The host with one `-o KEY=VALUE` of a prefix: `BatchMode=yes` is what the
 * ssh deck sets anyway, `StrictHostKeyChecking` maps to the `hostKeys` field,
 * any other keyword to `options`, which `ssh.checkHost` checks later.
 *
 * @param h {ssh.Host} the host
 * @param option {string} `KEY=VALUE`
 * @return {ssh.Host} the changed host
 * @throws {VirtualboxError} kind "virtualbox" for `BatchMode` other than `yes`, or
 *   `StrictHostKeyChecking` other than `yes` and `accept-new`
 */
func withPrefixOption(h as ssh.Host, option as string) {
    def eq as int init strings.indexOf($option, "=");
    def name as string init strings.lower($option[..$eq]);
    def value as string init $option[$eq + 1..];
    if ($name == "batchmode") {
        if (strings.lower($value) != "yes") {
            unmapped("sets " + shown($option) + "; the ssh deck always uses BatchMode=yes");
        }
        return $h;
    }
    if ($name == "stricthostkeychecking") {
        if (not lists.contains(["yes", "accept-new"], strings.lower($value))) {
            unmapped("sets " + shown($option) + "; the ssh deck takes only yes or accept-new");
        }
        $h.hostKeys = strings.lower($value);
        return $h;
    }
    $h.options[$option[..$eq]] = $value;
    return $h;
}

/**
 * The configuration with another `VBoxManage` program.
 *
 * @param c {Config} the configuration
 * @param binary {string} the program: a name looked up in `PATH`, or a path
 * @return {Config} the changed copy
 * @throws {VirtualboxError} kind "virtualbox" if it is empty, starts with `-`, holds `=` or a
 *   control character
 */
export func withBinary(c as Config, binary as string) as Config {
    checkPath($binary, "the VBoxManage program");
    if (strings.contains($binary, "=")) {
        fail("the VBoxManage program must not hold =, which env reads as a variable, got " +
            shown($binary));
    }
    def out as Config init $c;
    $out.binary = $binary;
    return $out;
}

/**
 * The configuration with another deadline for ordinary calls.
 *
 * @param c {Config} the configuration
 * @param ms {int} milliseconds, 1 to 86400000
 * @return {Config} the changed copy
 * @throws {VirtualboxError} kind "virtualbox" if it is out of range
 */
export func withTimeout(c as Config, ms as int) as Config {
    checkRange($ms, 1, 86400000, "the timeout");
    def out as Config init $c;
    $out.timeoutMs = $ms;
    return $out;
}

/**
 * The configuration with another deadline for import, export, clone,
 * snapshots and guest copies.
 *
 * @param c {Config} the configuration
 * @param ms {int} milliseconds, 1 to 86400000
 * @return {Config} the changed copy
 * @throws {VirtualboxError} kind "virtualbox" if it is out of range
 */
export func withLongTimeout(c as Config, ms as int) as Config {
    checkRange($ms, 1, 86400000, "the long timeout");
    def out as Config init $c;
    $out.longTimeoutMs = $ms;
    return $out;
}

/**
 * Reach VirtualBox: run `VBoxManage --version` and refuse a version older
 * than `MIN_MAJOR`.
 *
 * @param c {Config} the configuration
 * @return {Host} the host, for every other call
 * @throws {VirtualboxError} kind "virtualbox" if `VBoxManage` cannot run, fails, prints no version
 *   or is older than VirtualBox 7
 * @example
 *   def vb as virtualbox.Host init virtualbox.open(virtualbox.local());
 *   io.printf("VirtualBox %s\n", $vb.version);
 */
export func open(c as Config) as Host {
    def r as os.Result init execute($c, ["--version"], $c.timeoutMs, "--version");
    if ($r.exitCode != 0) {
        failed("--version", $r);
    }
    def h as Host init hostFrom($c, $r.stdout);
    if ($h.major < MIN_MAJOR) {
        fail("VirtualBox " + $h.version + " is too old; the deck needs VirtualBox " +
            convert.toString(MIN_MAJOR) + " or newer");
    }
    return $h;
}

/**
 * The host a `--version` answer describes. The version is the last line that
 * starts with `major.minor.patch`: a missing kernel module prints a warning
 * first.
 *
 * @param c {Config} the configuration
 * @param out {string} what `VBoxManage --version` printed
 * @return {Host} the host
 * @throws {VirtualboxError} kind "virtualbox" if no line holds a version
 */
func hostFrom(c as Config, out as string) {
    def h as Host init Host{config: $c, version: "", major: 0, minor: 0};
    for (def line in strings.split($out, "\n")) {
        def t as string init strings.trim($line);
        def m as regex.Match init regex.find('^([0-9]{1,9})\.([0-9]{1,9})\.[0-9]+', $t);
        if ($m.start == 0) {
            $h.version = $t;
            $h.major = convert.toInt($m.groups[0]);
            $h.minor = convert.toInt($m.groups[1]);
        }
    }
    if ($h.version == "") {
        fail("VBoxManage --version printed no version: " + shown(strings.trim($out)));
    }
    return $h;
}

# --- checks ----------------------------------------------------------------

/**
 * Refuse text that is empty, too long or holds a control character.
 *
 * @param value {string} the text
 * @param what {string} what it is, for the message
 * @throws {VirtualboxError} kind "virtualbox" if it is unusable
 */
func checkText(value as string, what as string) {
    if ($value == "") {
        fail($what + " is empty");
    }
    if (len($value) > MAX_ARG) {
        fail($what + " is longer than " + convert.toString(MAX_ARG) + " characters");
    }
    if (regex.matches(CONTROL, $value)) {
        fail($what + " holds a control character: " + shown($value));
    }
}

/**
 * Refuse a path that is empty, holds a control character or starts with `-`,
 * which `VBoxManage` would read as an option.
 *
 * @param path {string} the path
 * @param what {string} what it is, for the message
 * @throws {VirtualboxError} kind "virtualbox" if it is unusable
 */
func checkPath(path as string, what as string) {
    checkText($path, $what);
    if (strings.startsWith($path, "-")) {
        fail($what + " must not start with -, got " + shown($path) + " (write ./" +
            cleaned($path, 80) +
            ")");
    }
}

/**
 * Refuse a name for a machine, snapshot, controller, folder or rule that is
 * empty, longer than 255 characters, holds a control character or starts
 * with `-`.
 *
 * @param name {string} the name
 * @param what {string} what it is, for the message
 * @throws {VirtualboxError} kind "virtualbox" if it is unusable
 */
func checkName(name as string, what as string) {
    checkText($name, $what);
    if (len($name) > MAX_NAME) {
        fail($what + " is longer than " + convert.toString(MAX_NAME) + " characters");
    }
    if (strings.startsWith($name, "-")) {
        fail($what + " must not start with -, got " + shown($name));
    }
}

/**
 * Refuse a machine reference: a name or a UUID, checked as a name.
 *
 * @param vm {string} the machine's name or UUID
 * @throws {VirtualboxError} kind "virtualbox" if it is unusable
 */
func checkVm(vm as string) {
    checkName($vm, "the machine");
}

/**
 * Refuse a value that is not one of a fixed set.
 *
 * @param value {string} the value
 * @param choices {list of string} the accepted values
 * @param what {string} what it is, for the message
 * @throws {VirtualboxError} kind "virtualbox" if it is not one of them
 */
func checkChoice(value as string, choices as list of string, what as string) {
    if (not lists.contains($choices, $value)) {
        fail($what + " must be one of " + strings.join($choices, ", ") + ", got " + shown($value));
    }
}

/**
 * Refuse a number out of range.
 *
 * @param n {int} the number
 * @param low {int} the smallest accepted
 * @param high {int} the largest accepted
 * @param what {string} what it is, for the message
 * @throws {VirtualboxError} kind "virtualbox" if it is out of range
 */
func checkRange(n as int, low as int, high as int, what as string) {
    if ($n < $low or $n > $high) {
        fail($what + " must be " + convert.toString($low) + " to " + convert.toString($high) +
            ", got " +
            convert.toString($n));
    }
}

# --- running VBoxManage ----------------------------------------------------

/**
 * The command `VBoxManage` runs as: `env LC_ALL=C.UTF-8`, the program and its
 * arguments. The C locale keeps VBoxManage's output in English: 7.x
 * translates it under some locales (Russian), and the parsers read English
 * labels. Plain `C` will not do: VirtualBox's runtime then has no conversion
 * for non-ASCII arguments and VBoxManage stops with
 * `RTR3Init: VERR_NO_TRANSLATION`. Over ssh every word is checked first, so
 * a refusal keeps this deck's kind.
 *
 * @param c {Config} the configuration
 * @param args {list of string} the arguments after the program
 * @return {list of string} the command, `"env"` first
 * @throws {VirtualboxError} kind "virtualbox" if an argument cannot go over ssh
 */
func vboxCommand(c as Config, args as list of string) {
    def out as list of string init lists.concat(["env", "LC_ALL=C.UTF-8", $c.binary], $args);
    if ($c.remote) {
        for (def a in $out) {
            checkRemoteWord($a);
        }
    }
    return $out;
}

/**
 * The local argument list a call starts: `vboxCommand` itself, or over ssh
 * the `ssh` command line `ssh.commandFor` builds, which `ssh.run` uses too.
 *
 * @param c {Config} the configuration
 * @param args {list of string} the arguments after the program
 * @return {list of string} the argument list
 * @throws {VirtualboxError} kind "virtualbox" if an argument or the ssh host is unusable
 */
func commandLine(c as Config, args as list of string) {
    def command as list of string init vboxCommand($c, $args);
    if (not $c.remote) {
        return $command;
    }
    try {
        return ssh.commandFor($c.host, $command);
    } catch (e) {
        if ($e.kind != "ssh") {
            throw $e;
        }
        sshFailed($e, "the ssh host");
    }
}

/**
 * Refuse a word `ssh.quote` cannot carry to every remote login shell: `\`
 * (fish reads it inside single quotes), `!` (csh) or a control character.
 *
 * @param s {string} the argument
 * @throws {VirtualboxError} kind "virtualbox" if it holds one
 */
func checkRemoteWord(s as string) {
    try {
        ssh.quote($s);
        return;
    } catch (e) {
        if ($e.kind != "ssh") {
            throw $e;
        }
    }
    if (regex.matches(CONTROL, $s)) {
        fail("over ssh an argument may not hold a control character, got " + shown($s));
    }
    fail("over ssh an argument may not hold \\ or !, got " + shown($s));
}

/**
 * Throw a caught `SshError` of `@deckyard/ssh` as this deck's
 * `VirtualboxError`: reason `"ssh"` with exit code 255 when OpenSSH itself
 * failed, `""` otherwise.
 *
 * @param err {ssh.SshError} the caught error, its kind matched
 * @param what {string} the operation, for the message
 * @throws {VirtualboxError} kind "virtualbox", always
 */
func sshFailed(err as ssh.SshError, what as string) {
    if ($err.reason == "ssh") {
        def head as string init $what + ": ssh failed (exit 255)";
        def why as string init lastLine($err.stderr);
        if ($why != "") {
            $head = $head + ": " + cleaned($why, 300);
        }
        failWith($head, "ssh", "", 255);
    }
    if ($err.reason == "data") {
        fail($what + ": unreadable output: not UTF-8");
    }
    if ($err.reason == "start") {
        fail("cannot run ssh (is OpenSSH installed?): " +
            cleaned(strings.trimPrefix($err.message, "ssh: "), 200));
    }
    fail($what + ": " + strings.trimPrefix($err.message, "ssh: "));
}

/**
 * The last line of a text that holds more than white space.
 *
 * @param s {string} the text
 * @return {string} the line, trimmed; `""` if there is none
 */
func lastLine(s as string) {
    def last as string init "";
    for (def line in strings.split($s, "\n")) {
        def t as string init strings.trim($line);
        if ($t != "") {
            $last = $t;
        }
    }
    return $last;
}

/**
 * Run `VBoxManage` and wait for it, here or over ssh. Exit 127 means `env`,
 * or the remote shell, found no such program.
 *
 * @param c {Config} the configuration
 * @param args {list of string} the arguments after the program
 * @param timeoutMs {int} the deadline
 * @param what {string} the operation, for error messages
 * @return {os.Result} the exit code and output
 * @throws {VirtualboxError} kind "virtualbox" if an argument cannot go over ssh, it cannot
 *   start, runs too long, `ssh` fails or it prints something that is not UTF-8
 * @throws {Error} kind "limit" if it printed more than 16 MiB, or `ssh` stopped it at the
 *   host's output cap
 */
func execute(c as Config, args as list of string, timeoutMs as int, what as string) {
    def r as os.Result;
    if ($c.remote) {
        $r = executeRemote($c, $args, $timeoutMs, $what);
    } else {
        $r = executeLocal($c, $args, $timeoutMs, $what);
    }
    if ($r.exitCode == 127) {
        fail("cannot run " + shown($c.binary) + " (is VirtualBox installed?): " +
            explain($r.stderr)[0]);
    }
    return $r;
}

/**
 * Run `VBoxManage` over `ssh.run` with the call's deadline in place of the
 * host's. At the deadline the ssh deck stops the local `ssh` (SIGTERM, then
 * SIGKILL); the remote `VBoxManage` may run on. Its errors are thrown as
 * this deck's: the deadline as reason `"timeout"`, an `SshError` through
 * `sshFailed`, the output cap as kind `"limit"`.
 *
 * @param c {Config} the configuration
 * @param args {list of string} the arguments after the program
 * @param timeoutMs {int} the deadline
 * @param what {string} the operation, for error messages
 * @return {os.Result} the exit code and output
 * @throws {VirtualboxError} kind "virtualbox" as `execute`
 * @throws {Error} kind "limit" past the host's output cap
 */
func executeRemote(c as Config, args as list of string, timeoutMs as int, what as string) {
    def command as list of string init vboxCommand($c, $args);
    def h as ssh.Host init $c.host;
    $h.timeoutMs = $timeoutMs;
    try {
        return ssh.run($h, $command);
    } catch (e) {
        if ($e.kind == "timeout") {
            failWith(
                $what + ": no answer after " + convert.toString($timeoutMs) + " ms, stopped",
                "timeout",
                "",
                0);
        }
        if ($e.kind == "limit") {
            def most as int init $h.maxOutput;
            if ($most == 0) {
                $most = ssh.DEFAULT_MAX_OUTPUT;
            }
            if ($most > ssh.MAX_READ) {
                $most = ssh.MAX_READ;
            }
            throw Error{
                kind: "limit",
                message: "virtualbox: " + $what + ": output passed the " +
                    convert.toString($most) +
                    "-byte cap, stopped"
            };
        }
        if ($e.kind != "ssh") {
            throw $e;
        }
        sshFailed($e, $what);
    }
}

/**
 * Run `VBoxManage` here and wait for it. At the deadline it gets SIGTERM; it
 * catches that during long operations and cancels them first, so it is given
 * `STOP_GRACE_MS` more to stop before the call gives up and leaves it
 * running. A cancelled task stops it the same way.
 *
 * @param c {Config} the configuration
 * @param args {list of string} the arguments after the program
 * @param timeoutMs {int} the deadline
 * @param what {string} the operation, for error messages
 * @return {os.Result} the exit code and output
 * @throws {VirtualboxError} kind "virtualbox" if it cannot start, runs too long or prints
 *   something that is not UTF-8
 * @throws {Error} kind "limit" if it prints more than the 16 MiB `os.wait` captures of a stream
 */
func executeLocal(c as Config, args as list of string, timeoutMs as int, what as string) {
    def argv as list of string init vboxCommand($c, $args);
    def p as os.Process;
    try {
        $p = os.spawn($argv);
    } catch (e) {
        fail("cannot run " + shown($argv[0]) + " (is VirtualBox installed?): " +
            cleaned($e.message, 200));
    }
    if (not finishedOrStopped($p, $timeoutMs)) {
        os.kill($p);
        def late as string init $what + ": no answer after " + convert.toString($timeoutMs) + " ms";
        if (not finishedOrStopped($p, STOP_GRACE_MS)) {
            failWith(
                $late + "; still running " + convert.toString(STOP_GRACE_MS) +
                    " ms after SIGTERM, left running as pid " + convert.toString($p.pid),
                "timeout",
                "",
                0);
        }
        try {
            os.wait($p);
        } catch (e) {
            $late = $late + " (its output was unreadable)";
        }
        os.release($p);
        failWith($late + ", stopped", "timeout", "", 0);
    }
    if (os.waitBytes($p).truncated) {
        os.release($p);
        throw Error{kind: "limit", message: "virtualbox: " + $what + ": printed more than 16 MiB"};
    }
    def r as os.Result;
    try {
        $r = os.wait($p);
    } catch (e) {
        os.release($p);
        fail($what + ": unreadable output: " + cleaned($e.message, 200));
    }
    os.release($p);
    return $r;
}

/**
 * `finished`, stopping the process when the task is cancelled meanwhile.
 *
 * @param p {os.Process} the process
 * @param ms {int} how long to wait
 * @return {bool} whether it ended in time
 */
func finishedOrStopped(p as os.Process, ms as int) {
    errdefer stop($p);
    return finished($p, $ms);
}

/**
 * Stop a process the call will not wait for: SIGTERM, then up to
 * `STOP_GRACE_MS` for it to end. Never throws, so it can run as an
 * `errdefer`.
 *
 * @param p {os.Process} the process
 */
func stop(p as os.Process) {
    try {
        os.kill($p);
        if (finished($p, STOP_GRACE_MS)) {
            os.waitBytes($p);
            os.release($p);
        }
    } catch (e) {
        return;
    }
}

/**
 * Wait for a process to end, polling with a backoff from 1 to 64 ms.
 *
 * @param p {os.Process} the process
 * @param ms {int} how long to wait
 * @return {bool} whether it ended in time
 */
func finished(p as os.Process, ms as int) {
    def started as time.Time init time.now();
    def pause as int init 1;
    while (not os.poll($p)) {
        if (time.milliseconds(time.sub(time.now(), $started)) > $ms) {
            return false;
        }
        nap($pause);
        if ($pause < 64) {
            $pause = $pause * 2;
        }
    }
    return true;
}

/**
 * Sleep between two polls. In a cancelled task `time.sleep` throws at once,
 * in a deferred call too, where loops run on so that cleanup completes
 * (`stop`, `closePassword`): the wait is then a `sleep` child's, which is no
 * cancellation checkpoint. Outside a deferred call the polling loop itself
 * throws `"cancelled"` right after.
 *
 * @param ms {int} how long to sleep
 */
func nap(ms as int) {
    try {
        time.sleep(time.fromMilliseconds($ms));
    } catch (e) {
        blockingSleep();
    }
}

/**
 * Block for 50 ms on a `sleep` child, ignoring errors: without a `sleep`
 * it does not wait.
 */
func blockingSleep() {
    try {
        os.run(["sleep", "0.05"]);
    } catch (e) {
        return;
    }
}

/**
 * Run a `VBoxManage` command with the ordinary deadline and return what it
 * printed.
 *
 * @param h {Host} the host
 * @param args {list of string} the arguments after the program
 * @param what {string} the operation, for error messages
 * @return {string} its standard output
 * @throws {VirtualboxError} kind "virtualbox" if it fails
 */
func call(h as Host, args as list of string, what as string) {
    return checked(execute($h.config, $args, $h.config.timeoutMs, $what), $what);
}

/**
 * `call` with the long deadline, for import, export, clone, snapshots and
 * guest copies.
 *
 * @param h {Host} the host
 * @param args {list of string} the arguments after the program
 * @param what {string} the operation, for error messages
 * @return {string} its standard output
 * @throws {VirtualboxError} kind "virtualbox" if it fails
 */
func callLong(h as Host, args as list of string, what as string) {
    return checked(execute($h.config, $args, $h.config.longTimeoutMs, $what), $what);
}

/**
 * The standard output of a finished command that succeeded, for the parsers:
 * at most `MAX_OUTPUT` characters and `MAX_LINES` lines.
 *
 * @param r {os.Result} the result
 * @param what {string} the operation, for the message
 * @return {string} its standard output
 * @throws {VirtualboxError} kind "virtualbox" if the exit code is not 0
 * @throws {Error} kind "limit" if it printed more
 */
func checked(r as os.Result, what as string) {
    if ($r.exitCode != 0) {
        failed($what, $r);
    }
    # a reached cap is kind "limit", not "virtualbox"
    if (len($r.stdout) > MAX_OUTPUT) {
        throw Error{
            kind: "limit",
            message: "virtualbox: " + $what + ": printed more than " +
                convert.toString(MAX_OUTPUT) +
                " characters"
        };
    }
    if (strings.count($r.stdout, "\n") > MAX_LINES) {
        throw Error{
            kind: "limit",
            message: "virtualbox: " + $what + ": printed more than " + convert.toString(MAX_LINES) +
                " lines"
        };
    }
    return $r.stdout;
}

/**
 * Throw the error a failed command explains: its first `VBoxManage: error:`
 * line, the `VBOX_E_*` / `E_*` / `NS_ERROR_*` code from its `Details:` line, and the exit
 * code: `virtualbox: startvm web: Could not find a registered machine named
 * 'web' (VBOX_E_OBJECT_NOT_FOUND, exit 1)`.
 *
 * @param what {string} the operation
 * @param r {os.Result} the result
 * @throws {VirtualboxError} kind "virtualbox", always, with `reason` `"exit"`
 */
func failed(what as string, r as os.Result) {
    def explained as list of string init explain($r.stderr);
    def tail as string init "exit " + convert.toString($r.exitCode);
    if ($explained[1] != "") {
        $tail = $explained[1] + ", " + $tail;
    }
    failWith($what + ": " + $explained[0] + " (" + $tail + ")", "exit", $explained[1], $r.exitCode);
}

/**
 * The message and the code in `VBoxManage`'s error output.
 *
 * @param stderr {string} the error output
 * @return {list of string} the message, cleaned and cut, and the code (`""` if there is none)
 */
func explain(stderr as string) {
    def text as string init $stderr;
    if (len($text) > MAX_ERROR_OUTPUT) {
        $text = $text[..MAX_ERROR_OUTPUT];
    }
    def message as string init "";
    def code as string init "";
    def first as string init "";
    for (def line in strings.split($text, "\n")) {
        def t as string init strings.trim($line);
        if ($t == "") {
            continue;
        }
        if ($first == "") {
            $first = $t;
        }
        def m as regex.Match init regex.find('^VBoxManage(\.exe)?: error: (.*)$', $t);
        if ($m.start < 0) {
            continue;
        }
        def body as string init $m.groups[1];
        def c as regex.Match init regex.find('code ((VBOX_E|E|NS_ERROR)_[A-Z0-9_]+) \(0x', $body);
        if ($c.start >= 0 and $code == "") {
            $code = $c.groups[0];
        }
        if ($message == "" and not strings.startsWith($body, "Details:") and
            not strings.startsWith($body, "Context:")) {
            $message = $body;
        }
    }
    if ($message == "") {
        $message = $first;
    }
    if ($message == "") {
        $message = "failed without a message";
    }
    return [cleaned($message, 300), $code];
}

/**
 * The `VBOX_E_*`, `E_*` or `NS_ERROR_*` code of a virtualbox error (Linux
 * and macOS hosts report generic failures as `NS_ERROR_FAILURE`), to tell a missing
 * machine (`VBOX_E_OBJECT_NOT_FOUND`) from a locked one
 * (`VBOX_E_INVALID_OBJECT_STATE`) and the like. It is the error's `code`
 * field; kept for code written before `VirtualboxError`. The parameter is a
 * `VirtualboxError`, so match the kind before passing a caught error.
 *
 * @param e {VirtualboxError} a caught error of kind "virtualbox"
 * @return {string} the code, `""` if `VBoxManage` named none
 * @example
 *   try {
 *       virtualbox.info($vb, "web");
 *   } catch (e) {
 *       if ($e.kind == "virtualbox" and $e.code == "VBOX_E_OBJECT_NOT_FOUND") {
 *           io.printf("no such machine\n");
 *       }
 *   }
 */
export func errorCode(e as VirtualboxError) as string {
    return $e.code;
}

/**
 * Run any `VBoxManage` subcommand the deck has no function for, with the
 * ordinary deadline. The arguments are passed as they are (options
 * included), so build them from trusted values only.
 *
 * @param h {Host} the host
 * @param args {list of string} the arguments after `VBoxManage`, such as `["list", "dhcpservers"]`
 * @return {string} its standard output
 * @throws {VirtualboxError} kind "virtualbox" if an argument is empty, too long or holds a control
 *   character, or the command fails
 * @example
 *   io.printf("%s", virtualbox.run($vb, ["list", "dhcpservers"]));
 */
export func run(h as Host, args as list of string) as string {
    if (len($args) == 0) {
        fail("run needs a subcommand");
    }
    for (def a in $args) {
        checkText($a, "an argument");
    }
    return call($h, $args, $args[0]);
}
