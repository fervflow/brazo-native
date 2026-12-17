// SPDX-License-Identifier: GPL-3.0-only
// Small static C test program for Gate 1 (raw syscalls, no libc hook).
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

static void first_line(const char *path, char *out, size_t outsz) {
    out[0] = '\0';
    int fd = open(path, O_RDONLY);
    if (fd < 0) {
        snprintf(out, outsz, "open-error:%s", strerror(errno));
        return;
    }
    char buf[512];
    ssize_t n = read(fd, buf, sizeof(buf) - 1);
    close(fd);
    if (n <= 0) {
        snprintf(out, outsz, "read-error:%s", strerror(errno));
        return;
    }
    buf[n] = '\0';
    char *nl = strchr(buf, '\n');
    if (nl) *nl = '\0';
    snprintf(out, outsz, "%s", buf);
}

int main(void) {
    char line[512];
    char exe[512] = {0};

    printf("static-c: uid=%u euid=%u gid=%u egid=%u\n",
           (unsigned)getuid(), (unsigned)geteuid(), (unsigned)getgid(), (unsigned)getegid());

    first_line("/etc/os-release", line, sizeof(line));
    printf("static-c: os-release=%s\n", line);

    struct stat st;
    if (stat("/usr/bin/bash", &st) == 0 && S_ISREG(st.st_mode)) {
        printf("static-c: bash=present size=%lld\n", (long long)st.st_size);
    } else {
        printf("static-c: bash=missing errno=%d\n", errno);
    }

    ssize_t n = readlink("/proc/self/exe", exe, sizeof(exe) - 1);
    if (n > 0) {
        exe[n] = '\0';
        printf("static-c: exe=%s\n", exe);
    } else {
        printf("static-c: exe-error errno=%d\n", errno);
    }

    pid_t pid = fork();
    if (pid == 0) {
        char *argv[] = {"/bin/true", NULL};
        char *envp[] = {"PATH=/usr/bin:/bin", NULL};
        execve("/bin/true", argv, envp);
        _exit(127);
    }
    int status = 0;
    if (pid > 0 && waitpid(pid, &status, 0) == pid && WIFEXITED(status) && WEXITSTATUS(status) == 0) {
        printf("static-c: exec-bin-true=ok\n");
    } else {
        printf("static-c: exec-bin-true=fail\n");
    }

    printf("static-c: done\n");
    return 0;
}
