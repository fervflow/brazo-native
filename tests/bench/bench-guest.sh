#!/bin/sh
# Gate 1 A/B guest benchmark, POSIX sh so it runs in both the native Ubuntu
# rootfs (bash -c) and the existing Brazo proot container (/bin/sh -s).
# Prints INFO lines and RESULT lines; setup is excluded from timings.
set -u
WORK=/tmp/brazo-bench
TREE=$WORK/tree
REPO=$WORK/repo
HELPER=$WORK/helper
mkdir -p "$WORK" 2>/dev/null

if [ "$(cat "$WORK/.ready" 2>/dev/null)" != "brazo-bench-v2" ]; then
    rm -rf "$TREE" "$REPO" "$HELPER" "$HELPER.c" "$WORK/walk.py"
    mkdir -p "$TREE"
    i=0
    while [ "$i" -lt 40 ]; do
        d="$TREE/dir$i"
        mkdir -p "$d"
        j=0
        while [ "$j" -lt 20 ]; do
            printf 'brazo benchmark file %s %s\nline two\nline three\n' "$i" "$j" > "$d/file$j.txt"
            j=$((j + 1))
        done
        i=$((i + 1))
    done

    cat > "$WORK/helper.c" <<'EOF'
#define _GNU_SOURCE
#include <dirent.h>
#include <fcntl.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
extern char **environ;
static uint64_t now_ns(void) {
    struct timespec ts; clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000000000ull + (uint64_t)ts.tv_nsec;
}
static void add_file(const char *path, char ***list, size_t *n, size_t *cap) {
    if (*n == *cap) {
        size_t nc = *cap ? *cap * 2 : 256;
        char **nl = (char **)realloc(*list, nc * sizeof(char *));
        if (!nl) exit(3);
        *list = nl; *cap = nc;
    }
    char *c = strdup(path); if (!c) exit(3); (*list)[(*n)++] = c;
}
static void collect(const char *dir, char ***list, size_t *n, size_t *cap) {
    DIR *d = opendir(dir); if (!d) return;
    struct dirent *de;
    while ((de = readdir(d)) != NULL) {
        if (!strcmp(de->d_name, ".") || !strcmp(de->d_name, "..")) continue;
        char p[PATH_MAX]; int r = snprintf(p, sizeof(p), "%s/%s", dir, de->d_name);
        if (r < 0 || (size_t)r >= sizeof(p)) continue;
        struct stat st; if (stat(p, &st) != 0) continue;
        if (S_ISDIR(st.st_mode)) collect(p, list, n, cap);
        else if (S_ISREG(st.st_mode)) add_file(p, list, n, cap);
    }
    closedir(d);
}
static int cmp_str(const void *a, const void *b) { return strcmp(*(const char *const *)a, *(const char *const *)b); }
int main(int argc, char **argv) {
    if (argc >= 4 && (!strcmp(argv[1], "stat") || !strcmp(argv[1], "open"))) {
        char **files = NULL; size_t n = 0, cap = 0;
        collect(argv[2], &files, &n, &cap);
        if (!n) return 2;
        qsort(files, n, sizeof(char *), cmp_str);
        int passes = atoi(argv[3]);
        uint64_t t0 = now_ns(), sum = 0; int fail = 0;
        for (int p = 0; p < passes; p++) for (size_t i = 0; i < n; i++) {
            if (!strcmp(argv[1], "stat")) {
                struct stat st; if (stat(files[i], &st)) fail++; else sum += (uint64_t)st.st_size;
            } else {
                int fd = open(files[i], O_RDONLY | O_CLOEXEC); if (fd < 0) { fail++; continue; }
                char b[64]; ssize_t r = read(fd, b, sizeof(b)); if (r <= 0) fail++; else sum += (uint64_t)r;
                close(fd);
            }
        }
        uint64_t t1 = now_ns(); (void)sum;
        printf("RESULT name=%s total_ns=%llu ops=%llu failures=%d\n",
               !strcmp(argv[1], "stat") ? "stat" : "open_read_close",
               (unsigned long long)(t1 - t0), (unsigned long long)n * (unsigned long long)passes, fail);
        return 0;
    }
    if (argc >= 4 && !strcmp(argv[1], "launch")) {
        int num = atoi(argv[2]); char **args = &argv[3];
        uint64_t t0 = now_ns(); int fail = 0;
        for (int i = 0; i < num; i++) {
            pid_t pid = fork(); if (pid < 0) { fail++; continue; }
            if (pid == 0) {
                int nfd = open("/dev/null", O_WRONLY);
                if (nfd >= 0) { dup2(nfd, 1); dup2(nfd, 2); if (nfd > 2) close(nfd); }
                execve(args[0], args, environ); _exit(127);
            }
            int st = 0; if (waitpid(pid, &st, 0) != pid || !WIFEXITED(st) || WEXITSTATUS(st)) fail++;
        }
        uint64_t t1 = now_ns();
        printf("RESULT name=launch_%s total_ns=%llu ops=%d failures=%d\n",
               strrchr(args[0], '/') ? strrchr(args[0], '/') + 1 : args[0],
               (unsigned long long)(t1 - t0), num, fail);
        return 0;
    }
    if (argc >= 3 && !strcmp(argv[1], "cpu_hash")) {
        long long iters = atoll(argv[2]);
        uint64_t x = 88172645463325252ull, acc = 0; volatile uint64_t sink = 0;
        uint64_t t0 = now_ns();
        for (long long i = 0; i < iters; i++) { x ^= x << 13; x ^= x >> 7; x ^= x << 17; acc += x; }
        uint64_t t1 = now_ns(); sink = acc; (void)sink;
        printf("RESULT name=cpu_hash total_ns=%llu ops=1\n", (unsigned long long)(t1 - t0));
        return 0;
    }
    return 2;
}
EOF
    gcc -O2 -o "$HELPER" "$WORK/helper.c" || exit 1

    cat > "$WORK/walk.py" <<'EOF'
