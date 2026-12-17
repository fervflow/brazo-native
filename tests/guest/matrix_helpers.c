// SPDX-License-Identifier: GPL-3.0-only
// Gate 1 correctness-matrix helper for syscall/path/process/IPC cases.
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <linux/openat2.h>
#include <signal.h>
#include <spawn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ipc.h>
#include <sys/mman.h>
#include <sys/shm.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/xattr.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <termios.h>
#include <unistd.h>

extern char **environ;

static int read_has(int fd, const char *needle) {
    char buf[4096];
    ssize_t n = pread(fd, buf, sizeof(buf) - 1, 0);
    if (n <= 0) return 0;
    buf[n] = '\0';
    return strstr(buf, needle) != NULL;
}

static int cmd_openat2(void) {
    struct open_how how;
    memset(&how, 0, sizeof(how));
    how.flags = O_RDONLY | O_CLOEXEC;
    long fd = syscall(SYS_openat2, AT_FDCWD, "/etc/os-release", &how, sizeof(how));
    if (fd < 0) {
        printf("openat2=error:%d:%s\n", errno, strerror(errno));
        return 1;
    }
    int ok1 = read_has((int)fd, "Ubuntu");
    close((int)fd);

    int dfd = open("/etc", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (dfd < 0) {
        printf("openat2=error-dir:%d:%s\n", errno, strerror(errno));
        return 1;
    }
    memset(&how, 0, sizeof(how));
    how.flags = O_RDONLY | O_CLOEXEC;
    how.resolve = RESOLVE_BENEATH;
    // /etc/passwd is a regular file (os-release is a symlink whose target leaves /etc, EXDEV under RESOLVE_BENEATH)
    long fd2 = syscall(SYS_openat2, dfd, "passwd", &how, sizeof(how));
    int ok2 = 0;
    if (fd2 >= 0) {
        ok2 = read_has((int)fd2, "root:");
        close((int)fd2);
    } else {
        printf("openat2-relative=error:%d:%s\n", errno, strerror(errno));
    }
    close(dfd);
    printf("openat2=%s abs=%d\n", (ok1 && ok2) ? "ok" : "fail", ok1);
    return (ok1 && ok2) ? 0 : 1;
}

static int cmd_opath(void) {
    int fd = open("/etc/os-release", O_PATH | O_CLOEXEC);
    if (fd < 0) {
        printf("opath=error:%d:%s\n", errno, strerror(errno));
        return 1;
    }
    struct stat st;
    if (fstat(fd, &st) != 0 || st.st_size <= 0) {
        printf("opath=error-fstat:%d:%s\n", errno, strerror(errno));
        close(fd);
        return 1;
    }
    close(fd);
    int dfd = open("/etc", O_PATH | O_DIRECTORY | O_CLOEXEC);
    if (dfd < 0) {
        printf("opath=error-dir:%d:%s\n", errno, strerror(errno));
        return 1;
    }
    int fd2 = openat(dfd, "os-release", O_RDONLY | O_CLOEXEC);
    int ok = fd2 >= 0 && read_has(fd2, "Ubuntu");
    if (fd2 >= 0) close(fd2);
    close(dfd);
    printf("opath=%s\n", ok ? "ok" : "fail");
    return ok ? 0 : 1;
}

static int cmd_posix_spawn(void) {
    pid_t pid = 0;
    char *argv[] = { "/bin/true", NULL };
    int rc = posix_spawn(&pid, "/bin/true", NULL, NULL, argv, environ);
    if (rc != 0) {
        printf("posix_spawn=error:%d:%s\n", rc, strerror(rc));
        return 1;
    }
    int st = 0;
    if (waitpid(pid, &st, 0) != pid || !WIFEXITED(st) || WEXITSTATUS(st) != 0) {
        printf("posix_spawn=fail-status\n");
        return 1;
    }
    printf("posix_spawn=ok\n");
    return 0;
}

static int cmd_execveat(void) {
    int ok1 = 0;
    pid_t pid = fork();
    if (pid == 0) {
        char *argv[] = { "echo", "execveat-child-ran", NULL };
        execveat(AT_FDCWD, "/bin/echo", argv, environ, 0);
        _exit(127);
    }
    int st = 0;
    if (pid > 0 && waitpid(pid, &st, 0) == pid && WIFEXITED(st) && WEXITSTATUS(st) == 0) ok1 = 1;
    printf("execveat-child-run=%s\n", ok1 ? "ok" : "fail");

    int ok2 = 0;
    pid = fork();
    if (pid == 0) {
        int fd = open("/bin/echo", O_RDONLY | O_CLOEXEC);
        if (fd < 0) _exit(125);
        char *argv[] = { "echo", "fexecve-child-ran", NULL };
        fexecve(fd, argv, environ);
        _exit(126);
    }
    st = 0;
    if (pid > 0 && waitpid(pid, &st, 0) == pid && WIFEXITED(st) && WEXITSTATUS(st) == 0) ok2 = 1;
    printf("fexecve-child-run=%s\n", ok2 ? "ok" : "fail");
    printf("execveat=%s\n", (ok1 && ok2) ? "ok" : "partial");
    return (ok1 && ok2) ? 0 : 1;
}

static int cmd_signals(void) {
    int ok_signal = 0;
    pid_t pid = fork();
    if (pid == 0) {
        raise(SIGUSR1);
        _exit(0);
    }
    int st = 0;
    if (pid > 0 && waitpid(pid, &st, 0) == pid && WIFSIGNALED(st) && WTERMSIG(st) == SIGUSR1) ok_signal = 1;

    int ok_handler = 0;
    pid = fork();
    if (pid == 0) {
        struct sigaction sa;
        memset(&sa, 0, sizeof(sa));
        sa.sa_handler = SIG_IGN;
        sigaction(SIGUSR2, &sa, NULL);
        raise(SIGUSR2);
        _exit(0);
    }
    st = 0;
    if (pid > 0 && waitpid(pid, &st, 0) == pid && WIFEXITED(st) && WEXITSTATUS(st) == 0) ok_handler = 1;
    printf("signal_delivery=%s child_exit_status=%s status=%d sig=%d\n",
           ok_signal ? "ok" : "fail", ok_handler ? "ok" : "fail", st, WIFSIGNALED(st) ? WTERMSIG(st) : -1);
    return (ok_signal && ok_handler) ? 0 : 1;
}

static int cmd_sysv_shm(void) {
    int id = shmget(IPC_PRIVATE, 4096, IPC_CREAT | 0600);
    if (id < 0) {
        printf("sysv_shm=error:%d:%s\n", errno, strerror(errno));
        return 1;
    }
    char *p = shmat(id, NULL, 0);
    if (p == (char *)-1) {
        printf("sysv_shm=error-shmat:%d:%s\n", errno, strerror(errno));
        shmctl(id, IPC_RMID, NULL);
        return 1;
    }
    strcpy(p, "brazo-sysv-ok");
    int ok = strcmp(p, "brazo-sysv-ok") == 0;
    shmdt(p);
    shmctl(id, IPC_RMID, NULL);
    printf("sysv_shm=%s\n", ok ? "ok" : "fail");
    return ok ? 0 : 1;
}

static int cmd_posix_shm(void) {
    char name[64];
    snprintf(name, sizeof(name), "/brazo-gate1-shm-%d", (int)getpid());
    shm_unlink(name);
    int fd = shm_open(name, O_CREAT | O_EXCL | O_RDWR, 0600);
    if (fd < 0) {
        printf("posix_shm=error:%d:%s\n", errno, strerror(errno));
        return 1;
    }
    int ok = ftruncate(fd, 4096) == 0;
    void *p = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (p == MAP_FAILED) {
        printf("posix_shm=error-mmap:%d:%s\n", errno, strerror(errno));
        close(fd);
        shm_unlink(name);
        return 1;
    }
    strcpy((char *)p, "brazo-posix-ok");
    ok = ok && strcmp((char *)p, "brazo-posix-ok") == 0;
    munmap(p, 4096);
    close(fd);
    shm_unlink(name);
    printf("posix_shm=%s\n", ok ? "ok" : "fail");
    return ok ? 0 : 1;
}

static int cmd_termios(void) {
    int master = posix_openpt(O_RDWR | O_NOCTTY);
    if (master < 0) {
        printf("termios=error-openpt:%d:%s\n", errno, strerror(errno));
        return 1;
    }
    char *slave_name = ptsname(master);
    if (!slave_name || grantpt(master) != 0 || unlockpt(master) != 0) {
        printf("termios=error-grant:%d:%s\n", errno, strerror(errno));
        close(master);
        return 1;
    }
    int slave = open(slave_name, O_RDWR | O_NOCTTY);
    if (slave < 0) {
        printf("termios=error-slave:%d:%s\n", errno, strerror(errno));
        close(master);
        return 1;
    }
    struct termios tio;
    int ok = tcgetattr(slave, &tio) == 0;
    if (ok) {
        tio.c_lflag &= ~(tcflag_t)ECHO;
        ok = tcsetattr(slave, TCSANOW, &tio) == 0;
    }
    struct termios tio2;
    ok = ok && tcgetattr(slave, &tio2) == 0 && (tio2.c_lflag & ECHO) == 0;
    close(slave);
    close(master);
    printf("termios=%s\n", ok ? "ok" : "fail");
    return ok ? 0 : 1;
}

static int cmd_memfd(void) {
    int fd = (int)syscall(SYS_memfd_create, "brazo-gate1-memfd", MFD_CLOEXEC | MFD_ALLOW_SEALING);
    if (fd < 0) {
        printf("memfd=error:%d:%s\n", errno, strerror(errno));
        return 1;
    }
    int ok = write(fd, "memfd-ok", 8) == 8 && lseek(fd, 0, SEEK_SET) == 0;
    char b[16] = {0};
    ok = ok && read(fd, b, 8) == 8 && memcmp(b, "memfd-ok", 8) == 0;
    int seal_rc = fcntl(fd, F_ADD_SEALS, F_SEAL_SEAL | F_SEAL_WRITE);
    int seal_errno = errno;
    char link[128] = {0};
    char path[64];
    snprintf(path, sizeof(path), "/proc/self/fd/%d", fd);
    ssize_t n = readlink(path, link, sizeof(link) - 1);
    if (n > 0) link[n] = '\0';
    close(fd);
    printf("memfd=%s seals_rc=%d errno=%d fdlink=%s\n",
           ok ? "ok" : "fail", seal_rc, seal_rc == 0 ? 0 : seal_errno,
           (n > 0 && strstr(link, "memfd:")) ? "ok" : "other");
    return ok ? 0 : 1;
}

static int cmd_xattrs(const char *path) {
    char names[4096];
    ssize_t n = listxattr(path, names, sizeof(names));
    if (n < 0) {
        printf("xattrs=error:%d:%s\n", errno, strerror(errno));
        return 1;
    }
    printf("xattrs:");
    for (ssize_t i = 0; i < n;) {
        const char *name = names + i;
        printf(" %s", name);
        i += (ssize_t)strlen(name) + 1;
    }
    printf("\n");
    return 0;
}

static int cmd_ids(void) {
    printf("ids=uid:%u euid:%u gid:%u egid:%u\n",
           (unsigned)getuid(), (unsigned)geteuid(), (unsigned)getgid(), (unsigned)getegid());
    return 0;
}

int main(int argc, char **argv) {
    if (argc < 2) {
        fprintf(stderr, "usage: matrix_helpers <openat2|opath|posix_spawn|execveat|signals|sysv_shm|posix_shm|termios|memfd|ids|xattrs> [arg]\n");
        return 2;
    }
    const char *cmd = argv[1];
    if (strcmp(cmd, "openat2") == 0) return cmd_openat2();
    if (strcmp(cmd, "opath") == 0) return cmd_opath();
    if (strcmp(cmd, "posix_spawn") == 0) return cmd_posix_spawn();
    if (strcmp(cmd, "execveat") == 0) return cmd_execveat();
    if (strcmp(cmd, "signals") == 0) return cmd_signals();
    if (strcmp(cmd, "sysv_shm") == 0) return cmd_sysv_shm();
    if (strcmp(cmd, "posix_shm") == 0) return cmd_posix_shm();
    if (strcmp(cmd, "termios") == 0) return cmd_termios();
    if (strcmp(cmd, "memfd") == 0) return cmd_memfd();
    if (strcmp(cmd, "ids") == 0) return cmd_ids();
    if (strcmp(cmd, "xattrs") == 0) return cmd_xattrs(argc > 2 ? argv[2] : "/etc/os-release");
    fprintf(stderr, "unknown command: %s\n", cmd);
    return 2;
}
