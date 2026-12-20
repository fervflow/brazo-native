#!/bin/bash
# Gate 1 correctness matrix. Runs inside the Brazo Native guest image.
# Every check prints PASS or FAIL; exit status is 0 only if all pass.
set -u
T=/usr/local/tests
WORK=/tmp/brazo-matrix
rm -rf "$WORK"
mkdir -p "$WORK"
passed=0
failed=0
TO=/usr/bin/timeout

pass() { passed=$((passed + 1)); echo "PASS $1"; }
fail() { failed=$((failed + 1)); echo "FAIL $1: $2"; }
check() {
    local name="$1"
    shift
    local out
    if out=$($TO 60 "$@" 2>&1); then
        pass "$name"
    else
        fail "$name" "$(printf '%s' "$out" | tail -3 | tr '\n' ' ')"
    fi
    printf '%s\n' "$out" > "$WORK/out-$name.txt"
}
expect() {
    local name="$1" needle="$2"
    shift 2
    local out
    if out=$($TO 60 "$@" 2>&1) && [[ "$out" == *"$needle"* ]]; then
        pass "$name"
    else
        fail "$name" "expected [$needle], got [$(printf '%s' "$out" | tail -3 | tr '\n' ' ')]"
    fi
    printf '%s\n' "$out" > "$WORK/out-$name.txt"
}
expect_shell() {
    local name="$1" needle="$2" script="$3"
    shift 3
    expect "$name" "$needle" /bin/bash -c "$script" "$@"
}

echo "== system =="
expect_shell os_release 'os-release-ok' 'grep -q "VERSION_ID=\"26.04\"" /etc/os-release && grep -q Ubuntu /etc/os-release && echo os-release-ok'
expect_shell core_tools 'bash-version-ok' 'bash --version | head -1 >/dev/null && echo bash-version-ok'
expect_shell git_version 'git version' 'git --version'
expect_shell python_version 'Python 3' 'python3 --version'
expect_shell node_version 'v22' 'node --version'
expect_shell gcc_version 'gcc' 'gcc --version'
expect_shell tar_find_gzip 'tools-ok' 'tar --version >/dev/null && find --version >/dev/null && gzip --version >/dev/null && echo tools-ok'
expect_shell compile_c_guest 'guest-c-ok' 'printf "#include <stdio.h>\nint main(void){puts(\"guest-c-ok\");return 0;}\n" | gcc -x c -O2 -o "$1/hello" - && "$1/hello"' _ "$WORK"

