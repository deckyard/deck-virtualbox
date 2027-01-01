# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.31.0

# virtualbox - white-box tests for the core topic, and the helpers every
# topic's tests share. Spliced into virtualbox_test.j via include.

include "fixtures/vbox_test.j";

/**
 * Mark a call that should have thrown. The error reaches the test's own
 * `catch`, whose assertions on kind and message then fail.
 *
 * @param what {string} what got through
 * @throws {Error} always, with `kind` `"missed"`
 */
func missed(what as string) {
    throw Error{kind: "missed", message: $what};
}

/**
 * A fresh answer directory for the fake `VBoxManage`, made the one it uses,
 * with the fake itself written into it.
 *
 * @return {string} the directory; remove it with `fs.removeAll`
 */
func fakeDir() {
    def d as string init fs.makeTempDir("", "vbox-test-");
    os.setEnv("FAKE_VBOX_DIR", $d);
    fs.writeString($d + "/fake-vboxmanage", strings.join(FAKE_VBOXMANAGE, "\n"));
    fs.chmod($d + "/fake-vboxmanage", 0o755);
    return $d;
}

/**
 * A host that runs the fake `VBoxManage` in the answer directory of the last
 * `fakeDir`, as `open` would return it.
 *
 * @return {Host} the host
 */
func fakeHost() {
    return Host{
        config: withBinary(local(), os.getEnv("FAKE_VBOX_DIR") + "/fake-vboxmanage"),
        version: "7.1.4r165100",
        major: 7,
        minor: 1
    };
}

/**
 * Give the fake an answer for a command.
 *
 * @param d {string} the answer directory
 * @param key {string} the command's leading arguments joined by `_`
 * @param ext {string} `out`, `err`, `exit` or `sleep`
 * @param text {string} the content
 */
func answer(d as string, key as string, ext as string, text as string) {
    fs.writeString($d + "/" + $key + "." + $ext, $text);
}

/**
 * A recorded `VBoxManage` output.
 *
 * @param name {string} its file name, such as `list-vms.out`
 * @return {string} its content
 */
func fixture(name as string) {
    return strings.join(VBOX_OUTPUT[$name], "\n");
}

/**
 * Every argument list the fake received, in order.
 *
 * @param d {string} the answer directory
 * @return {list of string} each call's arguments joined by `|`
 */
func calls(d as string) {
    if (not fs.exists($d + "/argv.log")) {
        return [];
    }
    def out as list of string init [];
    def current as list of string init [];
    for (def line in strings.split(fs.readString($d + "/argv.log"), "\n")) {
        if ($line == "----") {
            $out[] = strings.join($current, "|");
            $current = [];
        } elseif ($line != "") {
            $current[] = $line;
        }
    }
    return $out;
}

/**
 * The last argument list the fake received.
 *
 * @param d {string} the answer directory
 * @return {string} its arguments joined by `|`
 */
func lastCall(d as string) {
    def all as list of string init calls($d);
    testing.assertTrue(len($all) > 0);
    return $all[len($all) - 1];
}

/**
 * Put the fake `ssh` first on PATH, in `bin/` of an answer directory.
 *
 * @param d {string} the answer directory, from `fakeDir`
 */
func fakeSsh(d as string) {
    if (not os.hasEnv("FAKE_VBOX_PATH0")) {
        os.setEnv("FAKE_VBOX_PATH0", os.getEnv("PATH"));
    }
    fs.mkdir($d + "/bin");
    fs.writeString($d + "/bin/ssh", strings.join(FAKE_SSH, "\n"));
    fs.chmod($d + "/bin/ssh", 0o755);
    os.setEnv("PATH", $d + "/bin:" + os.getEnv("FAKE_VBOX_PATH0"));
}

/**
 * A host that runs the fake `VBoxManage` over the fake `ssh` of an answer
 * directory.
 *
 * @param d {string} the answer directory, from `fakeDir`
 * @param h {ssh.Host} the ssh host
 * @return {Host} the host
 */