import hashlib, json, os, pathlib, sys, urllib.parse, email, http.client
root = sys.argv[1]
n = 0
total = 0
for dirpath, dirnames, filenames in os.walk(root):
    for name in filenames:
        st = os.stat(os.path.join(dirpath, name))
        total += st.st_size
        n += 1
h = hashlib.sha256(str((n, total)).encode()).hexdigest()
json.loads(json.dumps({"n": n, "total": total, "h": h}))
EOF

    cp -a "$TREE" "$REPO"
    (
        cd "$REPO" || exit 1
        git init -q
        git config user.email bench@example.invalid
        git config user.name bench
        git add .
        git commit -qm "bench tree"
    ) >/dev/null 2>&1 || exit 1
    printf 'brazo-bench-v2\n' > "$WORK/.ready"
fi

echo "INFO os=$(grep '^PRETTY_NAME=' /etc/os-release)"
echo "INFO uname=$(uname -a)"
echo "INFO python=$(python3 --version 2>&1)"
echo "INFO git=$(git --version 2>&1)"
echo "INFO gcc=$(gcc --version 2>&1 | head -1)"
echo "INFO bash=$(bash --version 2>&1 | head -1)"
echo "INFO tracer=$(awk '/^TracerPid:/ {print $2}' /proc/self/status 2>/dev/null)"

"$HELPER" stat "$TREE" 30
"$HELPER" open "$TREE" 30
"$HELPER" launch 100 /bin/true
"$HELPER" launch 50 /bin/sh -c true
"$HELPER" launch 20 /usr/bin/git --version
"$HELPER" cpu_hash 30000000

timed() {
    name=$1
    shift
    t0=$(date +%s%N)
    if "$@" >/dev/null 2>&1; then
        t1=$(date +%s%N)
        echo "RESULT name=$name total_ns=$((t1 - t0)) ops=1"
    else
        echo "RESULT name=$name total_ns=0 ops=1 failures=1"
    fi
}

rm -f "$WORK/out.tar"
timed tar tar -cf "$WORK/out.tar" -C "$TREE" .
rm -f "$WORK/out.tar"
timed find find "$TREE" -type f
timed git_status env HOME="$WORK" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_OPTIONAL_LOCKS=0 git -C "$REPO" status --porcelain
timed python_walk env PYTHONDONTWRITEBYTECODE=1 python3 "$WORK/walk.py" "$TREE"