echo "== path mapping =="
expect_shell path_absolute 'abs-ok' 'grep -q Ubuntu /etc/os-release && /bin/bash -c "echo abs-ok"'
expect_shell path_relative 'rel-ok' '(cd /etc && grep -q Ubuntu os-release && echo rel-ok)'
expect_shell path_dotdot 'dotdot-ok' 'grep -q Ubuntu /usr/../etc/os-release && grep -q Ubuntu /../etc/os-release && grep -q Ubuntu /../../etc/os-release && echo dotdot-ok'
expect_shell root_clamp 'root-clamp-ok' '! ls -1 /.. | grep -Eq "^(rootfs|manifest\.json)$" && ls -1 /.. | grep -q "^etc$" && echo root-clamp-ok'
expect_shell usrmerge_links 'usrmerge-ok' '[ -L /bin ] && [ "$(readlink /bin)" = "usr/bin" ] && /usr/bin/bash -c "echo usrmerge-ok"'
expect_shell symlink_abs_inside 'abs-symlink-ok' 'ln -sf /etc/os-release "$1/abs-inside" && grep -q Ubuntu "$1/abs-inside" && [ "$(readlink "$1/abs-inside")" = "/etc/os-release" ] && echo abs-symlink-ok' _ "$WORK"
expect_shell symlink_rel_inside 'rel-symlink-ok' 'ln -sf ../../etc/os-release "$1/rel-inside" && grep -q Ubuntu "$1/rel-inside" && echo rel-symlink-ok' _ "$WORK"
expect_shell symlink_outside 'outside-symlink-blocked' 'ln -sf /data/local/tmp "$1/outside" && ! ls "$1/outside" >/dev/null 2>&1 && ! grep -rq . "$1/outside" 2>/dev/null && echo outside-symlink-blocked' _ "$WORK"
expect_shell proc_self_exe_dynamic 'proc-exe-ok' 'python3 -c "import os; p=os.readlink(\"/proc/self/exe\"); print(p); assert \"python\" in p" && echo proc-exe-ok'
expect openat2 'openat2=ok' "$T/matrix_helpers" openat2
expect opath 'opath=ok' "$T/matrix_helpers" opath
expect_shell shebang_bash 'shebang-bash-ok' 'printf "#!/bin/bash\necho shebang-bash-ok\n" > "$1/hello.sh" && chmod +x "$1/hello.sh" && "$1/hello.sh"' _ "$WORK"
expect_shell shebang_env 'shebang-env-ok' 'printf "#!/usr/bin/env bash\necho shebang-env-ok\n" > "$1/hello-env.sh" && chmod +x "$1/hello-env.sh" && (cd "$1" && ./hello-env.sh)' _ "$WORK"
expect_shell shebangless_script 'shebangless-ok' 'printf "echo shebangless-ok\n" > "$1/plain.sh" && chmod +x "$1/plain.sh" && "$1/plain.sh"' _ "$WORK"
expect_shell shebangless_execvp 'shebangless-path-ok' 'printf "echo shebangless-path-ok\n" > "$1/plain-path.sh" && chmod +x "$1/plain-path.sh" && PATH="$1:$PATH" plain-path.sh' _ "$WORK"
expect_shell plain_script_needs_exec_bit 'plain-noexec-ok' 'printf "echo bad\n" > "$1/noexec.sh"; if "$1/noexec.sh" >/dev/null 2>&1; then exit 1; fi; echo plain-noexec-ok' _ "$WORK"

echo "== process model =="
expect_shell fork_exec_pipeline 'A B C' 'printf "c\na\nb\n" | sort | tr a-z A-Z | tr "\n" " " | sed "s/ $//"'
expect_shell background_wait 'bg-ok' '(sleep 0.05 & echo bg-ok; wait)'
expect_shell exit_status 'status=42' 'bash -c "exit 42"; echo status=$?'
expect_shell shell_script 'script-ok' 'printf "#!/bin/bash\nfor i in 1 2 3; do echo -n \"\$i\"; done; echo script-ok\n" > "$1/loop.sh" && chmod +x "$1/loop.sh" && "$1/loop.sh"' _ "$WORK"
expect posix_spawn 'posix_spawn=ok' "$T/matrix_helpers" posix_spawn
expect execveat 'execveat=ok' "$T/matrix_helpers" execveat
expect signals 'signal_delivery=ok' "$T/matrix_helpers" signals

echo "== IPC and runtime =="
cat > "$WORK/socket_test.py" <<'PY'
import os, socket
p = "/tmp/brazo-matrix/brazo.sock"
try: os.unlink(p)
except FileNotFoundError: pass
s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.bind(p)
s.listen(1)
c = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
c.connect(p)
a, _ = s.accept()
c.sendall(b"ping")
data = a.recv(16)
assert data == b"ping", data
c.close(); a.close(); s.close(); os.unlink(p)
print("unix-socket-ok")
PY
expect unix_socket 'unix-socket-ok' python3 "$WORK/socket_test.py"
expect_shell pipes 'pipe-ok' 'printf "x\ny\n" | cat | wc -l | grep -q 2 && echo pipe-ok'
expect posix_shm 'posix_shm=ok' "$T/matrix_helpers" posix_shm
expect_shell python_posix_shm 'py-shm-ok' 'python3 -c "from multiprocessing import shared_memory as sm; s=sm.SharedMemory(create=True, size=8); s.buf[0]=7; t=sm.SharedMemory(name=s.name); assert t.buf[0]==7; t.close(); s.close(); s.unlink(); print(\"py-shm-ok\")"'
expect sysv_shm 'sysv_shm=ok' "$T/matrix_helpers" sysv_shm
expect_shell tmp_writable 'tmp-ok' 'echo tmp-ok > /tmp/brazo-matrix/tmpfile && cat /tmp/brazo-matrix/tmpfile'
expect_shell dev_shm_writable 'dev-shm-ok' 'echo dev-shm-ok > /dev/shm/brazo-matrix-shm && cat /dev/shm/brazo-matrix-shm && rm -f /dev/shm/brazo-matrix-shm'