func fakeRemote(d as string, h as ssh.Host) {
    fakeSsh($d);
    def vb as Host init fakeHost();
    $vb.config = withBinary(remoteHost($h), $d + "/fake-vboxmanage");
    return $vb;
}

/**
 * Every argument list the fake `ssh` received.
 *
 * @param d {string} the answer directory
 * @return {list of string} each call's arguments joined by `|`
 */
func sshCalls(d as string) {
    def out as list of string init [];
    def current as list of string init [];
    for (def line in strings.split(fs.readString($d + "/ssh-argv.log"), "\n")) {
        if ($line == "----") {
            $out[] = strings.join($current, "|");
            $current = [];
        } elseif ($line != "") {
            $current[] = $line;
        }
    }
    return $out;
}

func testLocalDefaults() {
    def c as Config init local();
    testing.assertEqual($c.binary, "VBoxManage");
    testing.assertEqual($c.remote, false);
    testing.assertEqual($c.timeoutMs, DEFAULT_TIMEOUT_MS);
    testing.assertEqual($c.longTimeoutMs, DEFAULT_LONG_TIMEOUT_MS);
}

func testRemoteQuotesEveryArgumentForTheRemoteShell() {
    def c as Config init remote(["ssh", "-o", "BatchMode=yes", "admin@vmhost"]);
    testing.assertEqual(
        strings.join(
            commandLine($c, ["showvminfo", "it's mine; rm -rf /", "--machinereadable"]),
            "|"),
        "ssh|-o|BatchMode=yes|-o|StrictHostKeyChecking=yes|-T|--|admin@vmhost|" +
            "'env' 'LC_ALL=C.UTF-8' 'VBoxManage' 'showvminfo' 'it'\\''s mine; rm -rf /' " +
            "'--machinereadable'");
    testing.assertEqual(
        strings.join(commandLine(local(), ["list", "vms"]), "|"),
        "env|LC_ALL=C.UTF-8|VBoxManage|list|vms");
}

func testRemoteMapsAPrefixToAnSshHost() {
    def c as Config init remote([
        "ssh",
        "-p",
        "2222",
        "-i",
        "/home/a/.ssh/id_ed25519",
        "-J",
        "jump",
        "-l",
        "admin",
        "-F",
        "/dev/null",
        "-o",
        "ConnectTimeout=5",
        "-o",
        "batchmode=YES",
        "-o",
        "StrictHostKeyChecking=accept-new",
        "vmhost"
    ]);
    testing.assertTrue($c.remote);
    testing.assertEqual($c.host.destination, "admin@vmhost");
    testing.assertEqual($c.host.port, 2222);
    testing.assertEqual($c.host.identity, "/home/a/.ssh/id_ed25519");
    testing.assertEqual($c.host.jump, "jump");
    testing.assertEqual($c.host.config, "/dev/null");
    testing.assertEqual($c.host.hostKeys, "accept-new");
    testing.assertEqual(len($c.host.options), 1);
    testing.assertEqual($c.host.options["ConnectTimeout"], "5");
    def built as ssh.Host init ssh.Host{
        destination: "admin@vmhost",
        port: 2222,
        identity: "/home/a/.ssh/id_ed25519",
        jump: "jump",
        config: "/dev/null",
        hostKeys: "accept-new",
        options: {"ConnectTimeout": "5"}
    };
    testing.assertEqual(
        commandLine($c, ["list", "vms"]),
        commandLine(remoteHost($built), ["list", "vms"]));
    testing.assertEqual(
        commandLine(remote(["ssh", "admin@vmhost"]), ["list", "vms"]),
        [
            "ssh",
            "-o",
            "BatchMode=yes",
            "-o",
            "StrictHostKeyChecking=yes",
            "-T",
            "--",
            "admin@vmhost",
            "'env' 'LC_ALL=C.UTF-8' 'VBoxManage' 'list' 'vms'"
        ]);
}

