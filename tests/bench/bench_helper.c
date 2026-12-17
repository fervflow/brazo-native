// SPDX-License-Identifier: GPL-3.0-only
// Gate 1 benchmark helper, compiled inside each guest (native Ubuntu and Brazo proot).
#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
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
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000000000ull + (uint64_t)ts.tv_nsec;
}

static void add_file(const char *path, char ***list, size_t *n, size_t *cap) {
    if (*n >= PATH_MAX / 8) return;
    if (*n == *cap) {
        size_t ncap = *cap ? *cap * 2 : 256;
        char **nl = (char **)realloc(*list, ncap * sizeof(char *));
        if (!nl) exit(3);
        *list = nl;
        *cap = ncap;
    }
    char *copy = strdup(path);
    if (!copy) exit(3);
    (*list)[(*n)++] = copy;
}

static void collect(const char *dir, char ***list, size_t *n, size_t *cap) {
    DIR *d = opendir(dir);
    if (!d) return;
    struct dirent *de;
    while ((de = readdir(d)) != NULL) {
        if (strcmp(de->d_name, ".") == 0 || strcmp(de->d_name, "..") == 0) continue;
        char path[PATH_MAX];
        int r = snprintf(path, sizeof(path), "%s/%s", dir, de->d_name);
        if (r < 0 || (size_t)r >= sizeof(path)) continue;
        struct stat st;
        if (stat(path, &st) != 0) continue;
        if (S_ISDIR(st.st_mode)) collect(path, list, n, cap);
        else if (S_ISREG(st.st_mode)) add_file(path, list, n, cap);
    }
    closedir(d);
}

static int cmp_str(const void *a, const void *b) {
    return strcmp(*(const char *const *)a, *(const char *const *)b);
}

static int do_stat_or_open(const char *mode, const char *dir, int passes) {
    char **files = NULL;
    size_t n = 0, cap = 0;
    collect(dir, &files, &n, &cap);
    if (n == 0) {
        fprintf(stderr, "no files under %s\n", dir);
        return 2;
    }
    qsort(files, n, sizeof(char *), cmp_str);
    const char *name = strcmp(mode, "stat") == 0 ? "stat" : "open_read_close";
    uint64_t t0 = now_ns();
    uint64_t checksum = 0;
    int failures = 0;
    for (int p = 0; p < passes; p++) {
        for (size_t i = 0; i < n; i++) {
            if (strcmp(mode, "stat") == 0) {
                struct stat st;
                if (stat(files[i], &st) != 0) failures++;
                else checksum += (uint64_t)st.st_size;
            } else {
                int fd = open(files[i], O_RDONLY | O_CLOEXEC);
                if (fd < 0) {
                    failures++;
                    continue;
                }
                char buf[64];
                ssize_t r = read(fd, buf, sizeof(buf));
                if (r <= 0) failures++;
                else checksum += (uint64_t)r;
                close(fd);
            }
        }
    }
    uint64_t t1 = now_ns();
    printf("RESULT name=%s total_ns=%llu ops=%llu failures=%d\n", name,
           (unsigned long long)(t1 - t0), (unsigned long long)n * (unsigned long long)passes, failures);
    for (size_t i = 0; i < n; i++) free(files[i]);
    free(files);
    return 0;
}

static int do_launch(int n, char **args) {
    if (n <= 0 || !args || !args[0]) return 2;
    uint64_t t0 = now_ns();
    int failures = 0;
    for (int i = 0; i < n; i++) {
        pid_t pid = fork();
        if (pid < 0) {
            failures++;
            continue;
        }
        if (pid == 0) {
            int nfd = open("/dev/null", O_WRONLY);
            if (nfd >= 0) {
                dup2(nfd, 1);
                dup2(nfd, 2);
                if (nfd > 2) close(nfd);
            }
            execve(args[0], args, environ);
            _exit(127);
        }
        int st = 0;
        if (waitpid(pid, &st, 0) != pid || !WIFEXITED(st) || WEXITSTATUS(st) != 0) failures++;
    }
    uint64_t t1 = now_ns();
    printf("RESULT name=launch_%s total_ns=%llu ops=%d failures=%d\n",
           strrchr(args[0], '/') ? strrchr(args[0], '/') + 1 : args[0],
           (unsigned long long)(t1 - t0), n, failures);
    return 0;
}

static int do_cpu_hash(long long iters) {
    uint64_t x = 88172645463325252ull;
    volatile uint64_t sink = 0;
    uint64_t acc = 0;
    uint64_t t0 = now_ns();
    for (long long i = 0; i < iters; i++) {
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        acc += x;
    }
    uint64_t t1 = now_ns();
    sink = acc;
    (void)sink;
    printf("RESULT name=cpu_hash total_ns=%llu ops=1\n", (unsigned long long)(t1 - t0));
    return 0;
}

int main(int argc, char **argv) {
    if (argc >= 2 && (strcmp(argv[1], "stat") == 0 || strcmp(argv[1], "open") == 0)) {
        const char *dir = argc >= 3 ? argv[2] : ".";
        int passes = argc >= 4 ? atoi(argv[3]) : 30;
        return do_stat_or_open(argv[1], dir, passes);
    }
    if (argc >= 4 && strcmp(argv[1], "launch") == 0) {
        return do_launch(atoi(argv[2]), &argv[3]);
    }
    if (argc >= 3 && strcmp(argv[1], "cpu_hash") == 0) {
        return do_cpu_hash(atoll(argv[2]));
    }
    fprintf(stderr, "usage: helper stat DIR PASSES | open DIR PASSES | launch N PATH [ARGS...] | cpu_hash ITERS\n");
    return 2;
}
