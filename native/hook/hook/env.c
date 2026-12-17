/* Derived from Cortex (https://github.com/ssfuisu/cortex, Apache-2.0).
 * Modified for Brazo Native; see third_party/cortex/README.md. */
// Part of libbrazo-hook.so, included by brazo-hook.c (one translation unit, so the
// parts share their static functions and are built with the same command as before).
//
// The environment of started programs: Android programs get it without the hook, rootfs
// programs with it.

#ifndef BRAZO_HOST_TEST

static char **clean_env_for_system(char *const envp[]) {
    int count = 0;
    while (envp && envp[count]) count++;
    char **new_env = calloc(count + 3, sizeof(char *));
    int dst = 0;
    int has_path = 0;
    for (int i = 0; i < count; i++) {
        char first = envp[i][0];
        if (!((first == 'L' && (strncmp(envp[i], "LD_PRELOAD=", 11) == 0 ||
                                strncmp(envp[i], "LD_LIBRARY_PATH=", 16) == 0)) ||
              (first == 'G' && strncmp(envp[i], "GLIBC_TUNABLES=", 15) == 0) ||
              (first == 'B' && (strncmp(envp[i], "BRAZO_EXEC_RUNNER=", 18) == 0 ||
                                strncmp(envp[i], "BRAZO_EXEC_BIN=", 15) == 0)))) {
            if (first == 'P' && strncmp(envp[i], "PATH=", 5) == 0) {
                has_path = 1;
                size_t plen = strlen(envp[i]);
                char *new_path = malloc(plen + 64);
                if (new_path) {
                    snprintf(new_path, plen + 64, "PATH=/system/bin:/system/xbin:/sbin:/vendor/bin:%s", envp[i] + 5);
                    new_env[dst++] = new_path;
                } else {
                    new_env[dst++] = envp[i];
                }
            } else {
                new_env[dst++] = envp[i];
            }
        }
    }
    if (!has_path) {
        new_env[dst++] = strdup("PATH=/system/bin:/system/xbin:/sbin:/vendor/bin");
    }
    new_env[dst] = NULL;
    return new_env;
}