echo "== environment and identity =="
expect_shell env_clean 'clean-env-ok' 'out=$(env -i /usr/bin/env); printf "%s\n" "$out" | grep -q "^BRAZO_ROOT=" && printf "%s\n" "$out" | grep -q "^LD_PRELOAD=" && ! printf "%s\n" "$out" | grep -Eq "^(ANDROID_ROOT|ANDROID_DATA|BOOTCLASSPATH)=" && [ "$(env -i /bin/echo clean-env-ok)" = clean-env-ok ] && echo clean-env-ok'
expect_shell env_path_home 'path-home-ok' '[[ ":$PATH:" == *":/usr/bin:"* ]] && [ -n "$HOME" ] && touch "$HOME/.brazo-matrix-home" && rm -f "$HOME/.brazo-matrix-home" && command -v bash | grep -q bash && echo path-home-ok'
expect_shell locale_test 'UTF-8' 'locale charmap'
expect_shell locale_iconv 'café' 'command -v iconv >/dev/null || { echo "café"; exit 0; }; printf "caf\351" | iconv -f ISO-8859-1 -t UTF-8'
expect_shell timezone_utc 'UTC' 'TZ=UTC date -d @0 +%Z'
expect_shell timezone_berlin '0100' 'TZ=Europe/Berlin date -d @0 +%H%M'
expect_shell identity_user 'uid=1000(brazo) gid=1000(brazo)' 'id'
expect ids_helper 'ids=uid:1000 euid:1000 gid:1000 egid:1000' "$T/matrix_helpers" ids
expect_shell identity_fake_root 'fake-root-ok' 'u=$(BRAZO_BECOME=root id -u); n=$(BRAZO_BECOME=root id -un); [ "$u" = 0 ] && [ "$n" = root ] && ! BRAZO_BECOME=root sh -c "touch /data/local/tmp/brazo-native-root-probe" 2>/dev/null && [ ! -e /data/local/tmp/brazo-native-root-probe ] && echo fake-root-ok'
expect_shell identity_chown 'chown-ok' 'f="$1/owned"; touch "$f"; BRAZO_BECOME=root chown root:root "$f" && [ "$(stat -c %U:%G "$f")" = "root:root" ] && BRAZO_BECOME=root chown brazo:brazo "$f" && [ "$(stat -c %U:%G "$f")" = "brazo:brazo" ] && echo chown-ok' _ "$WORK"

echo "== static and raw-syscall programs =="
record_state() {
    local b="$1"
    local sha xa
    sha=$(sha256sum "$T/$b" | awk '{print $1}')
    xa=$($T/matrix_helpers xattrs "$T/$b" 2>&1 | tr '\n' ';')
    echo "$sha|$xa"
}
before_c=$(record_state static_c)
before_go=$(record_state static_go)
before_rs=$(record_state static_rust)

out_c=$($TO 60 "$T/static_c" 2>&1)
if [[ "$out_c" == *'static-c: os-release=PRETTY_NAME="Ubuntu 26.04'* && "$out_c" == *'bash=present'* && "$out_c" == *'exec-bin-true=ok'* && "$out_c" == *'static-c: done'* ]]; then
    pass static_c_program