func testRemoteRefusesAPrefixItCannotMap() {
    def bad as list of list of string init [
        ["/usr/bin/ssh", "vmhost"],
        ["sshpass", "-e", "ssh", "vmhost"],
        ["ssh"],
        ["ssh", "-v", "vmhost"],
        ["ssh", "-p"],
        ["ssh", "-p", "22", "-p", "23", "vmhost"],
        ["ssh", "-p", "x", "vmhost"],
        ["ssh", "-p", "70000", "vmhost"],
        ["ssh", "-p", "0", "vmhost"],
        ["ssh", "-o", "BatchMode", "vmhost"],
        ["ssh", "-o", "BatchMode=no", "vmhost"],
        ["ssh", "-o", "StrictHostKeyChecking=no", "vmhost"],
        ["ssh", "-o", "ControlPath=/tmp/s", "vmhost"],
        ["ssh", "-o", "ConnectTimeout=5", "-o", "connecttimeout=6", "vmhost"],
        ["ssh", "-l", "a", "b@vmhost"],
        ["ssh", "vmhost", "uptime"],
        ["ssh", "vmhost", "-p", "22"],
        ["ssh", "-oPort=22", "vmhost"],
        ["ssh", "-p2222", "vmhost"],
        ["ssh", "ssh://vmhost"],
        ["ssh", "--", "vmhost"],
        ["ssh", "-J", "-x", "vmhost"]
    ];
    for (def prefix in $bad) {
        try {
            remote($prefix);
            missed(strings.join($prefix, " "));
        } catch (e) {
            testing.assertEqual($e.kind, "virtualbox");
            testing.assertContains($e.message, "virtualbox: the command prefix ");
            testing.assertContains($e.message, "use remoteHost with an ssh.Host");
        }
    }
    try {
        remote(["ssh", "-l", "a", "b@vmhost"]);
        missed("user twice");
    } catch (e) {
        testing.assertContains($e.message, "names the user twice, with -l and in \"b@vmhost\"");
    }
}

func testRemoteHostRefusesAnUnusableHost() {
    def h as ssh.Host init ssh.Host{destination: "vmhost"};
    $h.destination = "-oProxyCommand=x";
    try {
        remoteHost($h);
        missed("destination");
    } catch (e) {
        testing.assertEqual($e.kind, "virtualbox");
        testing.assertEqual($e.reason, "");
        testing.assertContains($e.message, "virtualbox: the ssh host: the destination must be");
    }
}

# Words awkward to a shell reach the remote VBoxManage as they were, through
# the fake ssh and a real sh -c.
func testRemoteRunsVBoxManageOverSsh() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    def h as Host init fakeRemote($d, ssh.Host{destination: "admin@vmhost"});
    def words as list of string init [
        "it's mine; rm -rf /",
        " ",
        "'",
        "''",
        "'a'",
        "a  b",
        "$HOME",
        "$\{PATH\}",
        "`id`",
        "$(id)",
        "\"q\"",
        "a;b|c&d",
        "*.vdi",
        "~/x",
        "--machinereadable",
        "é ü 中文",
        "a=b",
        "#c",
        "x>y<z",
        "(a)",
        "\{a,b\}",
        "[ab]",
        "%s",
        "\u202ex"
    ];
    run($h, lists.concat(["showvminfo"], $words));
    testing.assertEqual(lastCall($d), strings.join(lists.concat(["showvminfo"], $words), "|"));
    testing.assertEqual(strings.trim(fs.readString($d + "/lc_all.seen")), "C.UTF-8");
    def sent as list of string init sshCalls($d);
    testing.assertEqual(len($sent), 1);
    testing.assertTrue(strings.startsWith(
        $sent[0],
        "-o|BatchMode=yes|-o|StrictHostKeyChecking=yes|-T|--|admin@vmhost|'env' 'LC_ALL=C.UTF-8' '"));
}

func testRemoteSshFailureIsAVirtualboxError() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    def h as Host init fakeRemote($d, ssh.Host{destination: "admin@vmhost"});
    answer($d, "ssh", "exit", "255");
    answer($d, "ssh", "err", "ssh: connect to host vmhost port 22: Connection refused\n");
    try {
        vms($h);
        missed("exit 255");
    } catch (e) {
        testing.assertEqual($e.kind, "virtualbox");
        testing.assertEqual($e.reason, "ssh");
        testing.assertEqual($e.exitCode, 255);
        testing.assertEqual(
            $e.message,
            "virtualbox: list vms: ssh failed (exit 255): ssh: connect to host vmhost port 22: " +
                "Connection refused");
    }
}

