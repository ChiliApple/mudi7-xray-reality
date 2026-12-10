#!/bin/sh
# tests/xray-on.test.sh — offline test of scripts/xray-on with stubs.
# Changes nothing on the system: ip, netstat, sleep, the init scripts, hev and
# xray-off are replaced by stubs in a temp dir. Runs with any POSIX sh
# (BusyBox on the router, Git Bash, Linux).
#
# Usage:  sh tests/xray-on.test.sh
set -u

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
XRAY_ON="$REPO_ROOT/scripts/xray-on"
PASS=0; FAIL=0

ok()   { PASS=$((PASS+1)); echo "  ok   $*"; }
bad()  { FAIL=$((FAIL+1)); echo "  FAIL $*"; }
has()  { grep -q -- "$2" "$1" 2>/dev/null; }

# setup <xray_listens:0|1> <hev_present:0|1>  -> prints temp dir
setup() {
    T="$(mktemp -d)"
    mkdir -p "$T/bin" "$T/initd"
    : > "$T/log"
    [ "$1" = 1 ] && : > "$T/xray_ok"

    cat > "$T/bin/netstat" <<EOF
#!/bin/sh
[ -f "$T/listen" ] && echo "tcp 0 0 127.0.0.1:10808 0.0.0.0:* LISTEN"
exit 0
EOF
    cat > "$T/bin/ip" <<EOF
#!/bin/sh
echo "ip \$*" >> "$T/log"
case "\$*" in
  "-4 route show dev br-lan"*) echo "192.168.8.0/24 dev br-lan proto kernel scope link src 192.168.8.1" ;;
  "link show tun0") [ -f "$T/tun" ] || exit 1 ;;
esac
exit 0
EOF
    printf '#!/bin/sh\nexit 0\n' > "$T/bin/sleep"
    cat > "$T/initd/xray" <<EOF
#!/bin/sh
echo "xray \$1" >> "$T/log"
[ "\$1" = start ] && [ -f "$T/xray_ok" ] && : > "$T/listen"
exit 0
EOF
    cat > "$T/initd/hev" <<EOF
#!/bin/sh
echo "hev \$1" >> "$T/log"
[ "\$1" = start ] && : > "$T/tun"
exit 0
EOF
    printf '#!/bin/sh\necho "xray-off" >> "%s/log"\nexit 0\n' "$T" > "$T/off"
    [ "$2" = 1 ] && printf '#!/bin/sh\nexit 0\n' > "$T/hev-bin"
    chmod +x "$T/bin/"* "$T/initd/"* "$T/off"
    [ -f "$T/hev-bin" ] && chmod +x "$T/hev-bin"
    echo "$T"
}

# run <dir>  -> sets RC, output in <dir>/out
run() {
    PATH="$1/bin:$PATH" XRAY_ON_INITD="$1/initd" XRAY_ON_OFF="$1/off" \
    XRAY_ON_HEV_BIN="$1/hev-bin" XRAY_ON_SOCKS_WAIT=3 \
        sh "$XRAY_ON" > "$1/out" 2>&1
    RC=$?
}

echo "xray-on: no SOCKS listener -> rollback"
T="$(setup 0 1)"; run "$T"
[ "$RC" = 1 ] && ok "exit 1" || bad "exit 1 (got $RC)"
has "$T/log" "^xray-off$" && ok "xray-off called" || bad "xray-off called"
has "$T/log" "^hev start" && bad "hev not started" || ok "hev not started"
has "$T/log" "ip rule add" && bad "no ip rule added" || ok "no ip rule added"
has "$T/log" "ip route replace" && bad "table 200 untouched" || ok "table 200 untouched"
has "$T/out" "not listening" && ok "message names the listener" || bad "message names the listener"
has "$T/out" "tunnel ACTIVE" && bad "no ACTIVE message" || ok "no ACTIVE message"
rm -rf "$T"

echo "xray-on: SOCKS listener up -> tunnel on"
T="$(setup 1 1)"; run "$T"
[ "$RC" = 0 ] && ok "exit 0" || bad "exit 0 (got $RC)"
has "$T/log" "^hev start" && ok "hev started" || bad "hev started"
has "$T/log" "ip route replace default dev tun0 table 200" && ok "default route in table 200" || bad "default route in table 200"
has "$T/log" "ip rule add from 192.168.8.0/24 lookup 200 pref 200" && ok "LAN rule pref 200" || bad "LAN rule pref 200"
has "$T/log" "^xray-off$" && bad "xray-off not called" || ok "xray-off not called"
has "$T/out" "tunnel ACTIVE" && ok "ACTIVE message" || bad "ACTIVE message"
rm -rf "$T"

echo "xray-on: hev binary missing -> abort before anything"
T="$(setup 1 0)"; run "$T"
[ "$RC" = 1 ] && ok "exit 1" || bad "exit 1 (got $RC)"
has "$T/log" "^xray start" && bad "xray not started" || ok "xray not started"
rm -rf "$T"

echo "passed: $PASS, failed: $FAIL"
[ "$FAIL" = 0 ]
