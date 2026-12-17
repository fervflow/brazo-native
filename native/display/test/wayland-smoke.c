/* SPDX-License-Identifier: GPL-3.0-only
 *
 * Minimal Wayland client used to smoke-test the Brazo Native host display
 * server before the full compositor is started. Prints globals, maps an
 * xdg_toplevel SHM surface, renders a test pattern for a few frames and
 * verifies configure/frame-callback/buffer-release progress.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/syscall.h>
#include <unistd.h>
#include <wayland-client.h>
#include <xdg-shell-client-protocol.h>

static struct wl_compositor *compositor;
static struct wl_shm *shm;
static struct xdg_wm_base *wm_base;
static struct wl_seat *seat;
static struct wl_output *output;
static int configured = 0;
static int width = 640, height = 360;
static int frame_done = 0;
static int buf_released = 0;

static void wm_ping(void *data, struct xdg_wm_base *b, uint32_t serial) {
    (void)data;
    xdg_wm_base_pong(b, serial);
}
static const struct xdg_wm_base_listener wm_listener = { .ping = wm_ping };

static void xdg_surface_configure(void *data, struct xdg_surface *s, uint32_t serial) {
    (void)data;
    xdg_surface_ack_configure(s, serial);
    configured = 1;
}
static const struct xdg_surface_listener xdg_surface_listener = {
    .configure = xdg_surface_configure,
};

static void toplevel_configure(void *data, struct xdg_toplevel *t, int32_t w, int32_t h,
                               struct wl_array *states) {
    (void)data; (void)t; (void)states;
    if (w > 0 && h > 0) {
        width = w;
        height = h;
    }
}
static void toplevel_close(void *data, struct xdg_toplevel *t) {
    (void)data; (void)t;
}
static void toplevel_bounds(void *data, struct xdg_toplevel *t, int32_t w, int32_t h) {
    (void)data; (void)t; (void)w; (void)h;
}
static void toplevel_caps(void *data, struct xdg_toplevel *t, struct wl_array *caps) {
    (void)data; (void)t; (void)caps;
}
static const struct xdg_toplevel_listener toplevel_listener = {
    .configure = toplevel_configure,
    .close = toplevel_close,
    .configure_bounds = toplevel_bounds,
    .wm_capabilities = toplevel_caps,
};

static void frame_cb(void *data, struct wl_callback *cb, uint32_t t) {
    (void)data; (void)t;
    frame_done++;
    wl_callback_destroy(cb);
}
static const struct wl_callback_listener frame_listener = { .done = frame_cb };

static void buffer_release(void *data, struct wl_buffer *b) {
    (void)b;
    int *released = data;
    if (released) (*released)++;
}
static const struct wl_buffer_listener buffer_listener = { .release = buffer_release };

static void reg_global(void *data, struct wl_registry *reg, uint32_t name,
                       const char *iface, uint32_t version) {
    (void)data;
    printf("GLOBAL %s version=%u name=%u\n", iface, version, name);
    fflush(stdout);
    if (strcmp(iface, wl_compositor_interface.name) == 0) {
        uint32_t v = version < 6 ? version : 6;
        compositor = wl_registry_bind(reg, name, &wl_compositor_interface, v);
    } else if (strcmp(iface, wl_shm_interface.name) == 0) {
        shm = wl_registry_bind(reg, name, &wl_shm_interface, 1);
    } else if (strcmp(iface, xdg_wm_base_interface.name) == 0) {
        uint32_t v = version < 6 ? version : 6;
        wm_base = wl_registry_bind(reg, name, &xdg_wm_base_interface, v);
        xdg_wm_base_add_listener(wm_base, &wm_listener, NULL);
    } else if (strcmp(iface, wl_seat_interface.name) == 0) {
        uint32_t v = version < 9 ? version : 9;
        seat = wl_registry_bind(reg, name, &wl_seat_interface, v);
    } else if (strcmp(iface, wl_output_interface.name) == 0) {
        uint32_t v = version < 4 ? version : 4;
        output = wl_registry_bind(reg, name, &wl_output_interface, v);
    }
}
static void reg_remove(void *data, struct wl_registry *reg, uint32_t name) {
    (void)data; (void)reg; (void)name;
}
static const struct wl_registry_listener registry_listener = {
    .global = reg_global,
    .global_remove = reg_remove,
};

static int create_shm_fd(size_t size) {
    int fd = (int)syscall(SYS_memfd_create, "wayland-smoke", 0x0001U);
    if (fd < 0) {
        perror("memfd_create");
        return -1;
    }
    if (ftruncate(fd, (off_t)size) != 0) {
        perror("ftruncate");
        close(fd);
        return -1;
    }
    return fd;
}

int main(int argc, char **argv) {
    int frames = argc > 1 ? atoi(argv[1]) : 3;
    if (frames < 1) frames = 1;
    struct wl_display *dpy = wl_display_connect(NULL);
    if (!dpy) {
        fprintf(stderr, "wl_display_connect failed: %s (XDG_RUNTIME_DIR=%s WAYLAND_DISPLAY=%s)\n",
                strerror(errno), getenv("XDG_RUNTIME_DIR"), getenv("WAYLAND_DISPLAY"));
        return 2;
    }
    struct wl_registry *reg = wl_display_get_registry(dpy);
    wl_registry_add_listener(reg, &registry_listener, NULL);
    wl_display_roundtrip(dpy);
    if (!compositor || !shm || !wm_base) {
        fprintf(stderr, "missing required globals: compositor=%p shm=%p xdg_wm_base=%p\n",
                (void *)compositor, (void *)shm, (void *)wm_base);
        return 3;
    }
    struct wl_surface *surface = wl_compositor_create_surface(compositor);
    struct xdg_surface *xdg = xdg_wm_base_get_xdg_surface(wm_base, surface);
    xdg_surface_add_listener(xdg, &xdg_surface_listener, NULL);
    struct xdg_toplevel *tl = xdg_surface_get_toplevel(xdg);
    xdg_toplevel_add_listener(tl, &toplevel_listener, NULL);
    xdg_toplevel_set_title(tl, "wayland-smoke");
    xdg_toplevel_set_app_id(tl, "dev.fervflow.brazonato.smoke");
    wl_surface_commit(surface);
    while (!configured && wl_display_dispatch(dpy) != -1) {}
    if (!configured) {
        fprintf(stderr, "no configure received\n");
        return 4;
    }
    printf("CONFIGURED %dx%d\n", width, height);
    fflush(stdout);

    int stride = width * 4;
    size_t size = (size_t)stride * (size_t)height;
    int fd = create_shm_fd(size);
    if (fd < 0) return 5;
    uint32_t *pixels = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (pixels == MAP_FAILED) {
        perror("mmap");
        return 5;
    }
    for (int y = 0; y < height; y++) {
        for (int x = 0; x < width; x++) {
            uint32_t r = (uint32_t)(x * 255 / (width > 1 ? width - 1 : 1));
            uint32_t g = (uint32_t)(y * 255 / (height > 1 ? height - 1 : 1));
            uint32_t b = ((x / 32 + y / 32) & 1) ? 0xC0u : 0x20u;
            pixels[y * width + x] = 0xFF000000u | (r << 16) | (g << 8) | b;
        }
    }
    struct wl_shm_pool *pool = wl_shm_create_pool(shm, fd, (int32_t)size);
    struct wl_buffer *buffer = wl_shm_pool_create_buffer(pool, 0, width, height, stride,
                                                         WL_SHM_FORMAT_XRGB8888);
    wl_buffer_add_listener(buffer, &buffer_listener, &buf_released);
    wl_shm_pool_destroy(pool);
    munmap(pixels, size);
    close(fd);

    for (int i = 0; i < frames; i++) {
        struct wl_callback *frame = wl_surface_frame(surface);
        wl_callback_add_listener(frame, &frame_listener, NULL);
        wl_surface_attach(surface, buffer, 0, 0);
        wl_surface_damage_buffer(surface, 0, 0, width, height);
        wl_surface_commit(surface);
        wl_display_flush(dpy);
        while (frame_done <= i) {
            if (wl_display_dispatch(dpy) == -1) {
                fprintf(stderr, "dispatch failed: %s\n", strerror(errno));
                break;
            }
        }
    }
    printf("FRAMES done=%d released=%d\n", frame_done, buf_released);
    fflush(stdout);
    int rc = (frame_done >= frames && buf_released >= 1) ? 0 : 6;
    wl_buffer_destroy(buffer);
    xdg_toplevel_destroy(tl);
    xdg_surface_destroy(xdg);
    wl_surface_destroy(surface);
    wl_display_disconnect(dpy);
    printf("SMOKE_%s\n", rc == 0 ? "OK" : "FAIL");
    return rc;
}