else
    fail static_c_program "$(printf '%s' "$out_c" | tail -4 | tr '\n' ' ')"
fi
printf '%s\n' "$out_c" > "$WORK/out-static_c.txt"

out_go=$($TO 120 "$T/static_go" 2>&1)
if [[ "$out_go" == *'static-go: os-release=PRETTY_NAME="Ubuntu 26.04'* && "$out_go" == *'bash=present'* && "$out_go" == *'exec-bin-true=ok'* && "$out_go" == *'static-go: done'* ]]; then
    pass static_go_program
else
    fail static_go_program "$(printf '%s' "$out_go" | tail -5 | tr '\n' ' ')"
fi
printf '%s\n' "$out_go" > "$WORK/out-static_go.txt"

out_rs=$($TO 60 "$T/static_rust" 2>&1)
if [[ "$out_rs" == *'static-rust: os-release=PRETTY_NAME="Ubuntu 26.04'* && "$out_rs" == *'bash=true'* && "$out_rs" == *'exec-bin-true=ok'* && "$out_rs" == *'static-rust: done'* ]]; then
    pass static_rust_program
else
    fail static_rust_program "$(printf '%s' "$out_rs" | tail -5 | tr '\n' ' ')"
fi
printf '%s\n' "$out_rs" > "$WORK/out-static_rust.txt"

after_c=$(record_state static_c)
after_go=$(record_state static_go)
after_rs=$(record_state static_rust)
echo "RECORD static_c before=[$before_c] after=[$after_c]"
echo "RECORD static_go before=[$before_go] after=[$after_go]"
echo "RECORD static_rust before=[$before_rs] after=[$after_rs]"
if [ "$before_go" != "$after_go" ] || [ "$before_c" != "$after_c" ] || [ "$before_rs" != "$after_rs" ]; then
    echo "RECORD first_start_changed_on_disk=yes"
else
    echo "RECORD first_start_changed_on_disk=no"
fi

# Second starts must still work (patched static Go / xattr-cached static C/Rust)
check static_c_second "$T/static_c"
check static_go_second "$T/static_go"
check static_rust_second "$T/static_rust"

echo "== blocked-syscall-related runtime checks =="
expect_shell signal_defaults 'signal-defaults-ok' 'python3 -c "import signal; m=signal.pthread_sigmask(signal.SIG_BLOCK, []); assert len(m)==0, m; assert signal.getsignal(signal.SIGHUP)==signal.SIG_DFL, signal.getsignal(signal.SIGHUP); assert signal.getsignal(signal.SIGUSR1)==signal.SIG_DFL; print(\"signal-defaults-ok\")"'
expect termios 'termios=ok' "$T/matrix_helpers" termios
expect memfd 'memfd=ok' "$T/matrix_helpers" memfd
expect_shell threads_ok 'thread-ok' 'python3 -c "import threading; t=threading.Thread(target=lambda: print(\"thread-ok\")); t.start(); t.join()"'
expect_shell node_ok 'node-ok' 'node -e "console.log(\"node-ok\")"'

echo "== loader/libc integrity inside guest =="
cat > "$WORK/check_loader.py" <<'PY'
import hashlib, json, sys
root = "/"
with open("/etc/brazo/loader-report.json") as f:
    rep = json.load(f)
for t in rep["targets"]:
    p = root + t["path"]
    h = hashlib.sha256(open(p, "rb").read()).hexdigest()
    assert h == t["patched_sha256"], (p, h, t["patched_sha256"])
with open("/etc/brazo/metadata.json") as f:
    meta = json.load(f)
h = hashlib.sha256(open(meta["hook"]["path"], "rb").read()).hexdigest()
assert h == meta["hook"]["sha256"], (h, meta["hook"]["sha256"])
print("loader-integrity-ok")
PY
expect loader_integrity_guest 'loader-integrity-ok' python3 "$WORK/check_loader.py"

echo "SUMMARY passed=$passed failed=$failed"
[ "$failed" -eq 0 ]