func testRemoteDeadlineIsAVirtualboxTimeout() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    def h as Host init fakeRemote($d, ssh.Host{destination: "admin@vmhost"});
    $h.config = withTimeout($h.config, 200);
    answer($d, "list_vms", "sleep", "7");
    def started as time.Time init time.now();
    try {
        vms($h);
        missed("deadline");
    } catch (e) {
        testing.assertEqual($e.kind, "virtualbox");
        testing.assertEqual($e.reason, "timeout");
        testing.assertEqual($e.message, "virtualbox: list vms: no answer after 200 ms, stopped");
    }
    testing.assertTrue(time.milliseconds(time.sub(time.now(), $started)) < 4000);
}

func testRemoteOutputCapIsALimit() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    def h as Host init fakeRemote($d, ssh.Host{destination: "admin@vmhost", maxOutput: 10});
    answer($d, "list_vms", "out", strings.replicate("x", 100));
    try {
        vms($h);
        missed("cap");
    } catch (e) {
        testing.assertEqual($e.kind, "limit");
        testing.assertContains($e.message, "virtualbox: list vms: output passed the 10-byte cap");
    }
}

func testRemoteWithoutSsh() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    def h as Host init fakeRemote($d, ssh.Host{destination: "admin@vmhost"});
    fs.remove($d + "/bin/ssh");
    os.setEnv("PATH", $d + "/bin");
    defer os.setEnv("PATH", os.getEnv("FAKE_VBOX_PATH0"));
    try {
        vms($h);
        missed("no ssh");
    } catch (e) {
        testing.assertEqual($e.kind, "virtualbox");
        testing.assertEqual($e.reason, "");
        testing.assertContains($e.message, "virtualbox: cannot run ssh (is OpenSSH installed?)");
    }
}

func testRemoteSharesAControlSocket() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    def socket as string init $d + "/socket";
    def h as Host init fakeRemote($d, ssh.Host{destination: "admin@vmhost", control: $socket});
    try {
        vms($h);
        missed("no socket");
    } catch (e) {
        testing.assertEqual($e.kind, "virtualbox");
        testing.assertContains($e.message, "virtualbox: list vms: no control socket at");
    }
    fs.writeString($socket, "");
    vms($h);
    testing.assertContains(
        sshCalls($d)[0],
        "|-o|ControlMaster=no|-o|ControlPath=" + $socket + "|-T|--|admin@vmhost|");
}

func testRemoteRefusalsKeepTheirKindAndMessage() {
    def c as Config init remote(["ssh", "admin@vmhost"]);
    try {
        commandLine($c, ["list", "a\\b"]);
        missed("backslash");
    } catch (e) {
        testing.assertEqual($e.kind, "virtualbox");
        testing.assertEqual(
            $e.message,
            "virtualbox: over ssh an argument may not hold \\ or !, got \"a\\b\"");
    }
    # withBinary refuses a control character; a Config changed by hand still cannot pass one
    $c.binary = "VBox\nManage";
    try {
        commandLine($c, ["list", "vms"]);
        missed("newline");
    } catch (e) {
        testing.assertEqual($e.kind, "virtualbox");
        testing.assertContains($e.message, "may not hold a control character");
    }
}

func testRemoteRefusesWhatANonPosixShellWouldRead() {
    def h as Host init fakeHost();
    $h.config = remote(["ssh", "admin@vmhost"]);
    for (def bad in ["/x\\", "/x!y"]) {
        try {
            setGuestProperty($h, "web", $bad, "; touch /tmp/pwned; echo #");
            missed($bad);
        } catch (e) {
            testing.assertContains($e.message, "over ssh an argument may not hold \\ or !");
        }
    }
    try {
        withBinary(local(), "/opt/a=b/VBoxManage");
        missed("=");
    } catch (e) {
        testing.assertContains($e.message, "must not hold =");
    }
}