static char **prepare_brazo_env(char *const envp[], const char *real_exe) {
    init_brazo_hook();
    int count = 0;
    int has_preload = 0;
    int has_ld_library_path = 0;
    int has_root = 0;
    int has_tunables = 0;
    int has_path = 0;
    int has_tmp = 0;
    int has_threads_max = 0;
    int has_xz_opt = 0;
    int has_xz_defaults = 0;
    int has_frontend = 0;
    int has_debconf_frontend = 0;
    int has_debconf_seen = 0;

    const char *chosen_real_exe = (real_exe && real_exe[0] != '\0') ? real_exe : (g_real_exe[0] != '\0' ? g_real_exe : NULL);

    // Every variable is looked at on every exec, so only the names that start with its first letter
    // are compared (this was 13 strncmp() calls for each of the 30 or so variables)
    int has_nt = 0;
    int has_exec_runner = 0;
    int has_locpath = 0;
    while (envp && envp[count]) {
        const char *e = envp[count];
        switch (e[0]) {
        case 'L':
            if (strncmp(e, "LD_PRELOAD=", 11) == 0) has_preload = 1;
            else if (strncmp(e, "LD_LIBRARY_PATH=", 16) == 0) has_ld_library_path = 1;
            else if (strncmp(e, "LOCPATH=", 8) == 0) has_locpath = 1;
            break;
        case 'B':
            if (strncmp(e, "BRAZO_ROOT=", 11) == 0) has_root = 1;
            else if (strncmp(e, "BRAZO_NT=", 9) == 0) has_nt = 1;
            else if (strncmp(e, "BRAZO_EXEC_RUNNER=", 18) == 0) has_exec_runner = 1;
            break;
        case 'G':
            if (strncmp(e, "GLIBC_TUNABLES=", 15) == 0) has_tunables = 1;
            break;
        case 'P':
            if (strncmp(e, "PATH=", 5) == 0) has_path = 1;
            break;
        case 'T':
            if (strncmp(e, "TMPDIR=", 7) == 0) has_tmp = 1;
            break;
        case 'X':
            if (strncmp(e, "XZ_OPT=", 7) == 0) has_xz_opt = 1;
            else if (strncmp(e, "XZ_DEFAULTS=", 12) == 0) has_xz_defaults = 1;
            break;
        case 'D':
            if (strncmp(e, "DPKG_DEB_THREADS_MAX=", 21) == 0) has_threads_max = 1;
            else if (strncmp(e, "DEBIAN_FRONTEND=", 16) == 0) has_frontend = 1;
            else if (strncmp(e, "DEBCONF_FRONTEND=", 17) == 0) has_debconf_frontend = 1;
            else if (strncmp(e, "DEBCONF_NONINTERACTIVE_SEEN=", 28) == 0) has_debconf_seen = 1;
            break;
        default:
            break;
        }
        count++;
    }

    char **new_env = calloc(count + 23, sizeof(char *));
    int dst = 0;
    // The ids the program runs with (ids.c): this process's, whatever the environment it passes
    // says, first in the block (the other end of a socket finds them there in /proc/PID/environ).
    // BRAZO_BECOME asks for root or the app's own user once and is not passed on.
    const char *become = NULL;
    for (int i = 0; i < count; i++) {
        if (envp[i][0] == 'B' && strncmp(envp[i], "BRAZO_BECOME=", 13) == 0) become = envp[i] + 13;
    }
    char *ids_env = ids_env_for_exec(real_exe, become);
    if (ids_env) new_env[dst++] = ids_env;
    for (int i = 0; i < count; i++) {
        // If we have an explicit real executable, drop the inherited entry to replace with the fresh target
        if (chosen_real_exe && envp[i][0] == 'B' && strncmp(envp[i], "BRAZO_REAL_EXE=", 15) == 0) {
            continue;
        }
        if (envp[i][0] == 'B' && (strncmp(envp[i], "BRAZO_IDS=", 10) == 0 || strncmp(envp[i], "BRAZO_BECOME=", 13) == 0)) {
            continue;
        }
        new_env[dst++] = envp[i];
    }

    // Exact-size strings: this runs before every exec, often in a freshly forked child where each
    // newly touched page is a copy-on-write fault.
    if (chosen_real_exe) {
        size_t len = strlen(chosen_real_exe);
        char *str = malloc(15 + len + 1);
        if (str) {
            memcpy(str, "BRAZO_REAL_EXE=", 15);
            memcpy(str + 15, chosen_real_exe, len + 1);
            new_env[dst++] = str;
        }
    }

    if (!has_preload && g_brazo_root[0] != '\0') {
        static const char hook_rel[] = "/usr/lib/libbrazo-hook.so";
        size_t size = 11 + g_brazo_root_len + sizeof(hook_rel);
        char *str = malloc(size);
        if (str) {
            size_t n = brazo_append(str, size, 0, "LD_PRELOAD=", 11);
            n = brazo_append(str, size, n, g_brazo_root, g_brazo_root_len);
            brazo_append(str, size, n, hook_rel, sizeof(hook_rel) - 1);
            new_env[dst++] = str;
        }
    }
    if (!has_ld_library_path && g_brazo_root[0] != '\0') {
        size_t size = 16 + 1;
        for (size_t i = 0; i < sizeof(k_rootfs_lib_dirs) / sizeof(k_rootfs_lib_dirs[0]); i++) {
            size += 1 + g_brazo_root_len + strlen(k_rootfs_lib_dirs[i]);
        }
        char *str = malloc(size);
        if (str) {
            size_t n = brazo_append(str, size, 0, "LD_LIBRARY_PATH=", 16);
            append_rootfs_lib_dirs(str, size, n, 0);
            new_env[dst++] = str;
        }
    }
    if (!has_root && g_brazo_root[0] != '\0') {
        char *str = malloc(PATH_MAX + 16);
        if (str) {
            snprintf(str, PATH_MAX + 16, "BRAZO_ROOT=%s", g_brazo_root);
            new_env[dst++] = str;
        }
    }
    if (!has_exec_runner && g_exec_runner[0] != '\0') {
        size_t rlen = strlen(g_exec_runner);
        char *str = malloc(18 + rlen + 1);
        if (str) {
            memcpy(str, "BRAZO_EXEC_RUNNER=", 18);
            memcpy(str + 18, g_exec_runner, rlen + 1);
            new_env[dst++] = str;
        }
    }
    if (!has_locpath && g_brazo_root[0] != '\0') {
        static const char loc_rel[] = "/usr/lib/locale";
        size_t size = 8 + g_brazo_root_len + sizeof(loc_rel);
        char *str = malloc(size);
        if (str) {
            size_t n = brazo_append(str, size, 0, "LOCPATH=", 8);
            n = brazo_append(str, size, n, g_brazo_root, g_brazo_root_len);
            brazo_append(str, size, n, loc_rel, sizeof(loc_rel) - 1);
            new_env[dst++] = str;
        }
    }
    // This process looked for the ARM translator's files and found none: the programs it starts
    // need not look again (it takes a look at /proc/self/fd in each of them, see privileged.c)
    if (!has_nt && g_no_translator) {
        new_env[dst++] = strdup("BRAZO_NT=0");
    }
    if (!has_tunables) {
        new_env[dst++] = strdup("GLIBC_TUNABLES=glibc.pthread.rseq=0");
    }
    if (!has_path) {
        new_env[dst++] = strdup("PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin");
    }
    if (!has_tmp && g_brazo_root[0] != '\0') {
        char *str = malloc(PATH_MAX + 16);
        if (str) {
            snprintf(str, PATH_MAX + 16, "TMPDIR=%s/tmp", g_brazo_root);
            new_env[dst++] = str;
        }
    }
    if (!has_threads_max) {
        new_env[dst++] = strdup("DPKG_DEB_THREADS_MAX=1");
    }
    if (!has_xz_opt) {
        new_env[dst++] = strdup("XZ_OPT=-T1");
    }
    if (!has_xz_defaults) {
        new_env[dst++] = strdup("XZ_DEFAULTS=-T1");
    }
    if (!has_frontend) {
        new_env[dst++] = strdup("DEBIAN_FRONTEND=noninteractive");
    }
    if (!has_debconf_frontend) {
        new_env[dst++] = strdup("DEBCONF_FRONTEND=noninteractive");
    }
    if (!has_debconf_seen) {
        new_env[dst++] = strdup("DEBCONF_NONINTERACTIVE_SEEN=true");
    }
    new_env[dst] = NULL;
    return new_env;
}

// Frees the block and the strings in it that are not the caller's. The caller's strings were copied
// in their own order (prepare_brazo_env, clean_env_for_system), so the search for each goes on from
// where the one before it was found and wraps around once: one pass over orig_env in the usual case
// instead of a whole pass for every variable (about 40 x 40 comparisons after each posix_spawn()).
static void free_modified_env(char **modified_env, char *const orig_env[]) {
    if (!modified_env) return;
    int orig_count = 0;
    while (orig_env && orig_env[orig_count] != NULL) orig_count++;
    int next = 0;
    for (int i = 0; modified_env[i] != NULL; i++) {
        int is_orig = 0;
        for (int k = 0; k < orig_count; k++) {
            int j = next + k;
            if (j >= orig_count) j -= orig_count;
            if (modified_env[i] == orig_env[j]) {
                is_orig = 1;
                next = j + 1;
                if (next >= orig_count) next = 0;
                break;
            }
        }
        if (!is_orig) {
            free(modified_env[i]);
        }
    }
    free(modified_env);
}

#endif /* !BRAZO_HOST_TEST */
