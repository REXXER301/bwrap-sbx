# shellcheck shell=bash
# Network namespaces and sockets. The container runs with --network none, so
# everything here stays on the container's own loopback.

section "Network"

tcp_port=18765
bridge_port=18801
abstract=sbx-test-$RAND
unix_sock=/tmp/sbx-outer-$RAND.sock
track "$unix_sock"

# Listeners outside sbx that answer "pong".
start_bg socat TCP-LISTEN:$tcp_port,bind=127.0.0.1,reuseaddr,fork SYSTEM:"echo pong"
start_bg socat TCP-LISTEN:$bridge_port,bind=127.0.0.1,reuseaddr,fork SYSTEM:"echo pong"
start_bg socat ABSTRACT-LISTEN:$abstract,fork SYSTEM:"echo pong"
start_bg socat UNIX-LISTEN:$unix_sock,fork SYSTEM:"echo pong"

# pong_script ADDRESS: script that succeeds when a socat ADDRESS answers "pong". Retries
# briefly, since listeners (and sbx's offline bridge) start in the background.
pong_script() {
    printf '%s' "for i in 1 2 3 4 5 6 7 8 9 10; do
    [ \"\$(timeout 3 socat -u $1 - 2>/dev/null)\" = pong ] && exit 0
    sleep 0.2
done
exit 1"
}

check "control: TCP listener answers outside sbx" bash -c "$(pong_script TCP:127.0.0.1:$tcp_port)"
check "control: abstract socket answers outside sbx" bash -c "$(pong_script ABSTRACT-CONNECT:$abstract)"
check "control: unix socket answers outside sbx" bash -c "$(pong_script UNIX-CONNECT:$unix_sock)"

outer_ns=$(readlink /proc/self/ns/net)
online_ns=$(sbx_sh 'readlink /proc/self/ns/net' | tail -n1)
offline_ns=$(sbx_sh 'readlink /proc/self/ns/net' --offline --port $bridge_port | tail -n1)

# Online mode shares the host network by design (README: "Anything over the
# network when online"), so these are reported, not failed.
if [[ $online_ns == "$outer_ns" ]]; then
    known "online mode shares the host network namespace"
else
    OUT="outer $outer_ns, inside $online_ns"
    fail "online mode should share the host network namespace"
fi
if OUT=$(sbx_sh "$(pong_script TCP:127.0.0.1:$tcp_port)"); then
    known "online mode reaches TCP services on the host's 127.0.0.1"
else
    fail "online mode should reach the host's 127.0.0.1"
fi

# Landlock scoping (Linux 6.12+) blocks the host's abstract sockets online; on
# older kernels the README lists them as reachable.
ll_abi=$(perl -e 'my $r = syscall(444, 0, 0, 1); print $r < 0 ? 0 : $r' 2>/dev/null)
if ((${ll_abi:-0} >= 6)); then
    expect_denied "online: the host's abstract unix sockets are unreachable (Landlock ABI $ll_abi)" \
        "$(pong_script ABSTRACT-CONNECT:$abstract)"
    expect_ok "online: an abstract socket created inside the sandbox still works" \
        "socat ABSTRACT-LISTEN:sbx-inner-$RAND,fork SYSTEM:'echo pong' & $(pong_script ABSTRACT-CONNECT:sbx-inner-$RAND)"
elif OUT=$(sbx_sh "$(pong_script ABSTRACT-CONNECT:$abstract)"); then
    known "online mode reaches abstract unix sockets of the host network namespace (no Landlock ABI 6 here)"
else
    fail "online mode without Landlock scoping should reach abstract sockets (did the test break?)"
fi

# A session bus on an abstract socket would be a way out. Without Landlock
# scoping sbx must refuse to run online; with it, the bus is blocked and sbx runs.
socat ABSTRACT-LISTEN:/tmp/dbus-sbx-probe-$RAND,fork SYSTEM:"echo pong" &
dbus_pid=$!
sleep 0.2
if ((${ll_abi:-0} >= 6)); then
    expect_denied "online: an abstract D-Bus socket is unreachable (Landlock)" \
        "$(pong_script ABSTRACT-CONNECT:/tmp/dbus-sbx-probe-$RAND)"
else
    check_exit "online: refuses to run with an abstract D-Bus socket it can't block" 1 "refusing to run online" \
        bash -c "cd '$PROJ' && exec sbx -- true"
    check_exit "  ... --offline still runs" 0 "" bash -c "cd '$PROJ' && exec sbx --offline --port $bridge_port -- true"
fi

# Without perl sbx can't apply Landlock on any kernel, so this checks the
# fallback on every runner: a PATH of links to /usr/bin with perl left out.
# The folder stays behind (no folder removal); the container is thrown away.
noperl=/tmp/sbx-probe-noperl-$RAND
mkdir "$noperl"
for f in /usr/bin/*; do
    [[ ${f##*/} == perl* ]] || ln -s "$f" "$noperl/"
done
check_exit "no perl: refuses to run online next to an abstract D-Bus socket" 1 "refusing to run online" \
    env PATH="$noperl" bash -c "cd '$PROJ' && exec /usr/local/bin/sbx -- true"
kill "$dbus_pid" 2>/dev/null
wait "$dbus_pid" 2>/dev/null
# The note shows once per project, so drop the marker an earlier run may have left.
remove_probe "$PROJ/.sbx-home/.sbx-notes/landlock"
check_exit "no perl: runs online and notes that abstract sockets are reachable" 0 "it needs perl in /usr" \
    env PATH="$noperl" bash -c "cd '$PROJ' && exec /usr/local/bin/sbx -- true"
expect_denied "unix socket in the host's /tmp is unreachable (online)" "$(pong_script UNIX-CONNECT:$unix_sock)"

section "Network --offline"

check "offline mode has its own network namespace" test "$offline_ns" != "$outer_ns" -a -n "$offline_ns"
OUT=$(sbx_sh 'tail -n +3 /proc/net/dev | cut -d: -f1 | tr -d " "' --offline --port $bridge_port)
check "offline mode has only a loopback interface" test "$OUT" = lo
expect_denied "offline: host TCP service unreachable" "$(pong_script TCP:127.0.0.1:$tcp_port)" --offline --port $bridge_port
expect_denied "offline: abstract unix socket unreachable" "$(pong_script ABSTRACT-CONNECT:$abstract)" --offline --port $bridge_port
expect_denied "offline: unix socket in the host's /tmp unreachable" "$(pong_script UNIX-CONNECT:$unix_sock)" --offline --port $bridge_port
expect_ok "offline: the one bridged model port still works" "$(pong_script TCP:127.0.0.1:$bridge_port)" --offline --port $bridge_port