func testVBoxManageRunsInTheCLocale() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    vms(fakeHost());
    testing.assertEqual(strings.trim(fs.readString($d + "/lc_all.seen")), "C.UTF-8");
}

func testRemoteRefusesAnUnusablePrefix() {
    for (def prefix in [[], ["-oProxyCommand=x"], ["ssh", ""], ["ssh", "a\nb"]]) {
        try {
            remote($prefix);
            missed(strings.join($prefix, " "));
        } catch (e) {
            testing.assertEqual($e.kind, "virtualbox");
        }
    }
}

func testWithFunctionsCheckTheirValues() {
    testing.assertEqual(withTimeout(local(), 500).timeoutMs, 500);
    testing.assertEqual(withLongTimeout(local(), 9000).longTimeoutMs, 9000);
    testing.assertEqual(withBinary(local(), "/opt/vbox/VBoxManage").binary, "/opt/vbox/VBoxManage");
    for (def ms in [0, -1, 86400001]) {
        try {
            withTimeout(local(), $ms);
            missed("timeout " + convert.toString($ms));
        } catch (e) {
            testing.assertContains($e.message, "the timeout must be 1 to 86400000");
        }
        try {
            withLongTimeout(local(), $ms);
            missed("long timeout " + convert.toString($ms));
        } catch (e) {
            testing.assertContains($e.message, "the long timeout must be");
        }
    }
    try {
        withBinary(local(), "--help");
        missed("--help");
    } catch (e) {
        testing.assertContains($e.message, "must not start with -");
    }
}

func testOpenReadsTheVersionAfterAWarning() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    answer($d, "--version", "out", fixture("version-warning.out"));
    def h as Host init open(fakeHost().config);
    testing.assertEqual($h.version, "7.0.20r163906");
    testing.assertEqual($h.major, 7);
    testing.assertEqual($h.minor, 0);
    testing.assertEqual(lastCall($d), "--version");
}

func testOpenRefusesAnOldOrSilentVirtualBox() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    answer($d, "--version", "out", "6.1.50r161033\n");
    try {
        open(fakeHost().config);
        missed("6.1");
    } catch (e) {
        testing.assertEqual($e.kind, "virtualbox");
        testing.assertContains($e.message, "VirtualBox 6.1.50r161033 is too old");
    }
    answer($d, "--version", "out", "Oracle VM VirtualBox\n");
    try {
        open(fakeHost().config);
        missed("no version");
    } catch (e) {
        testing.assertContains($e.message, "printed no version");
    }
    answer($d, "--version", "exit", "1");
    answer($d, "--version", "err", "VBoxManage: error: the kernel driver is missing\n");
    try {
        open(fakeHost().config);
        missed("exit 1");
    } catch (e) {
        testing.assertEqual(
            $e.message,
            "virtualbox: --version: the kernel driver is missing (exit 1)");
    }
}

func testOpenRefusesAnImpossibleVersion() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    answer($d, "--version", "out", "99999999999999999999.0.0\n");
    try {
        open(fakeHost().config);
        missed("version");
    } catch (e) {
        testing.assertEqual($e.kind, "virtualbox");
        testing.assertContains($e.message, "printed no version");
    }
}

func testOpenWithoutTheProgram() {
    try {
        open(withBinary(local(), "/nonexistent/VBoxManage"));
        missed("no program");
    } catch (e) {
        testing.assertEqual($e.kind, "virtualbox");
        testing.assertContains(
            $e.message,
            "cannot run \"/nonexistent/VBoxManage\" (is VirtualBox installed?)");
    }
}

