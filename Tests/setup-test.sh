#!/bin/bash
# Tests bin/mic-bridge with stand-ins for ssh, scp and the macOS commands that would change this Mac.
set -uo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
failures=0
base=$(mktemp -d)
trap 'rm -rf "$base"' EXIT

# A fresh Mac with a built mic-bridge, and another Mac described by files in $state.
new_mac() {
    work=$(mktemp -d "$base/XXXXXX")
    state=$work/state
    export state HOME=$work/home
    mkdir -p "$state" "$HOME" "$work/bin" "$work/stubs" "$work/dist/Mic Bridge.app" "$work/dist/remote/MicBridge.driver/Contents"
    touch "$state/log"
    cp "$root/bin/mic-bridge" "$work/bin/"
    cp "$root/driver/Info.plist" "$work/dist/remote/MicBridge.driver/Contents/"
    touch "$work/dist/remote/micbridge" "$work/dist/remote/install-driver"
    for name in scp open pkill; do stub "$name" 'true'; done
    stub pgrep 'false'
    stub defaults 'case $1 in write) echo "$5" >"$state/host";; read) cat "$state/host" 2>/dev/null;; delete) rm "$state/host";; esac'
    stub ssh-copy-id 'touch "$state/key-accepted"'
    stub ssh-keygen 'mkdir -p ~/.ssh; touch ~/.ssh/id_ed25519.pub'
    stub ssh '
        if [ -f "$state/unreachable" ]; then echo "ssh: connect to host mini port 22: Connection refused" >&2; exit 255; fi
        if [ ! -f "$state/key-accepted" ]; then echo "me@mini: Permission denied (publickey)." >&2; exit 255; fi
        case "$*" in *PlistBuddy*) cat "$state/driver" 2>/dev/null;; esac'
}

stub() {
    printf '#!/bin/bash\necho "%s $*" >>"$state/log"\n%s\n' "$1" "$2" >"$work/stubs/$1"
    chmod +x "$work/stubs/$1"
}

mic_bridge() {
    output=$(PATH="$work/stubs:$PATH" "$work/bin/mic-bridge" "$@" 2>&1 </dev/null)
    code=$?
}

check() {
    if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; echo "$output" | sed 's/^/      /'; failures=$((failures + 1)); fi
}
logged() { grep -q -- "$1" "$state/log"; }

new_mac; echo 1 >"$state/driver"; mic_bridge setup me@mini
check "a first setup creates a key and gets it accepted" '[ $code = 0 ] && logged "^ssh-keygen" && logged "^ssh-copy-id me@mini"'
check "a first setup installs and opens the app" '[ -d "$HOME/Applications/Mic Bridge.app" ] && logged "^open .*Mic Bridge.app"'
check "a first setup remembers the other Mac" '[ "$(cat "$state/host")" = me@mini ]'

new_mac; echo 1 >"$state/driver"; mkdir ~/.ssh; touch ~/.ssh/id_rsa.pub; mic_bridge setup me@mini
check "an existing key is used" '[ $code = 0 ] && ! logged "^ssh-keygen" && logged "^ssh-copy-id"'

new_mac; touch "$state/key-accepted"; echo 1 >"$state/driver"; echo me@mini >"$state/host"; mic_bridge setup
check "an upgrade needs no host, password or driver install" '[ $code = 0 ] && logged "scp .*me@mini:" && ! logged "ssh-copy-id" && ! logged "sudo"'

check "an upgrade clears the old files first" '[ "$(grep -n "rm -rf ~/.local/share/mic-bridge ~" "$state/log" | cut -d: -f1)" -lt "$(grep -n "^scp" "$state/log" | head -1 | cut -d: -f1)" ]'

new_mac; touch "$state/key-accepted"; echo 0 >"$state/driver"; mic_bridge setup me@mini
check "a driver install without a terminal says what to run" '[ $code = 1 ] && [[ $output == *"ssh -t me@mini sudo .local/share/mic-bridge/install-driver"* ]]'
check "the app is not installed before the driver is" '[ ! -e "$HOME/Applications/Mic Bridge.app" ]'

new_mac; touch "$state/unreachable"; mic_bridge setup me@mini
check "an unreachable Mac points to Remote Login" '[ $code = 1 ] && [[ $output == *"Connection refused"*"Remote Login"* ]] && ! logged "^ssh-copy-id"'

new_mac; rm -r "$work/dist"; mic_bridge setup me@mini
check "a source folder that is not built yet says so" '[ $code = 1 ] && [[ $output == *"build.sh"* ]] && ! logged "^ssh"'

new_mac; mic_bridge setup
check "setup asks which Mac when none is known" '[ $code = 1 ] && [[ $output == *"mic-bridge setup <user>@<host>"* ]]'

new_mac; mic_bridge setup -oProxyCommand=x
check "a host that looks like an option is refused" '[ $code = 1 ] && ! logged "^ssh"'

new_mac; touch "$state/key-accepted"; echo me@mini >"$state/host"; mkdir -p "$HOME/Applications/Mic Bridge.app"; mic_bridge remove
check "remove cleans up both Macs" '[ $code = 0 ] && logged "ssh .*install-driver --remove" && [ ! -e "$HOME/Applications/Mic Bridge.app" ] && [ ! -e "$state/host" ]'

[ $failures = 0 ] && echo "All setup tests passed." || { echo "$failures failed."; exit 1; }