func testAFailureCarriesTheCodeAndTheExitCode() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    answer($d, "showvminfo_ghost", "err", fixture("notfound.err"));
    answer($d, "showvminfo_ghost", "exit", "1");
    try {
        info(fakeHost(), "ghost");
        missed("ghost");
    } catch (e) {
        testing.assertEqual($e.kind, "virtualbox");
        testing.assertEqual(
            $e.message,
            "virtualbox: showvminfo ghost: Could not find a registered machine named 'ghost' " +
                "(VBOX_E_OBJECT_NOT_FOUND, exit 1)");
        testing.assertEqual(errorCode($e), "VBOX_E_OBJECT_NOT_FOUND");
        # a VirtualboxError: the reason, the code and the exit code as fields
        testing.assertEqual($e.reason, "exit");
        testing.assertEqual($e.code, "VBOX_E_OBJECT_NOT_FOUND");
        testing.assertEqual($e.exitCode, 1);
    }
}

func testAFailureWithoutVBoxManageLines() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    answer($d, "list_vms", "err", "\n  segmentation fault\u0007 here\n");
    answer($d, "list_vms", "exit", "139");
    try {
        vms(fakeHost());
        missed("crash");
    } catch (e) {
        testing.assertEqual(
            $e.message,
            "virtualbox: list vms: segmentation fault? here (exit 139)");
        testing.assertEqual(errorCode($e), "");
        testing.assertEqual($e.exitCode, 139);
    }
    answer($d, "list_vms", "err", "");
    try {
        vms(fakeHost());
        missed("silent");
    } catch (e) {
        testing.assertEqual(
            $e.message,
            "virtualbox: list vms: failed without a message (exit 139)");
    }
}

func testExplainPrefersTheFirstErrorLine() {
    def e as list of string init explain(
        "Progress state: E_FAIL\n" +
            "VBoxManage: error: Details: code E_ACCESSDENIED (0x80070005), component " +
            "SessionMachine\n" +
            "VBoxManage: error: The machine is locked\n" +
            "VBoxManage: error: Context: \"LockMachine\"\n");
    testing.assertEqual($e[0], "The machine is locked");
    testing.assertEqual($e[1], "E_ACCESSDENIED");
    testing.assertEqual(len(explain(strings.replicate("x", 500))[0]), 303);
}

func testACallPastItsDeadlineIsKilled() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    answer($d, "list_vms", "sleep", "5");
    def h as Host init fakeHost();
    $h.config = withTimeout($h.config, 300);
    def started as time.Time init time.now();
    try {
        vms($h);
        missed("slow");
    } catch (e) {
        testing.assertEqual($e.message, "virtualbox: list vms: no answer after 300 ms, stopped");
        testing.assertEqual($e.reason, "timeout");
        testing.assertEqual($e.exitCode, 0);
    }
    testing.assertTrue(time.milliseconds(time.sub(time.now(), $started)) < 3000);
}

# A cancelled task stops the VBoxManage it waits for; this one says when it
# started and when it got SIGTERM.
func testACancelledCallStopsVBoxManage() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    fs.writeString(
        $d + "/fake-vboxmanage",
        "#!/bin/sh\ntrap 'echo stopped > \"" + $d + "/stopped\"; exit 1' TERM\n" + "echo > \"" +
            $d + "/started\"\n" + "for i in $(seq 100); do sleep 0.05; done\n");
    def h as Host init fakeHost();
    def t as task of bool init spawn {
        vms($h);
        return true;
    };
    def polls as int init 0;
    while (not fs.exists($d + "/started") and $polls < 300) {
        time.sleep(time.fromMilliseconds(10));
        $polls = $polls + 1;
    }
    task.cancel($t);
    try {
        task.wait($t);
        missed("cancelled");
    } catch (e) {
        testing.assertEqual($e.kind, "cancelled");
    }
    testing.assertTrue(fs.exists($d + "/stopped"));
}

func testRunPassesItsArgumentsAsTheyAre() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    answer($d, "list_dhcpservers", "out", "NetworkName: HostInterfaceNetworking-vboxnet0\n");
    testing.assertContains(run(fakeHost(), ["list", "dhcpservers"]), "vboxnet0");
    testing.assertEqual(lastCall($d), "list|dhcpservers");
    for (def args in [[], ["list", ""], ["list", "a\tb"]]) {
        try {
            run(fakeHost(), $args);
            missed(strings.join($args, " "));
        } catch (e) {
            testing.assertEqual($e.kind, "virtualbox");
        }
    }
}

func testChecksRefuseWhatVBoxManageWouldMisread() {
    for (def bad in ["", "-x", "--register", "a\nb", "tab\there", strings.replicate("n", 256)]) {
        try {
            checkVm($bad);
            missed($bad);
        } catch (e) {
            testing.assertEqual($e.kind, "virtualbox");
        }
    }
    checkVm("web 2 (copy)");
    checkVm("4e5c3b6a-1f2d-4c8e-9a7b-0d1e2f3a4b5c");
    try {
        checkPath("-rf", "the disk");
        missed("-rf");
    } catch (e) {
        testing.assertEqual(
            $e.message,
            "virtualbox: the disk must not start with -, got \"-rf\" (write ./-rf)");
    }
    try {
        checkPath(strings.replicate("p", 4097), "the disk");
        missed("long path");
    } catch (e) {
        testing.assertContains($e.message, "longer than 4096 characters");
    }
    try {
        checkChoice("vmdk", ["vdi"], "the format");
        missed("vmdk");
    } catch (e) {
        testing.assertEqual($e.message, "virtualbox: the format must be one of vdi, got \"vmdk\"");
    }
}

func testShownCutsAndCleans() {
    testing.assertEqual(shown("a\u0001b"), "\"a?b\"");
    testing.assertEqual(shown("a\u0085b\u202Ec\u2066d"), "\"a?b?c?d\"");
    testing.assertEqual(len(shown(strings.replicate("x", 300))), 205);
}

func testAVBoxManageThatIgnoresSigtermIsLeftRunning() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    answer($d, "list_vms", "sleep", "7");
    answer($d, "list_vms", "ignoreterm", "");
    def h as Host init fakeHost();
    $h.config = withTimeout($h.config, 200);
    def started as time.Time init time.now();
    try {
        vms($h);
        missed("ignored SIGTERM");
    } catch (e) {
        testing.assertContains(
            $e.message,
            "virtualbox: list vms: no answer after 200 ms; still running 5000 ms after SIGTERM, " +
                "left running as pid ");
    }
    def spent as int init time.milliseconds(time.sub(time.now(), $started));
    testing.assertTrue($spent >= 5000 and $spent < 6500);
}

func testNsErrorCodes() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    answer($d, "startvm_web", "exit", "1");
    answer(
        $d,
        "startvm_web",
        "err",
        "VBoxManage: error: The virtual machine 'web' has terminated unexpectedly during " +
            "startup\n" +
            "VBoxManage: error: Details: code NS_ERROR_FAILURE (0x80004005), component " +
            "MachineWrap, interface IMachine\n");
    try {
        start(fakeHost(), "web");
        missed("start");
    } catch (e) {
        testing.assertEqual(errorCode($e), "NS_ERROR_FAILURE");
        testing.assertContains($e.message, "(NS_ERROR_FAILURE, exit 1)");
    }
}

func testOutputBeyondTheCapIsRefused() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    answer($d, "list_vms", "out", strings.replicate("x", 4194305));
    try {
        vms(fakeHost());
        missed("big output");
    } catch (e) {
        testing.assertEqual(
            $e.message,
            "virtualbox: list vms: printed more than 4194304 characters");
        testing.assertEqual($e.kind, "limit");
    }
    answer($d, "list_vms", "out", strings.replicate("\n", 50001));
    try {
        vms(fakeHost());
        missed("many lines");
    } catch (e) {
        testing.assertEqual($e.message, "virtualbox: list vms: printed more than 50000 lines");
        testing.assertEqual($e.kind, "limit");
    }
    answer($d, "list_vms", "out", "");
    answer($d, "list_vms", "err", strings.replicate("y\n", 200000));
    answer($d, "list_vms", "exit", "1");
    try {
        vms(fakeHost());
        missed("big error");
    } catch (e) {
        testing.assertEqual($e.message, "virtualbox: list vms: y (exit 1)");
    }
}
