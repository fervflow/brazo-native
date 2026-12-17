/* SPDX-License-Identifier: GPL-3.0-only
 *
 * Brazo Native host Wayland server (Gate 2).
 *
 * A minimal libwayland-server implementation that advertises the interfaces
 * the Android-patched Aquamarine 0.16.0 nested backend binds:
 *   wl_compositor v6, wl_shm v1, wl_seat v9, xdg_wm_base v6 (+ wl_output v4
 *   for completeness). Frames are copied from client wl_shm buffers into the
 *   Android SurfaceView through ANativeWindow (CPU SHM baseline).
 *
 * Input: Android hardware keys and the extra-keys overlay are injected as
 * wl_keyboard events; touch is translated into absolute pointer motion,
 * buttons and scroll axes (documented single-pointer emulation) so existing
 * Wayland/XWayland clients work without a tablet-specific toolkit.
 */
#define _GNU_SOURCE
#include <jni.h>
#include <android/log.h>
#include <android/native_window.h>
#include <android/native_window_jni.h>

#include <wayland-server.h>
#include <wayland-server-protocol.h>
#include <xdg-shell-server-protocol.h>

#include <errno.h>
#include <fcntl.h>
#include <linux/input-event-codes.h>
#include <linux/memfd.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/eventfd.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>

#include "brazo_keymap.h"

#define LOG_TAG "BrazoDisplay"
#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, LOG_TAG, __VA_ARGS__)
#define LOGW(...) __android_log_print(ANDROID_LOG_WARN, LOG_TAG, __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, __VA_ARGS__)

#define MAX_TOUCH_POINTS 10
#define MAX_KEY_CODE 1024
#define TOUCH_SLOP_PX 24.0
#define LONG_PRESS_MS 500

#ifndef MFD_CLOEXEC
#define MFD_CLOEXEC 0x0001U
#endif

#ifndef ANATIVE_WINDOW_FORMAT_RGBA_8888
#define ANATIVE_WINDOW_FORMAT_RGBA_8888 1
#endif

struct brazo_display;
struct brazo_surface;
struct brazo_buffer;
struct brazo_shm_pool;
struct brazo_xdg_surface;
struct brazo_toplevel;

struct brazo_buffer {
    struct wl_resource *res;
    struct brazo_shm_pool *pool;
    int32_t offset;
    int32_t width;
    int32_t height;
    int32_t stride;
    uint32_t format;
    int refs;
    bool released;
};

struct brazo_shm_pool {
    struct wl_resource *res;
    int fd;
    int32_t size;
    void *data;
    int refs;
};

struct brazo_frame_cb {
    struct wl_resource *res;
    struct brazo_surface *surface;
    struct wl_list link;
};

struct brazo_surface {
    struct wl_resource *res;
    struct brazo_display *state;
    struct brazo_buffer *pending_buffer;
    bool pending_attached;
    struct brazo_buffer *current_buffer;
    struct wl_list frame_pending;    /* wl_callback requested since last commit */
    struct wl_list frame_committed;  /* callbacks to fire on next present */
    struct brazo_xdg_surface *xdg;
    struct wl_list link;
};

struct brazo_xdg_surface {
    struct wl_resource *res;
    struct brazo_display *state;
    struct brazo_surface *surface;
    struct wl_resource *toplevel;
    struct wl_resource *popup;
    bool initial_configure_sent;
    uint32_t last_configure_serial;
};

struct brazo_toplevel {
    struct wl_resource *res;
    struct brazo_xdg_surface *xdg;
};

struct brazo_positioner {
    struct wl_resource *res;
};

struct brazo_popup {
    struct wl_resource *res;
    struct brazo_xdg_surface *xdg;
};

struct brazo_display;

struct brazo_pointer {
    struct wl_resource *res;
    struct wl_list link;
    struct brazo_display *state;
};

struct brazo_keyboard {
    struct wl_resource *res;
    struct wl_list link;
};

struct brazo_touchdev {
    struct wl_resource *res;
    struct wl_list link;
};

struct brazo_output {
    struct wl_resource *res;
    struct wl_list link;
};

struct touch_point {
    bool active;
    int32_t id;
    double x;
    double y;
};

enum touch_mode {
    TOUCH_NONE = 0,
    TOUCH_UNDECIDED,
    TOUCH_SCROLL_SINGLE,
    TOUCH_SCROLL_MULTI,
    TOUCH_DRAG,
};

struct brazo_touch {
    struct touch_point points[MAX_TOUCH_POINTS];
    int count;
    int mode;
    int64_t start_ms;
    double start_x;
    double start_y;
    double last_cx;
    double last_cy;
    bool button_down;
    bool axis_active;
    bool axis_vertical_used;
    bool axis_horizontal_used;
};

enum inject_type {
    INJ_RESIZE,
    INJ_KEY,
    INJ_TOUCH_DOWN,
    INJ_TOUCH_MOVE,
    INJ_TOUCH_UP,
    INJ_TOUCH_CANCEL,
    INJ_REPAINT,
    INJ_STOP,
};

struct inject_event {
    enum inject_type type;
    int32_t a;
    int32_t b;
    double x;
    double y;
    int64_t time_ms;
    struct inject_event *next;
};

struct brazo_display {
    struct wl_display *display;
    struct wl_event_loop *loop;
    struct wl_event_source *timer;
    struct wl_event_source *inject_source;

    pthread_t thread;
    pthread_mutex_t init_mutex;
    pthread_cond_t init_cond;
    bool init_done;
    bool init_ok;

    char socket_path[256];
    int inject_efd;
    pthread_mutex_t inject_mutex;
    struct inject_event *inject_head;
    struct inject_event *inject_tail;

    pthread_mutex_t window_mutex;
    ANativeWindow *window;
    int win_width;
    int win_height;

    int width;
    int height;
    int refresh_hz;
    int64_t next_frame_ms;
    bool timer_armed;
    bool dirty;
    uint64_t frames_presented;
    uint32_t *last_frame;
    int last_frame_w;
    int last_frame_h;
    int last_frame_stride;

    struct wl_list surfaces;
    struct wl_list outputs;
    struct wl_list pointers;
    struct wl_list keyboards;
    struct wl_list touches;

    struct brazo_surface *main_surface;
    struct brazo_surface *pointer_focus;
    struct brazo_surface *cursor_surface;
    double pointer_x;
    double pointer_y;
    bool pointer_entered;

    bool keys_down[MAX_KEY_CODE];
    uint32_t mods_depressed;
    uint32_t mods_locked;
    uint32_t next_serial_fallback;

    struct brazo_touch touch;
};

static struct brazo_display *g_state;

/* ------------------------------------------------------------------------- */
/* Small helpers                                                             */
/* ------------------------------------------------------------------------- */

static int64_t now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (int64_t)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

static void set_nonblock_cloexec(int fd) {
    int flags = fcntl(fd, F_GETFL, 0);
    if (flags >= 0) fcntl(fd, F_SETFL, flags | O_NONBLOCK);
    fcntl(fd, F_SETFD, FD_CLOEXEC);
}

static void buffer_ref(struct brazo_buffer *b) {
    if (b) b->refs++;
}

static void pool_unref(struct brazo_shm_pool *p) {
    if (!p) return;
    if (--p->refs > 0) return;
    if (p->data && p->data != MAP_FAILED) munmap(p->data, p->size);
    if (p->fd >= 0) close(p->fd);
    free(p);
}

static void buffer_unref(struct brazo_buffer *b) {
    if (!b) return;
    if (--b->refs > 0) return;
    pool_unref(b->pool);
    free(b);
}

static void send_configure(struct brazo_display *st, struct brazo_surface *s) {
    if (!st || !s || !s->xdg || !s->xdg->toplevel) return;
    int w = st->width > 0 ? st->width : 1280;
    int h = st->height > 0 ? st->height : 720;
    struct wl_array states;
    wl_array_init(&states);
    uint32_t tv = (uint32_t)wl_resource_get_version(s->xdg->toplevel);
    if (tv >= 4) xdg_toplevel_send_configure_bounds(s->xdg->toplevel, w, h);
    xdg_toplevel_send_configure(s->xdg->toplevel, w, h, &states);
    wl_array_release(&states);
    uint32_t serial = wl_display_next_serial(st->display);
    s->xdg->last_configure_serial = serial;
    s->xdg->initial_configure_sent = true;
    xdg_surface_send_configure(s->xdg->res, serial);
}

static void output_send_state(struct brazo_display *st, struct brazo_output *o) {
    if (!st || !o || !o->res) return;
    uint32_t v = (uint32_t)wl_resource_get_version(o->res);
    int w = st->width > 0 ? st->width : 1280;
    int h = st->height > 0 ? st->height : 720;
    int refresh = (st->refresh_hz > 0 ? st->refresh_hz : 60) * 1000;
    if (v < 2) {
        wl_output_send_geometry(o->res, 0, 0, 0, 0, WL_OUTPUT_SUBPIXEL_UNKNOWN,
                                "Brazo", "Native", WL_OUTPUT_TRANSFORM_NORMAL);
        wl_output_send_mode(o->res,
                            WL_OUTPUT_MODE_CURRENT | WL_OUTPUT_MODE_PREFERRED,
                            w, h, refresh);
    } else {
        wl_output_send_geometry(o->res, 0, 0, 0, 0, WL_OUTPUT_SUBPIXEL_UNKNOWN,
                                "Brazo", "Native", WL_OUTPUT_TRANSFORM_NORMAL);
        wl_output_send_mode(o->res,
                            WL_OUTPUT_MODE_CURRENT | WL_OUTPUT_MODE_PREFERRED,
                            w, h, refresh);
        wl_output_send_scale(o->res, 1);
        if (v >= 4) {
            wl_output_send_name(o->res, "BRAZO-1");
            wl_output_send_description(o->res, "Brazo Native display");
        }
        wl_output_send_done(o->res);
    }
}

static void notify_outputs_changed(struct brazo_display *st) {
    struct brazo_output *o;
    wl_list_for_each(o, &st->outputs, link) {
        output_send_state(st, o);
    }
}

/* ------------------------------------------------------------------------- */
/* Keyboard                                                                  */
/* ------------------------------------------------------------------------- */

static void send_keymap_to_keyboard(struct brazo_keyboard *kb) {
    int fd = (int)syscall(SYS_memfd_create, "brazo-keymap", MFD_CLOEXEC);
    if (fd < 0) {
        LOGE("memfd_create failed: %s", strerror(errno));
        return;
    }
    const unsigned char *data = brazo_keymap_us;
    size_t size = sizeof(brazo_keymap_us);
    size_t off = 0;
    while (off < size) {
        ssize_t n = write(fd, data + off, size - off);
        if (n < 0) {
            if (errno == EINTR) continue;
            LOGE("write keymap failed: %s", strerror(errno));
            close(fd);
            return;
        }
        off += (size_t)n;
    }
    lseek(fd, 0, SEEK_SET);
    wl_keyboard_send_keymap(kb->res, WL_KEYBOARD_KEYMAP_FORMAT_XKB_V1, fd,
                            (uint32_t)size);
    close(fd);
}

static void compute_mods(struct brazo_display *st) {
    uint32_t depressed = 0;
    if (st->keys_down[KEY_LEFTSHIFT] || st->keys_down[KEY_RIGHTSHIFT])
        depressed |= 1u << 0; /* Shift */
    if (st->keys_down[KEY_LEFTCTRL] || st->keys_down[KEY_RIGHTCTRL])
        depressed |= 1u << 2; /* Control */
    if (st->keys_down[KEY_LEFTALT] || st->keys_down[KEY_RIGHTALT])
        depressed |= 1u << 3; /* Mod1 */
    if (st->keys_down[KEY_LEFTMETA] || st->keys_down[KEY_RIGHTMETA])
        depressed |= 1u << 6; /* Mod4 */
    st->mods_depressed = depressed;
}

static void keyboard_send_modifiers(struct brazo_display *st) {
    uint32_t serial = wl_display_next_serial(st->display);
    struct brazo_keyboard *kb;
    wl_list_for_each(kb, &st->keyboards, link) {
        wl_keyboard_send_modifiers(kb->res, serial, st->mods_depressed, 0,
                                   st->mods_locked, 0);
    }
}

static void keyboard_send_enter(struct brazo_display *st,
                                struct brazo_surface *surface) {
    if (!surface || !surface->res) return;
    struct wl_array keys;
    wl_array_init(&keys);
    for (int i = 0; i < MAX_KEY_CODE; i++) {
        if (st->keys_down[i]) {
            uint32_t *k = wl_array_add(&keys, sizeof(uint32_t));
            if (k) *k = (uint32_t)i;
        }
    }
    struct brazo_keyboard *kb;
    wl_list_for_each(kb, &st->keyboards, link) {
        uint32_t serial = wl_display_next_serial(st->display);
        wl_keyboard_send_enter(kb->res, serial, surface->res, &keys);
        wl_keyboard_send_modifiers(kb->res, wl_display_next_serial(st->display),
                                   st->mods_depressed, 0, st->mods_locked, 0);
    }
    wl_array_release(&keys);
}

static void keyboard_send_leave(struct brazo_display *st,
                                struct brazo_surface *surface) {
    if (!surface || !surface->res) return;
    struct brazo_keyboard *kb;
    wl_list_for_each(kb, &st->keyboards, link) {
        wl_keyboard_send_leave(kb->res, wl_display_next_serial(st->display),
                               surface->res);
    }
}

static void inject_key(struct brazo_display *st, uint32_t code, bool pressed,
                       uint32_t time_ms) {
    if (code >= MAX_KEY_CODE) return;
    bool was_down = st->keys_down[code];
    uint32_t old_dep = st->mods_depressed;
    uint32_t old_lock = st->mods_locked;
    if (pressed) {
        if (!was_down) {
            st->keys_down[code] = true;
            if (code == KEY_CAPSLOCK) st->mods_locked ^= 1u << 1;
        }
    } else {
        if (was_down) st->keys_down[code] = false;
    }
    compute_mods(st);
    if (st->mods_depressed != old_dep || st->mods_locked != old_lock)
        keyboard_send_modifiers(st);
    uint32_t serial = wl_display_next_serial(st->display);
    struct brazo_keyboard *kb;
    wl_list_for_each(kb, &st->keyboards, link) {
        wl_keyboard_send_key(kb->res, serial, time_ms, code,
                             pressed ? WL_KEYBOARD_KEY_STATE_PRESSED
                                     : WL_KEYBOARD_KEY_STATE_RELEASED);
    }
}

/* ------------------------------------------------------------------------- */
/* Pointer and touch emulation                                               */
/* ------------------------------------------------------------------------- */

static void pointer_send_motion(struct brazo_display *st, double x, double y,
                                uint32_t time_ms) {
    st->pointer_x = x;
    st->pointer_y = y;
    struct brazo_pointer *p;
    wl_list_for_each(p, &st->pointers, link) {
        wl_pointer_send_motion(p->res, time_ms, wl_fixed_from_double(x),
                               wl_fixed_from_double(y));
        if (wl_resource_get_version(p->res) >= 5)
            wl_pointer_send_frame(p->res);
    }
}

static void pointer_send_button(struct brazo_display *st, uint32_t button,
                                bool pressed, uint32_t time_ms) {
    struct brazo_pointer *p;
    wl_list_for_each(p, &st->pointers, link) {
        uint32_t serial = wl_display_next_serial(st->display);
        wl_pointer_send_button(p->res, serial, time_ms, button,
                               pressed ? WL_POINTER_BUTTON_STATE_PRESSED
                                       : WL_POINTER_BUTTON_STATE_RELEASED);
        if (wl_resource_get_version(p->res) >= 5)
            wl_pointer_send_frame(p->res);
    }
}

static void pointer_send_axis_source(struct brazo_display *st) {
    struct brazo_pointer *p;
    wl_list_for_each(p, &st->pointers, link) {
        if (wl_resource_get_version(p->res) >= 5) {
            wl_pointer_send_axis_source(p->res, WL_POINTER_AXIS_SOURCE_FINGER);
            wl_pointer_send_frame(p->res);
        }
    }
}

static void pointer_send_axis(struct brazo_display *st, double dx, double dy,
                              uint32_t time_ms) {
    if (dx == 0.0 && dy == 0.0) return;
    struct brazo_pointer *p;
    wl_list_for_each(p, &st->pointers, link) {
        /* Finger drag right/down should scroll content right/down: Wayland
         * positive axis scrolls toward larger content coordinates. */
        if (dy != 0.0) {
            wl_pointer_send_axis(p->res, time_ms, WL_POINTER_AXIS_VERTICAL_SCROLL,
                                 wl_fixed_from_double(-dy));
        }
        if (dx != 0.0) {
            wl_pointer_send_axis(p->res, time_ms,
                                 WL_POINTER_AXIS_HORIZONTAL_SCROLL,
                                 wl_fixed_from_double(-dx));
        }
        if (wl_resource_get_version(p->res) >= 5)
            wl_pointer_send_frame(p->res);
    }
}

static void pointer_send_axis_stop(struct brazo_display *st, uint32_t time_ms) {
    struct brazo_pointer *p;
    wl_list_for_each(p, &st->pointers, link) {
        if (wl_resource_get_version(p->res) >= 5) {
            if (st->touch.axis_vertical_used)
                wl_pointer_send_axis_stop(p->res, time_ms,
                                          WL_POINTER_AXIS_VERTICAL_SCROLL);
            if (st->touch.axis_horizontal_used)
                wl_pointer_send_axis_stop(p->res, time_ms,
                                          WL_POINTER_AXIS_HORIZONTAL_SCROLL);
            wl_pointer_send_frame(p->res);
        }
    }
}

static void pointer_send_enter(struct brazo_display *st,
                               struct brazo_surface *surface) {
    if (!surface || !surface->res) return;
    if (st->pointer_x <= 0.0 && st->pointer_y <= 0.0) {
        st->pointer_x = (st->width > 0 ? st->width : 1280) / 2.0;
        st->pointer_y = (st->height > 0 ? st->height : 720) / 2.0;
    }
    struct brazo_pointer *p;
    wl_list_for_each(p, &st->pointers, link) {
        uint32_t serial = wl_display_next_serial(st->display);
        wl_pointer_send_enter(p->res, serial, surface->res,
                              wl_fixed_from_double(st->pointer_x),
                              wl_fixed_from_double(st->pointer_y));
        if (wl_resource_get_version(p->res) >= 5)
            wl_pointer_send_frame(p->res);
    }
    st->pointer_focus = surface;
    st->pointer_entered = true;
}

static void pointer_send_leave(struct brazo_display *st,
                               struct brazo_surface *surface) {
    if (!surface || !surface->res) return;
    struct brazo_pointer *p;
    wl_list_for_each(p, &st->pointers, link) {
        uint32_t serial = wl_display_next_serial(st->display);
        wl_pointer_send_leave(p->res, serial, surface->res);
        if (wl_resource_get_version(p->res) >= 5)
            wl_pointer_send_frame(p->res);
    }
    if (st->pointer_focus == surface) st->pointer_focus = NULL;
}

static struct touch_point *touch_find(struct brazo_touch *tg, int32_t id) {
    for (int i = 0; i < MAX_TOUCH_POINTS; i++) {
        if (tg->points[i].active && tg->points[i].id == id)
            return &tg->points[i];
    }
    return NULL;
}

static int touch_active_count(struct brazo_touch *tg) {
    int n = 0;
    for (int i = 0; i < MAX_TOUCH_POINTS; i++)
        if (tg->points[i].active) n++;
    return n;
}

static void touch_centroid(struct brazo_touch *tg, double *cx, double *cy) {
    double sx = 0.0, sy = 0.0;
    int n = 0;
    for (int i = 0; i < MAX_TOUCH_POINTS; i++) {
        if (tg->points[i].active) {
            sx += tg->points[i].x;
            sy += tg->points[i].y;
            n++;
        }
    }
    if (n == 0) {
        *cx = 0.0;
        *cy = 0.0;
        return;
    }
    *cx = sx / n;
    *cy = sy / n;
}

static void touch_begin_scroll(struct brazo_display *st, double cx, double cy) {
    st->touch.axis_active = true;
    st->touch.axis_vertical_used = false;
    st->touch.axis_horizontal_used = false;
    st->touch.last_cx = cx;
    st->touch.last_cy = cy;
    pointer_send_axis_source(st);
}

static void touch_scroll_to(struct brazo_display *st, double cx, double cy,
                            uint32_t time_ms) {
    double dx = cx - st->touch.last_cx;
    double dy = cy - st->touch.last_cy;
    st->touch.last_cx = cx;
    st->touch.last_cy = cy;
    if (dy != 0.0) st->touch.axis_vertical_used = true;
    if (dx != 0.0) st->touch.axis_horizontal_used = true;
    pointer_send_axis(st, dx, dy, time_ms);
}

static void touch_down(struct brazo_display *st, int32_t id, double x, double y,
                       int64_t time_ms) {
    struct brazo_touch *tg = &st->touch;
    if (touch_find(tg, id)) return;
    struct touch_point *slot = NULL;
    for (int i = 0; i < MAX_TOUCH_POINTS; i++) {
        if (!tg->points[i].active) {
            slot = &tg->points[i];
            break;
        }
    }
    if (!slot) return;
    slot->active = true;
    slot->id = id;
    slot->x = x;
    slot->y = y;
    tg->count = touch_active_count(tg);
    if (tg->count == 1) {
        tg->mode = TOUCH_UNDECIDED;
        tg->start_ms = time_ms;
        tg->start_x = x;
        tg->start_y = y;
        tg->last_cx = x;
        tg->last_cy = y;
        tg->button_down = false;
        tg->axis_active = false;
    } else if (tg->count == 2) {
        if (tg->mode == TOUCH_UNDECIDED || tg->mode == TOUCH_SCROLL_SINGLE) {
            double cx, cy;
            touch_centroid(tg, &cx, &cy);
            tg->mode = TOUCH_SCROLL_MULTI;
            touch_begin_scroll(st, cx, cy);
        }
    }
}

static void touch_move(struct brazo_display *st, int32_t id, double x, double y,
                       int64_t time_ms) {
    struct brazo_touch *tg = &st->touch;
    struct touch_point *pt = touch_find(tg, id);
    if (!pt) return;
    pt->x = x;
    pt->y = y;
    uint32_t t = (uint32_t)time_ms;
    if (tg->mode == TOUCH_UNDECIDED) {
        double dx = x - tg->start_x;
        double dy = y - tg->start_y;
        if (dx * dx + dy * dy > TOUCH_SLOP_PX * TOUCH_SLOP_PX) {
            if (time_ms - tg->start_ms >= LONG_PRESS_MS) {
                /* Long-press then drag: left-button drag from the press point. */
                tg->mode = TOUCH_DRAG;
                pointer_send_motion(st, tg->start_x, tg->start_y, t);
                pointer_send_button(st, BTN_LEFT, true, t);
                tg->button_down = true;
                pointer_send_motion(st, x, y, t);
            } else {
                tg->mode = TOUCH_SCROLL_SINGLE;
                touch_begin_scroll(st, x, y);
            }
        }
    } else if (tg->mode == TOUCH_SCROLL_SINGLE) {
        touch_scroll_to(st, x, y, t);
    } else if (tg->mode == TOUCH_DRAG) {
        pointer_send_motion(st, x, y, t);
    } else if (tg->mode == TOUCH_SCROLL_MULTI) {
        if (touch_active_count(tg) >= 2) {
            double cx, cy;
            touch_centroid(tg, &cx, &cy);
            touch_scroll_to(st, cx, cy, t);
        }
    }
}

static void touch_up(struct brazo_display *st, int32_t id, double x, double y,
                     int64_t time_ms) {
    struct brazo_touch *tg = &st->touch;
    struct touch_point *pt = touch_find(tg, id);
    if (!pt) return;
    pt->x = x;
    pt->y = y;
    pt->active = false;
    tg->count = touch_active_count(tg);
    uint32_t t = (uint32_t)time_ms;
    if (tg->count == 0) {
        if (tg->mode == TOUCH_UNDECIDED) {
            pointer_send_motion(st, x, y, t);
            if (time_ms - tg->start_ms >= LONG_PRESS_MS) {
                pointer_send_button(st, BTN_RIGHT, true, t);
                pointer_send_button(st, BTN_RIGHT, false, t);
            } else {
                pointer_send_button(st, BTN_LEFT, true, t);
                pointer_send_button(st, BTN_LEFT, false, t);
            }
        } else if (tg->mode == TOUCH_DRAG) {
            pointer_send_motion(st, x, y, t);
            if (tg->button_down) {
                pointer_send_button(st, BTN_LEFT, false, t);
                tg->button_down = false;
            }
        } else if (tg->mode == TOUCH_SCROLL_SINGLE ||
                   tg->mode == TOUCH_SCROLL_MULTI) {
            if (tg->axis_active) pointer_send_axis_stop(st, t);
        }
        tg->axis_active = false;
        tg->axis_vertical_used = false;
        tg->axis_horizontal_used = false;
        tg->mode = TOUCH_NONE;
    } else if (tg->count == 1 &&
               (tg->mode == TOUCH_SCROLL_MULTI ||
                tg->mode == TOUCH_SCROLL_SINGLE)) {
        double cx, cy;
        touch_centroid(tg, &cx, &cy);
        tg->last_cx = cx;
        tg->last_cy = cy;
    }
}

static void touch_cancel(struct brazo_display *st, int64_t time_ms) {
    struct brazo_touch *tg = &st->touch;
    uint32_t t = (uint32_t)time_ms;
    if (tg->button_down) {
        pointer_send_button(st, BTN_LEFT, false, t);
        tg->button_down = false;
    }
    if (tg->axis_active) pointer_send_axis_stop(st, t);
    for (int i = 0; i < MAX_TOUCH_POINTS; i++) tg->points[i].active = false;
    tg->count = 0;
    tg->mode = TOUCH_NONE;
    tg->axis_active = false;
    tg->axis_vertical_used = false;
    tg->axis_horizontal_used = false;
}

/* ------------------------------------------------------------------------- */
/* Presentation                                                              */
/* ------------------------------------------------------------------------- */

static void release_surface_buffer(struct brazo_display *st,
                                   struct brazo_surface *s) {
    (void)st;
    struct brazo_buffer *b = s->current_buffer;
    if (!b) return;
    s->current_buffer = NULL;
    if (b->res && !b->released) {
        b->released = true;
        wl_buffer_send_release(b->res);
    }
    buffer_unref(b);
}

/* Drop a surface's current buffer without sending wl_buffer.release.  Safe
 * during wl_resource_destroy / wl_client_destroy, where posting events to a
 * dying client's resources is not permitted. */
static void discard_surface_buffer(struct brazo_surface *s) {
    struct brazo_buffer *b = s->current_buffer;
    if (!b) return;
    s->current_buffer = NULL;
    b->released = true;
    buffer_unref(b);
}

static void fire_frame_callbacks(struct brazo_display *st,
                                 struct brazo_surface *s, uint32_t time_ms) {
    (void)st;
    struct brazo_frame_cb *cb, *tmp;
    wl_list_for_each_safe(cb, tmp, &s->frame_committed, link) {
        if (!wl_list_empty(&cb->link)) wl_list_remove(&cb->link);
        wl_list_init(&cb->link);
        if (cb->res) {
            wl_callback_send_done(cb->res, time_ms);
            wl_resource_destroy(cb->res);
        }
    }
}

static void convert_and_copy(ANativeWindow_Buffer *out, const uint8_t *src,
                             int32_t src_w, int32_t src_h, int32_t src_stride,
                             const uint8_t *src_base, int32_t src_offset) {
    (void)src_base;
    (void)src_offset;
    uint32_t *dst = (uint32_t *)out->bits;
    if (!dst) return;
    int32_t dst_w = out->width;
    int32_t dst_h = out->height;
    int32_t dst_stride = out->stride;
    if (src_w == dst_w && src_h == dst_h) {
        for (int32_t y = 0; y < dst_h; y++) {
            const uint32_t *srow =
                (const uint32_t *)(src + (size_t)y * (size_t)src_stride);
            uint32_t *drow = dst + (size_t)y * (size_t)dst_stride;
            for (int32_t x = 0; x < dst_w; x++) {
                uint32_t px = srow[x];
                drow[x] = 0xFF000000u | ((px & 0xFFu) << 16) |
                          (px & 0xFF00u) | ((px >> 16) & 0xFFu);
            }
        }
    } else {
        for (int32_t y = 0; y < dst_h; y++) {
            int32_t sy = (int32_t)(((int64_t)y * src_h) / (dst_h > 0 ? dst_h : 1));
            if (sy < 0) sy = 0;
            if (sy >= src_h) sy = src_h - 1;
            const uint32_t *srow =
                (const uint32_t *)(src + (size_t)sy * (size_t)src_stride);
            uint32_t *drow = dst + (size_t)y * (size_t)dst_stride;
            for (int32_t x = 0; x < dst_w; x++) {
                int32_t sx = (int32_t)(((int64_t)x * src_w) / (dst_w > 0 ? dst_w : 1));
                if (sx < 0) sx = 0;
                if (sx >= src_w) sx = src_w - 1;
                uint32_t px = srow[sx];
                drow[x] = 0xFF000000u | ((px & 0xFFu) << 16) |
                          (px & 0xFF00u) | ((px >> 16) & 0xFFu);
            }
        }
    }
}

static void present_buffer_to_window(struct brazo_display *st,
                                     struct brazo_buffer *b) {
    pthread_mutex_lock(&st->window_mutex);
    ANativeWindow *window = st->window;
    if (!window) {
        pthread_mutex_unlock(&st->window_mutex);
        return;
    }
    if (st->win_width != st->width || st->win_height != st->height) {
        ANativeWindow_setBuffersGeometry(window, st->width, st->height,
                                         ANATIVE_WINDOW_FORMAT_RGBA_8888);
        st->win_width = st->width;
        st->win_height = st->height;
    }
    ANativeWindow_Buffer out;
    memset(&out, 0, sizeof(out));
    if (ANativeWindow_lock(window, &out, NULL) != 0) {
        pthread_mutex_unlock(&st->window_mutex);
        return;
    }
    if (b && b->pool && b->pool->data && b->pool->data != MAP_FAILED &&
        b->width > 0 && b->height > 0 && b->stride >= b->width * 4 &&
        out.bits) {
        const uint8_t *src = (const uint8_t *)b->pool->data + b->offset;
        convert_and_copy(&out, src, b->width, b->height, b->stride,
                         (const uint8_t *)b->pool->data, b->offset);
        /* Keep the last converted frame so a SurfaceView reattach can repaint
         * without waiting for a damage-driven guest commit (the compositor may
         * be idle while the activity is in the background). */
        if (out.bits && out.width > 0 && out.height > 0 && out.stride > 0) {
            size_t bytes = (size_t)out.stride * (size_t)out.height * 4;
            if (st->last_frame_w != out.width || st->last_frame_h != out.height ||
                st->last_frame_stride != out.stride || !st->last_frame) {
                free(st->last_frame);
                st->last_frame = malloc(bytes);
                if (st->last_frame) {
                    st->last_frame_w = out.width;
                    st->last_frame_h = out.height;
                    st->last_frame_stride = out.stride;
                } else {
                    st->last_frame_w = st->last_frame_h = st->last_frame_stride = 0;
                }
            }
            if (st->last_frame) memcpy(st->last_frame, out.bits, bytes);
        }
        st->frames_presented++;
        if (st->frames_presented == 1 || (st->frames_presented % 600) == 0) {
            LOGI("presented frame %llu (%dx%d buffer %dx%d -> window %dx%d stride %d)",
                 (unsigned long long)st->frames_presented, st->width, st->height,
                 b->width, b->height, out.width, out.height, out.stride);
        }
    } else {
        /* No buffer (unmapped) or invalid: clear to black. */
        if (out.bits) {
            for (int32_t y = 0; y < out.height; y++) {
                uint32_t *drow = (uint32_t *)out.bits + (size_t)y * (size_t)out.stride;
                for (int32_t x = 0; x < out.width; x++)
                    drow[x] = 0xFF000000u;
            }
        }
    }
    if (ANativeWindow_unlockAndPost(window) != 0) {
        LOGW("ANativeWindow_unlockAndPost failed");
    }
    pthread_mutex_unlock(&st->window_mutex);
}

static void repaint_last_frame(struct brazo_display *st) {
    pthread_mutex_lock(&st->window_mutex);
    ANativeWindow *window = st->window;
    if (window && st->last_frame && st->last_frame_w > 0 && st->last_frame_h > 0) {
        if (st->win_width != st->width || st->win_height != st->height) {
            ANativeWindow_setBuffersGeometry(window, st->width, st->height,
                                             ANATIVE_WINDOW_FORMAT_RGBA_8888);
            st->win_width = st->width;
            st->win_height = st->height;
        }
        ANativeWindow_Buffer out;
        memset(&out, 0, sizeof(out));
        if (ANativeWindow_lock(window, &out, NULL) == 0) {
            if (out.bits && out.width == st->last_frame_w &&
                out.height == st->last_frame_h &&
                out.stride == st->last_frame_stride) {
                memcpy(out.bits, st->last_frame,
                       (size_t)out.stride * (size_t)out.height * 4);
            }
            ANativeWindow_unlockAndPost(window);
        }
    }
    pthread_mutex_unlock(&st->window_mutex);
}

static void arm_present_timer(struct brazo_display *st) {
    if (!st->timer || st->timer_armed) return;
    int interval = 1000 / (st->refresh_hz > 0 ? st->refresh_hz : 60);
    if (interval < 1) interval = 1;
    int64_t now = now_ms();
    int delay = interval;
    if (st->next_frame_ms > now) {
        int64_t d = st->next_frame_ms - now;
        if (d < delay) delay = (int)d;
    }
    if (delay < 1) delay = 1;
    st->timer_armed = true;
    wl_event_source_timer_update(st->timer, delay);
}

static int on_present_timer(void *data) {
    struct brazo_display *st = data;
    st->timer_armed = false;
    int interval = 1000 / (st->refresh_hz > 0 ? st->refresh_hz : 60);
    if (interval < 1) interval = 1;
    int64_t now = now_ms();
    st->next_frame_ms = now + interval;
    uint32_t time_ms = (uint32_t)now;
    if (st->dirty && st->main_surface) {
        struct brazo_surface *s = st->main_surface;
        st->dirty = false;
        if (s->current_buffer) present_buffer_to_window(st, s->current_buffer);
        release_surface_buffer(st, s);
        fire_frame_callbacks(st, s, time_ms);
    }
    wl_display_flush_clients(st->display);
    return 0;
}

/* ------------------------------------------------------------------------- */
/* wl_shm                                                                    */
/* ------------------------------------------------------------------------- */

static const struct wl_buffer_interface buffer_impl;

static void buffer_destroy_handler(struct wl_client *client,
                                   struct wl_resource *resource) {
    (void)client;
    wl_resource_destroy(resource);
}

static void buffer_resource_destroy(struct wl_resource *resource) {
    struct brazo_buffer *b = wl_resource_get_user_data(resource);
    if (!b) return;
    b->res = NULL;
    buffer_unref(b);
}

static const struct wl_buffer_interface buffer_impl = {
    .destroy = buffer_destroy_handler,
};

static void pool_create_buffer(struct wl_client *client,
                               struct wl_resource *resource, uint32_t id,
                               int32_t offset, int32_t width, int32_t height,
                               int32_t stride, uint32_t format) {
    struct brazo_shm_pool *pool = wl_resource_get_user_data(resource);
    if (!pool) return;
    if (format != WL_SHM_FORMAT_XRGB8888 && format != WL_SHM_FORMAT_ARGB8888) {
        wl_resource_post_error(resource, WL_SHM_ERROR_INVALID_FORMAT,
                               "unsupported shm format 0x%x", format);
        return;
    }
    if (width <= 0 || height <= 0 || stride < width * 4) {
        wl_resource_post_error(resource, WL_SHM_ERROR_INVALID_STRIDE,
                               "invalid buffer size %dx%d stride %d", width,
                               height, stride);
        return;
    }
    int64_t end = (int64_t)offset + (int64_t)stride * (int64_t)height;
    if (offset < 0 || end > pool->size) {
        wl_resource_post_error(resource, WL_SHM_ERROR_INVALID_STRIDE,
                               "buffer exceeds pool size");
        return;
    }
    struct brazo_buffer *b = calloc(1, sizeof(*b));
    if (!b) return;
    b->res = wl_resource_create(client, &wl_buffer_interface, 1, id);
    if (!b->res) {
        free(b);
        return;
    }
    b->pool = pool;
    pool->refs++;
    b->offset = offset;
    b->width = width;
    b->height = height;
    b->stride = stride;
    b->format = format;
    b->refs = 1;
    wl_resource_set_implementation(b->res, &buffer_impl, b,
                                   buffer_resource_destroy);
}

static void pool_destroy_handler(struct wl_client *client,
                                 struct wl_resource *resource) {
    (void)client;
    wl_resource_destroy(resource);
}

static void pool_resize_handler(struct wl_client *client,
                                struct wl_resource *resource, int32_t size) {
    (void)client;
    struct brazo_shm_pool *pool = wl_resource_get_user_data(resource);
    if (!pool || size <= 0) return;
    if (ftruncate(pool->fd, size) != 0) {
        wl_resource_post_error(resource, WL_SHM_ERROR_INVALID_FD,
                               "pool resize failed");
        return;
    }
    if (pool->data && pool->data != MAP_FAILED) munmap(pool->data, pool->size);
    pool->size = size;
    pool->data = mmap(NULL, (size_t)size, PROT_READ, MAP_SHARED, pool->fd, 0);
    if (pool->data == MAP_FAILED) pool->data = NULL;
}

static const struct wl_shm_pool_interface shm_pool_impl = {
    .create_buffer = pool_create_buffer,
    .destroy = pool_destroy_handler,
    .resize = pool_resize_handler,
};

static void pool_resource_destroy(struct wl_resource *resource) {
    struct brazo_shm_pool *pool = wl_resource_get_user_data(resource);
    if (!pool) return;
    pool->res = NULL;
    pool_unref(pool);
}

static void shm_create_pool(struct wl_client *client,
                            struct wl_resource *resource, uint32_t id,
                            int32_t fd, int32_t size) {
    if (size <= 0) {
        close(fd);
        wl_resource_post_error(resource, WL_SHM_ERROR_INVALID_STRIDE,
                               "invalid shm pool size %d", size);
        return;
    }
    struct brazo_shm_pool *pool = calloc(1, sizeof(*pool));
    if (!pool) {
        close(fd);
        return;
    }
    pool->res = wl_resource_create(client, &wl_shm_pool_interface, 1, id);
    if (!pool->res) {
        close(fd);
        free(pool);
        return;
    }
    pool->fd = fd;
    pool->size = size;
    pool->refs = 1;
    pool->data = mmap(NULL, (size_t)size, PROT_READ, MAP_SHARED, fd, 0);
    if (pool->data == MAP_FAILED) {
        pool->data = NULL;
        close(fd);
        pool->fd = -1;
        wl_resource_post_error(resource, WL_SHM_ERROR_INVALID_FD,
                               "failed to mmap shm pool");
        wl_resource_destroy(pool->res);
        return;
    }
    wl_resource_set_implementation(pool->res, &shm_pool_impl, pool,
                                   pool_resource_destroy);
}

static void shm_release(struct wl_client *client, struct wl_resource *resource) {
    (void)client;
    wl_resource_destroy(resource);
}

static const struct wl_shm_interface shm_impl = {
    .create_pool = shm_create_pool,
    .release = shm_release,
};

static void bind_shm(struct wl_client *client, void *data, uint32_t version,
                     uint32_t id) {
    (void)data;
    struct wl_resource *res =
        wl_resource_create(client, &wl_shm_interface, version, id);
    if (!res) return;
    wl_resource_set_implementation(res, &shm_impl, NULL, NULL);
    wl_shm_send_format(res, WL_SHM_FORMAT_XRGB8888);
    wl_shm_send_format(res, WL_SHM_FORMAT_ARGB8888);
}

/* ------------------------------------------------------------------------- */
/* wl_compositor / wl_surface / wl_region / xdg_shell                        */
/* ------------------------------------------------------------------------- */

static const struct wl_region_interface region_impl;
static const struct wl_surface_interface surface_impl;
static const struct xdg_surface_interface xdg_surface_impl;
static const struct xdg_toplevel_interface toplevel_impl;
static const struct xdg_popup_interface popup_impl;
static const struct xdg_positioner_interface positioner_impl;
static const struct xdg_wm_base_interface xdg_wm_base_impl;

static void frame_cb_destroy(struct wl_resource *resource) {
    struct brazo_frame_cb *cb = wl_resource_get_user_data(resource);
    if (!cb) return;
    if (!wl_list_empty(&cb->link)) wl_list_remove(&cb->link);
    free(cb);
}

static void surface_resource_destroy(struct wl_resource *resource) {
    struct brazo_surface *s = wl_resource_get_user_data(resource);
    if (!s) return;
    struct brazo_display *st = s->state;
    /* This destructor also runs from wl_client_destroy when a client
     * disconnects (for example Hyprland/Aquamarine exiting).  Never post
     * keyboard/pointer/buffer events from a destroy path: sibling resources
     * may already be mid-destruction.  Just forget the focus/buffer state. */
    if (st->main_surface == s) {
        st->main_surface = NULL;
        st->dirty = false;
    }
    if (st->pointer_focus == s) {
        st->pointer_focus = NULL;
        st->pointer_entered = false;
    }
    if (st->cursor_surface == s) st->cursor_surface = NULL;
    if (s->xdg) s->xdg->surface = NULL;
    discard_surface_buffer(s);
    if (s->pending_buffer) {
        buffer_unref(s->pending_buffer);
        s->pending_buffer = NULL;
    }
    struct brazo_frame_cb *cb, *tmp;
    wl_list_for_each_safe(cb, tmp, &s->frame_pending, link) {
        wl_list_remove(&cb->link);
        wl_list_init(&cb->link);
        if (cb->res) wl_resource_destroy(cb->res);
    }
    wl_list_for_each_safe(cb, tmp, &s->frame_committed, link) {
        wl_list_remove(&cb->link);
        wl_list_init(&cb->link);
        if (cb->res) wl_resource_destroy(cb->res);
    }
    wl_list_remove(&s->link);
    s->res = NULL;
    free(s);
}

static void surface_destroy(struct wl_client *client,
                            struct wl_resource *resource) {
    (void)client;
    wl_resource_destroy(resource);
}

static void surface_attach(struct wl_client *client,
                           struct wl_resource *resource,
                           struct wl_resource *buffer, int32_t x, int32_t y) {
    (void)client;
    (void)x;
    (void)y;
    struct brazo_surface *s = wl_resource_get_user_data(resource);
    struct brazo_buffer *b =
        buffer ? wl_resource_get_user_data(buffer) : NULL;
    if (b) buffer_ref(b);
    if (s->pending_buffer) buffer_unref(s->pending_buffer);
    s->pending_buffer = b;
    s->pending_attached = true;
}

static void surface_damage(struct wl_client *client,
                           struct wl_resource *resource, int32_t x, int32_t y,
                           int32_t w, int32_t h) {
    (void)client;
    (void)resource;
    (void)x;
    (void)y;
    (void)w;
    (void)h;
}

static void surface_frame(struct wl_client *client, struct wl_resource *resource,
                          uint32_t callback) {
    struct brazo_surface *s = wl_resource_get_user_data(resource);
    if (!s) return;
    struct brazo_frame_cb *cb = calloc(1, sizeof(*cb));
    if (!cb) return;
    cb->res = wl_resource_create(client, &wl_callback_interface, 1, callback);
    if (!cb->res) {
        free(cb);
        return;
    }
    cb->surface = s;
    wl_list_init(&cb->link);
    wl_list_insert(s->frame_pending.prev, &cb->link);
    wl_resource_set_implementation(cb->res, NULL, cb, frame_cb_destroy);
}

static void surface_set_opaque_region(struct wl_client *client,
                                      struct wl_resource *resource,
                                      struct wl_resource *region) {
    (void)client;
    (void)resource;
    (void)region;
}

static void surface_set_input_region(struct wl_client *client,
                                     struct wl_resource *resource,
                                     struct wl_resource *region) {
    (void)client;
    (void)resource;
    (void)region;
}

static void surface_commit(struct wl_client *client,
                           struct wl_resource *resource) {
    (void)client;
    struct brazo_surface *s = wl_resource_get_user_data(resource);
    if (!s) return;
    struct brazo_display *st = s->state;

    /* Move frame callbacks requested since the previous commit into the
     * committed set. */
    struct brazo_frame_cb *cb, *tmp;
    wl_list_for_each_safe(cb, tmp, &s->frame_pending, link) {
        wl_list_remove(&cb->link);
        wl_list_insert(s->frame_committed.prev, &cb->link);
    }

    if (s->pending_attached) {
        /* A new commit replaces any buffer that was waiting to be presented. */
        release_surface_buffer(st, s);
        s->current_buffer = s->pending_buffer;
        s->pending_buffer = NULL;
        s->pending_attached = false;
        if (s->current_buffer) s->current_buffer->released = false;
    }

    if (s->xdg) {
        if (!s->xdg->initial_configure_sent) {
            /* xdg-shell initial commit (no buffer yet): send configure. */
            send_configure(st, s);
        }
        if (s->xdg->toplevel && s->current_buffer) {
            bool mapped = (s->current_buffer != NULL);
            if (mapped && st->main_surface != s) {
                struct brazo_surface *old = st->main_surface;
                if (old) {
                    keyboard_send_leave(st, old);
                    if (st->pointer_focus == old) pointer_send_leave(st, old);
                }
                st->main_surface = s;
                keyboard_send_enter(st, s);
                pointer_send_enter(st, s);
                LOGI("main surface mapped, output %dx%d",
                     st->width > 0 ? st->width : 1280,
                     st->height > 0 ? st->height : 720);
            }
            st->dirty = true;
            arm_present_timer(st);
        } else if (s->xdg->toplevel && !s->current_buffer) {
            /* Unmapped/blank commit: complete callbacks on next tick. */
            st->dirty = true;
            arm_present_timer(st);
        }
    } else {
        /* Non-xdg surfaces (cursor image): release the buffer right away since
         * we do not composite a hardware cursor yet. */
        release_surface_buffer(st, s);
        uint32_t now = (uint32_t)now_ms();
        fire_frame_callbacks(st, s, now);
    }
    wl_display_flush_clients(st->display);
}

static void surface_set_buffer_transform(struct wl_client *client,
                                         struct wl_resource *resource,
                                         int32_t transform) {
    (void)client;
    (void)resource;
    (void)transform;
}

static void surface_set_buffer_scale(struct wl_client *client,
                                     struct wl_resource *resource,
                                     int32_t scale) {
    (void)client;
    (void)resource;
    (void)scale;
}

static void surface_damage_buffer(struct wl_client *client,
                                  struct wl_resource *resource, int32_t x,
                                  int32_t y, int32_t w, int32_t h) {
    (void)client;
    (void)resource;
    (void)x;
    (void)y;
    (void)w;
    (void)h;
}

static void surface_offset(struct wl_client *client,
                           struct wl_resource *resource, int32_t x, int32_t y) {
    (void)client;
    (void)resource;
    (void)x;
    (void)y;
}

static const struct wl_surface_interface surface_impl = {
    .destroy = surface_destroy,
    .attach = surface_attach,
    .damage = surface_damage,
    .frame = surface_frame,
    .set_opaque_region = surface_set_opaque_region,
    .set_input_region = surface_set_input_region,
    .commit = surface_commit,
    .set_buffer_transform = surface_set_buffer_transform,
    .set_buffer_scale = surface_set_buffer_scale,
    .damage_buffer = surface_damage_buffer,
    .offset = surface_offset,
};

static void region_destroy(struct wl_client *client,
                           struct wl_resource *resource) {
    (void)client;
    wl_resource_destroy(resource);
}

static void region_add(struct wl_client *client, struct wl_resource *resource,
                       int32_t x, int32_t y, int32_t w, int32_t h) {
    (void)client;
    (void)resource;
    (void)x;
    (void)y;
    (void)w;
    (void)h;
}

static void region_subtract(struct wl_client *client,
                            struct wl_resource *resource, int32_t x, int32_t y,
                            int32_t w, int32_t h) {
    (void)client;
    (void)resource;
    (void)x;
    (void)y;
    (void)w;
    (void)h;
}

static const struct wl_region_interface region_impl = {
    .destroy = region_destroy,
    .add = region_add,
    .subtract = region_subtract,
};

static void compositor_create_surface(struct wl_client *client,
                                      struct wl_resource *resource,
                                      uint32_t id) {
    struct brazo_display *st = wl_resource_get_user_data(resource);
    struct brazo_surface *s = calloc(1, sizeof(*s));
    if (!s) return;
    s->res = wl_resource_create(client, &wl_surface_interface,
                                wl_resource_get_version(resource), id);
    if (!s->res) {
        free(s);
        return;
    }
    s->state = st;
    wl_list_init(&s->frame_pending);
    wl_list_init(&s->frame_committed);
    wl_list_insert(st->surfaces.prev, &s->link);
    wl_resource_set_implementation(s->res, &surface_impl, s,
                                   surface_resource_destroy);
}

static void compositor_create_region(struct wl_client *client,
                                     struct wl_resource *resource,
                                     uint32_t id) {
    struct wl_resource *r = wl_resource_create(
        client, &wl_region_interface, wl_resource_get_version(resource), id);
    if (!r) return;
    wl_resource_set_implementation(r, &region_impl, NULL, NULL);
}

static const struct wl_compositor_interface compositor_impl = {
    .create_surface = compositor_create_surface,
    .create_region = compositor_create_region,
};

static void bind_compositor(struct wl_client *client, void *data,
                            uint32_t version, uint32_t id) {
    struct brazo_display *st = data;
    struct wl_resource *res = wl_resource_create(
        client, &wl_compositor_interface, version, id);
    if (!res) return;
    wl_resource_set_implementation(res, &compositor_impl, st, NULL);
}

/* ---- xdg-shell ---------------------------------------------------------- */

static void xdg_wm_base_destroy(struct wl_client *client,
                                struct wl_resource *resource) {
    (void)client;
    wl_resource_destroy(resource);
}

static void positioner_destroy(struct wl_client *client,
                               struct wl_resource *resource) {
    (void)client;
    wl_resource_destroy(resource);
}

static void positioner_noop_i(struct wl_client *c, struct wl_resource *r,
                              int32_t a, int32_t b) {
    (void)c; (void)r; (void)a; (void)b;
}
static void positioner_noop_rect(struct wl_client *c, struct wl_resource *r,
                                 int32_t a, int32_t b, int32_t d, int32_t e) {
    (void)c; (void)r; (void)a; (void)b; (void)d; (void)e;
}
static void positioner_noop_u(struct wl_client *c, struct wl_resource *r,
                              uint32_t a) {
    (void)c; (void)r; (void)a;
}
static void positioner_noop(struct wl_client *c, struct wl_resource *r) {
    (void)c; (void)r;
}

static const struct xdg_positioner_interface positioner_impl = {
    .destroy = positioner_destroy,
    .set_size = positioner_noop_i,
    .set_anchor_rect = positioner_noop_rect,
    .set_anchor = positioner_noop_u,
    .set_gravity = positioner_noop_u,
    .set_constraint_adjustment = positioner_noop_u,
    .set_offset = positioner_noop_i,
    .set_reactive = positioner_noop,
    .set_parent_size = positioner_noop_i,
    .set_parent_configure = positioner_noop_u,
};

static void positioner_resource_destroy(struct wl_resource *resource) {
    struct brazo_positioner *p = wl_resource_get_user_data(resource);
    free(p);
}

static void xdg_wm_base_create_positioner(struct wl_client *client,
                                          struct wl_resource *resource,
                                          uint32_t id) {
    struct brazo_positioner *p = calloc(1, sizeof(*p));
    if (!p) return;
    p->res = wl_resource_create(client, &xdg_positioner_interface,
                                wl_resource_get_version(resource), id);
    if (!p->res) {
        free(p);
        return;
    }
    wl_resource_set_implementation(p->res, &positioner_impl, p,
                                   positioner_resource_destroy);
}

static void xdg_surface_resource_destroy(struct wl_resource *resource) {
    struct brazo_xdg_surface *xdg = wl_resource_get_user_data(resource);
    if (!xdg) return;
    if (xdg->surface) xdg->surface->xdg = NULL;
    xdg->toplevel = NULL;
    xdg->popup = NULL;
    free(xdg);
}

static void xdg_wm_base_get_xdg_surface(struct wl_client *client,
                                        struct wl_resource *resource,
                                        uint32_t id,
                                        struct wl_resource *surface_res) {
    struct brazo_display *st = wl_resource_get_user_data(resource);
    struct brazo_surface *s = wl_resource_get_user_data(surface_res);
    if (!s) return;
    if (s->xdg) {
        wl_resource_post_error(resource, 0,
                               "surface already has xdg_surface");
        return;
    }
    struct brazo_xdg_surface *xdg = calloc(1, sizeof(*xdg));
    if (!xdg) return;
    xdg->res = wl_resource_create(client, &xdg_surface_interface,
                                  wl_resource_get_version(resource), id);
    if (!xdg->res) {
        free(xdg);
        return;
    }
    xdg->state = st;
    xdg->surface = s;
    s->xdg = xdg;
    wl_resource_set_implementation(xdg->res, &xdg_surface_impl, xdg,
                                   xdg_surface_resource_destroy);
}

static void xdg_wm_base_pong(struct wl_client *client,
                             struct wl_resource *resource, uint32_t serial) {
    (void)client;
    (void)resource;
    (void)serial;
}

static const struct xdg_wm_base_interface xdg_wm_base_impl = {
    .destroy = xdg_wm_base_destroy,
    .create_positioner = xdg_wm_base_create_positioner,
    .get_xdg_surface = xdg_wm_base_get_xdg_surface,
    .pong = xdg_wm_base_pong,
};

static void bind_xdg_wm_base(struct wl_client *client, void *data,
                             uint32_t version, uint32_t id) {
    struct brazo_display *st = data;
    struct wl_resource *res = wl_resource_create(
        client, &xdg_wm_base_interface, version, id);
    if (!res) return;
    wl_resource_set_implementation(res, &xdg_wm_base_impl, st, NULL);
}

static void toplevel_resource_destroy(struct wl_resource *resource) {
    struct brazo_toplevel *tl = wl_resource_get_user_data(resource);
    if (!tl) return;
    if (tl->xdg) tl->xdg->toplevel = NULL;
    free(tl);
}

static void toplevel_destroy(struct wl_client *client,
                             struct wl_resource *resource) {
    (void)client;
    wl_resource_destroy(resource);
}

static void toplevel_set_parent(struct wl_client *client,
                                struct wl_resource *resource,
                                struct wl_resource *parent) {
    (void)client; (void)resource; (void)parent;
}

static void toplevel_set_title(struct wl_client *client,
                               struct wl_resource *resource,
                               const char *title) {
    (void)client; (void)resource;
    LOGI("toplevel title: %s", title ? title : "(null)");
}

static void toplevel_set_app_id(struct wl_client *client,
                                struct wl_resource *resource,
                                const char *app_id) {
    (void)client; (void)resource;
    LOGI("toplevel app_id: %s", app_id ? app_id : "(null)");
}

static void toplevel_show_window_menu(struct wl_client *client,
                                      struct wl_resource *resource,
                                      struct wl_resource *seat,
                                      uint32_t serial, int32_t x, int32_t y) {
    (void)client; (void)resource; (void)seat; (void)serial; (void)x; (void)y;
}

static void toplevel_move(struct wl_client *client,
                          struct wl_resource *resource,
                          struct wl_resource *seat, uint32_t serial) {
    (void)client; (void)resource; (void)seat; (void)serial;
}

static void toplevel_resize(struct wl_client *client,
                            struct wl_resource *resource,
                            struct wl_resource *seat, uint32_t serial,
                            uint32_t edges) {
    (void)client; (void)resource; (void)seat; (void)serial; (void)edges;
}

static void toplevel_set_max_size(struct wl_client *client,
                                  struct wl_resource *resource,
                                  int32_t width, int32_t height) {
    (void)client; (void)resource; (void)width; (void)height;
}

static void toplevel_set_min_size(struct wl_client *client,
                                  struct wl_resource *resource,
                                  int32_t width, int32_t height) {
    (void)client; (void)resource; (void)width; (void)height;
}

static void toplevel_set_maximized(struct wl_client *client,
                                   struct wl_resource *resource) {
    (void)client; (void)resource;
}

static void toplevel_unset_maximized(struct wl_client *client,
                                     struct wl_resource *resource) {
    (void)client; (void)resource;
}

static void toplevel_set_fullscreen(struct wl_client *client,
                                    struct wl_resource *resource,
                                    struct wl_resource *output) {
    (void)client; (void)resource; (void)output;
}

static void toplevel_unset_fullscreen(struct wl_client *client,
                                      struct wl_resource *resource) {
    (void)client; (void)resource;
}

static void toplevel_set_minimized(struct wl_client *client,
                                   struct wl_resource *resource) {
    (void)client; (void)resource;
}

static const struct xdg_toplevel_interface toplevel_impl = {
    .destroy = toplevel_destroy,
    .set_parent = toplevel_set_parent,
    .set_title = toplevel_set_title,
    .set_app_id = toplevel_set_app_id,
    .show_window_menu = toplevel_show_window_menu,
    .move = toplevel_move,
    .resize = toplevel_resize,
    .set_max_size = toplevel_set_max_size,
    .set_min_size = toplevel_set_min_size,
    .set_maximized = toplevel_set_maximized,
    .unset_maximized = toplevel_unset_maximized,
    .set_fullscreen = toplevel_set_fullscreen,
    .unset_fullscreen = toplevel_unset_fullscreen,
    .set_minimized = toplevel_set_minimized,
};

static void xdg_surface_destroy(struct wl_client *client,
                                struct wl_resource *resource) {
    (void)client;
    wl_resource_destroy(resource);
}

static void xdg_surface_get_toplevel(struct wl_client *client,
                                     struct wl_resource *resource,
                                     uint32_t id) {
    struct brazo_xdg_surface *xdg = wl_resource_get_user_data(resource);
    if (!xdg || xdg->toplevel) return;
    struct brazo_toplevel *tl = calloc(1, sizeof(*tl));
    if (!tl) return;
    tl->res = wl_resource_create(client, &xdg_toplevel_interface,
                                 wl_resource_get_version(resource), id);
    if (!tl->res) {
        free(tl);
        return;
    }
    tl->xdg = xdg;
    xdg->toplevel = tl->res;
    wl_resource_set_implementation(tl->res, &toplevel_impl, tl,
                                   toplevel_resource_destroy);
}

static void popup_resource_destroy(struct wl_resource *resource) {
    struct brazo_popup *p = wl_resource_get_user_data(resource);
    if (!p) return;
    if (p->xdg) p->xdg->popup = NULL;
    free(p);
}

static void popup_destroy(struct wl_client *client,
                          struct wl_resource *resource) {
    (void)client;
    wl_resource_destroy(resource);
}

static void popup_grab(struct wl_client *client, struct wl_resource *resource,
                       struct wl_resource *seat, uint32_t serial) {
    (void)client; (void)resource; (void)seat; (void)serial;
}

static void popup_reposition(struct wl_client *client,
                             struct wl_resource *resource,
                             struct wl_resource *positioner, uint32_t token) {
    (void)client; (void)positioner;
    xdg_popup_send_repositioned(resource, token);
}

static const struct xdg_popup_interface popup_impl = {
    .destroy = popup_destroy,
    .grab = popup_grab,
    .reposition = popup_reposition,
};

static void xdg_surface_get_popup(struct wl_client *client,
                                  struct wl_resource *resource, uint32_t id,
                                  struct wl_resource *parent,
                                  struct wl_resource *positioner) {
    (void)parent; (void)positioner;
    struct brazo_xdg_surface *xdg = wl_resource_get_user_data(resource);
    if (!xdg || xdg->popup) return;
    struct brazo_popup *p = calloc(1, sizeof(*p));
    if (!p) return;
    p->res = wl_resource_create(client, &xdg_popup_interface,
                                wl_resource_get_version(resource), id);
    if (!p->res) {
        free(p);
        return;
    }
    p->xdg = xdg;
    xdg->popup = p->res;
    wl_resource_set_implementation(p->res, &popup_impl, p,
                                   popup_resource_destroy);
}

static void xdg_surface_set_window_geometry(struct wl_client *client,
                                            struct wl_resource *resource,
                                            int32_t x, int32_t y, int32_t width,
                                            int32_t height) {
    (void)client; (void)resource; (void)x; (void)y; (void)width; (void)height;
}

static void xdg_surface_ack_configure(struct wl_client *client,
                                      struct wl_resource *resource,
                                      uint32_t serial) {
    (void)client;
    struct brazo_xdg_surface *xdg = wl_resource_get_user_data(resource);
    if (!xdg) return;
    if (serial == xdg->last_configure_serial) {
        /* Configure acknowledged; nothing else to do for the nested output. */
    }
}

static const struct xdg_surface_interface xdg_surface_impl = {
    .destroy = xdg_surface_destroy,
    .get_toplevel = xdg_surface_get_toplevel,
    .get_popup = xdg_surface_get_popup,
    .set_window_geometry = xdg_surface_set_window_geometry,
    .ack_configure = xdg_surface_ack_configure,
};

/* ------------------------------------------------------------------------- */
/* wl_seat / wl_keyboard / wl_pointer / wl_touch                             */
/* ------------------------------------------------------------------------- */

static const struct wl_keyboard_interface keyboard_impl;
static const struct wl_pointer_interface pointer_impl;
static const struct wl_touch_interface touchdev_impl;

static void keyboard_resource_destroy(struct wl_resource *resource) {
    struct brazo_keyboard *kb = wl_resource_get_user_data(resource);
    if (!kb) return;
    wl_list_remove(&kb->link);
    free(kb);
}

static void keyboard_release(struct wl_client *client,
                             struct wl_resource *resource) {
    (void)client;
    wl_resource_destroy(resource);
}

static const struct wl_keyboard_interface keyboard_impl = {
    .release = keyboard_release,
};

static void pointer_resource_destroy(struct wl_resource *resource) {
    struct brazo_pointer *p = wl_resource_get_user_data(resource);
    if (!p) return;
    wl_list_remove(&p->link);
    free(p);
}

static void pointer_set_cursor(struct wl_client *client,
                               struct wl_resource *resource, uint32_t serial,
                               struct wl_resource *surface, int32_t hotspot_x,
                               int32_t hotspot_y) {
    (void)client;
    (void)serial;
    (void)hotspot_x;
    (void)hotspot_y;
    struct brazo_pointer *p = wl_resource_get_user_data(resource);
    struct brazo_display *st = p ? p->state : NULL;
    if (!st) return;
    st->cursor_surface = surface ? wl_resource_get_user_data(surface) : NULL;
}

static void pointer_release(struct wl_client *client,
                            struct wl_resource *resource) {
    (void)client;
    wl_resource_destroy(resource);
}

static const struct wl_pointer_interface pointer_impl = {
    .set_cursor = pointer_set_cursor,
    .release = pointer_release,
};

static void touchdev_resource_destroy(struct wl_resource *resource) {
    struct brazo_touchdev *t = wl_resource_get_user_data(resource);
    if (!t) return;
    wl_list_remove(&t->link);
    free(t);
}

static void touchdev_release(struct wl_client *client,
                             struct wl_resource *resource) {
    (void)client;
    wl_resource_destroy(resource);
}

static const struct wl_touch_interface touchdev_impl = {
    .release = touchdev_release,
};

static void seat_get_pointer(struct wl_client *client,
                             struct wl_resource *resource, uint32_t id) {
    struct brazo_display *st = wl_resource_get_user_data(resource);
    struct brazo_pointer *p = calloc(1, sizeof(*p));
    if (!p) return;
    p->res = wl_resource_create(client, &wl_pointer_interface,
                                wl_resource_get_version(resource), id);
    if (!p->res) {
        free(p);
        return;
    }
    p->state = st;
    wl_list_init(&p->link);
    wl_list_insert(st->pointers.prev, &p->link);
    wl_resource_set_implementation(p->res, &pointer_impl, p,
                                   pointer_resource_destroy);
    if (st->main_surface) pointer_send_enter(st, st->main_surface);
}

static void seat_get_keyboard(struct wl_client *client,
                              struct wl_resource *resource, uint32_t id) {
    struct brazo_display *st = wl_resource_get_user_data(resource);
    struct brazo_keyboard *kb = calloc(1, sizeof(*kb));
    if (!kb) return;
    kb->res = wl_resource_create(client, &wl_keyboard_interface,
                                 wl_resource_get_version(resource), id);
    if (!kb->res) {
        free(kb);
        return;
    }
    wl_list_init(&kb->link);
    wl_list_insert(st->keyboards.prev, &kb->link);
    wl_resource_set_implementation(kb->res, &keyboard_impl, kb,
                                   keyboard_resource_destroy);
    send_keymap_to_keyboard(kb);
    if (wl_resource_get_version(kb->res) >= 4)
        wl_keyboard_send_repeat_info(kb->res, 25, 600);
    if (st->main_surface) keyboard_send_enter(st, st->main_surface);
}

static void seat_get_touch(struct wl_client *client,
                           struct wl_resource *resource, uint32_t id) {
    struct brazo_display *st = wl_resource_get_user_data(resource);
    struct brazo_touchdev *t = calloc(1, sizeof(*t));
    if (!t) return;
    t->res = wl_resource_create(client, &wl_touch_interface,
                                wl_resource_get_version(resource), id);
    if (!t->res) {
        free(t);
        return;
    }
    wl_list_init(&t->link);
    wl_list_insert(st->touches.prev, &t->link);
    wl_resource_set_implementation(t->res, &touchdev_impl, t,
                                   touchdev_resource_destroy);
}

static void seat_release(struct wl_client *client,
                         struct wl_resource *resource) {
    (void)client;
    wl_resource_destroy(resource);
}

static const struct wl_seat_interface seat_impl = {
    .get_pointer = seat_get_pointer,
    .get_keyboard = seat_get_keyboard,
    .get_touch = seat_get_touch,
    .release = seat_release,
};

static void bind_seat(struct wl_client *client, void *data, uint32_t version,
                      uint32_t id) {
    struct brazo_display *st = data;
    struct wl_resource *res =
        wl_resource_create(client, &wl_seat_interface, version, id);
    if (!res) return;
    wl_resource_set_implementation(res, &seat_impl, st, NULL);
    wl_seat_send_capabilities(res, WL_SEAT_CAPABILITY_POINTER |
                                       WL_SEAT_CAPABILITY_KEYBOARD);
    if (version >= 2) wl_seat_send_name(res, "brazo-seat");
}

/* ------------------------------------------------------------------------- */
/* wl_output                                                                 */
/* ------------------------------------------------------------------------- */

static void output_resource_destroy(struct wl_resource *resource) {
    struct brazo_output *o = wl_resource_get_user_data(resource);
    if (!o) return;
    wl_list_remove(&o->link);
    free(o);
}

static void output_release(struct wl_client *client,
                           struct wl_resource *resource) {
    (void)client;
    wl_resource_destroy(resource);
}

static const struct wl_output_interface output_impl = {
    .release = output_release,
};

static void bind_output(struct wl_client *client, void *data, uint32_t version,
                        uint32_t id) {
    struct brazo_display *st = data;
    struct brazo_output *o = calloc(1, sizeof(*o));
    if (!o) return;
    o->res =
        wl_resource_create(client, &wl_output_interface, version, id);
    if (!o->res) {
        free(o);
        return;
    }
    wl_list_init(&o->link);
    wl_list_insert(st->outputs.prev, &o->link);
    wl_resource_set_implementation(o->res, &output_impl, o,
                                   output_resource_destroy);
    output_send_state(st, o);
}

/* ------------------------------------------------------------------------- */
/* Injected Android events                                                   */
/* ------------------------------------------------------------------------- */

static void enqueue_inject(struct brazo_display *st,
                           struct inject_event *ev) {
    if (!st || !ev) return;
    pthread_mutex_lock(&st->inject_mutex);
    ev->next = NULL;
    if (st->inject_tail) {
        st->inject_tail->next = ev;
    } else {
        st->inject_head = ev;
    }
    st->inject_tail = ev;
    pthread_mutex_unlock(&st->inject_mutex);
    uint64_t one = 1;
    ssize_t n = write(st->inject_efd, &one, sizeof(one));
    (void)n;
}

static void process_resize(struct brazo_display *st, int32_t w, int32_t h) {
    if (w <= 0 || h <= 0) return;
    if (st->width == w && st->height == h) return;
    st->width = w;
    st->height = h;
    pthread_mutex_lock(&st->window_mutex);
    st->win_width = 0;
    st->win_height = 0;
    pthread_mutex_unlock(&st->window_mutex);
    notify_outputs_changed(st);
    if (st->main_surface) {
        send_configure(st, st->main_surface);
        st->dirty = true;
        arm_present_timer(st);
    }
    wl_display_flush_clients(st->display);
}

static int on_inject_fd(int fd, uint32_t mask, void *data) {
    (void)mask;
    struct brazo_display *st = data;
    uint64_t val;
    while (read(fd, &val, sizeof(val)) > 0) {
    }
    struct inject_event *head = NULL;
    pthread_mutex_lock(&st->inject_mutex);
    head = st->inject_head;
    st->inject_head = st->inject_tail = NULL;
    pthread_mutex_unlock(&st->inject_mutex);

    while (head) {
        struct inject_event *ev = head;
        head = head->next;
        /* Wayland input timestamps must use this compositor's CLOCK_MONOTONIC
         * time base.  Passing Android's KeyEvent/MotionEvent eventTime
         * (uptimeMillis, slightly off this clock) as the wl_keyboard key time
         * triggered a ~500 ms delayed redraw in Hyprland/Kitty; stamping at
         * dispatch keeps input prompt (~20 ms dispatch->visible). */
        ev->time_ms = now_ms();
        switch (ev->type) {
        case INJ_RESIZE:
            process_resize(st, ev->a, ev->b);
            break;
        case INJ_KEY:
            inject_key(st, (uint32_t)ev->a, ev->b != 0, (uint32_t)ev->time_ms);
            break;
        case INJ_TOUCH_DOWN:
            touch_down(st, ev->a, ev->x, ev->y, ev->time_ms);
            break;
        case INJ_TOUCH_MOVE:
            touch_move(st, ev->a, ev->x, ev->y, ev->time_ms);
            break;
        case INJ_TOUCH_UP:
            touch_up(st, ev->a, ev->x, ev->y, ev->time_ms);
            break;
        case INJ_TOUCH_CANCEL:
            touch_cancel(st, ev->time_ms);
            break;
        case INJ_REPAINT:
            repaint_last_frame(st);
            break;
        case INJ_STOP:
            wl_display_terminate(st->display);
            break;
        }
        free(ev);
    }
    wl_display_flush_clients(st->display);
    return 0;
}

/* ------------------------------------------------------------------------- */
/* Server thread                                                             */
/* ------------------------------------------------------------------------- */

static int create_listen_socket(const char *path) {
    int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC | SOCK_NONBLOCK, 0);
    if (fd < 0) {
        LOGE("socket failed: %s", strerror(errno));
        return -1;
    }
    struct sockaddr_un addr;
    memset(&addr, 0, sizeof(addr));
    addr.sun_family = AF_UNIX;
    if (strlen(path) >= sizeof(addr.sun_path)) {
        LOGE("socket path too long (%zu): %s", strlen(path), path);
        close(fd);
        return -1;
    }
    strcpy(addr.sun_path, path);
    unlink(path);
    if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0) {
        LOGE("bind %s failed: %s", path, strerror(errno));
        close(fd);
        return -1;
    }
    chmod(path, 0600);
    if (listen(fd, 16) != 0) {
        LOGE("listen failed: %s", strerror(errno));
        close(fd);
        unlink(path);
        return -1;
    }
    /* libwayland's wl_display_add_socket_fd accepts a non-blocking listening
     * socket; it manages the fd from here on. */
    return fd;
}

static void *server_thread_main(void *arg) {
    struct brazo_display *st = arg;
    bool ok = false;
    st->display = wl_display_create();
    if (!st->display) {
        LOGE("wl_display_create failed");
        goto done;
    }
    st->loop = wl_display_get_event_loop(st->display);
    wl_list_init(&st->surfaces);
    wl_list_init(&st->outputs);
    wl_list_init(&st->pointers);
    wl_list_init(&st->keyboards);
    wl_list_init(&st->touches);

    if (!wl_global_create(st->display, &wl_compositor_interface, 6, st,
                          bind_compositor) ||
        !wl_global_create(st->display, &wl_shm_interface, 1, st, bind_shm) ||
        !wl_global_create(st->display, &wl_seat_interface, 9, st, bind_seat) ||
        !wl_global_create(st->display, &xdg_wm_base_interface, 6, st,
                          bind_xdg_wm_base) ||
        !wl_global_create(st->display, &wl_output_interface, 4, st,
                          bind_output)) {
        LOGE("failed to create Wayland globals");
        goto done;
    }

    int sfd = create_listen_socket(st->socket_path);
    if (sfd < 0) goto done;
    if (wl_display_add_socket_fd(st->display, sfd) != 0) {
        LOGE("wl_display_add_socket_fd failed");
        close(sfd);
        goto done;
    }
    set_nonblock_cloexec(sfd);

    st->inject_source = wl_event_loop_add_fd(
        st->loop, st->inject_efd, WL_EVENT_READABLE, on_inject_fd, st);
    st->timer = wl_event_loop_add_timer(st->loop, on_present_timer, st);
    if (!st->inject_source || !st->timer) {
        LOGE("failed to add event loop sources");
        goto done;
    }
    st->next_frame_ms = now_ms();
    ok = true;
    LOGI("Wayland server listening at %s (output %dx%d @ %dHz)",
         st->socket_path, st->width, st->height, st->refresh_hz);

done:
    pthread_mutex_lock(&st->init_mutex);
    st->init_ok = ok;
    st->init_done = true;
    pthread_cond_broadcast(&st->init_cond);
    pthread_mutex_unlock(&st->init_mutex);
    if (!ok) return NULL;

    wl_display_run(st->display);

    LOGI("Wayland server loop exited");
    wl_display_destroy_clients(st->display);
    wl_display_destroy(st->display);
    st->display = NULL;
    unlink(st->socket_path);
    return NULL;
}

/* ------------------------------------------------------------------------- */
/* JNI bridge                                                                */
/* ------------------------------------------------------------------------- */

static struct brazo_display *ensure_state(JNIEnv *env, jstring socket_path,
                                          int width, int height,
                                          int refresh_hz) {
    (void)env;
    if (g_state) return g_state;
    struct brazo_display *st = calloc(1, sizeof(*st));
    if (!st) return NULL;
    const char *path = (*env)->GetStringUTFChars(env, socket_path, NULL);
    if (!path) {
        free(st);
        return NULL;
    }
    snprintf(st->socket_path, sizeof(st->socket_path), "%s", path);
    (*env)->ReleaseStringUTFChars(env, socket_path, path);
    st->width = width > 0 ? width : 1280;
    st->height = height > 0 ? height : 720;
    st->refresh_hz = refresh_hz > 0 ? refresh_hz : 60;
    st->inject_efd = eventfd(0, EFD_NONBLOCK | EFD_CLOEXEC);
    if (st->inject_efd < 0) {
        LOGE("eventfd failed: %s", strerror(errno));
        free(st);
        return NULL;
    }
    pthread_mutex_init(&st->inject_mutex, NULL);
    pthread_mutex_init(&st->window_mutex, NULL);
    pthread_mutex_init(&st->init_mutex, NULL);
    pthread_cond_init(&st->init_cond, NULL);
    g_state = st;
    return st;
}

JNIEXPORT jboolean JNICALL
Java_dev_fervflow_brazonative_DisplayServer_nativeStart(
    JNIEnv *env, jclass clazz, jstring socket_path, jint width, jint height,
    jint refresh_hz) {
    (void)clazz;
    struct brazo_display *st =
        ensure_state(env, socket_path, width, height, refresh_hz);
    if (!st) return JNI_FALSE;
    if (st->init_done) return st->init_ok ? JNI_TRUE : JNI_FALSE;
    if (pthread_create(&st->thread, NULL, server_thread_main, st) != 0) {
        LOGE("pthread_create failed");
        return JNI_FALSE;
    }
    pthread_mutex_lock(&st->init_mutex);
    while (!st->init_done)
        pthread_cond_wait(&st->init_cond, &st->init_mutex);
    bool ok = st->init_ok;
    pthread_mutex_unlock(&st->init_mutex);
    return ok ? JNI_TRUE : JNI_FALSE;
}

JNIEXPORT void JNICALL
Java_dev_fervflow_brazonative_DisplayServer_nativeStop(JNIEnv *env, jclass clazz) {
    (void)env;
    (void)clazz;
    struct brazo_display *st = g_state;
    if (!st) return;
    if (st->init_ok) {
        struct inject_event *ev = calloc(1, sizeof(*ev));
        if (ev) {
            ev->type = INJ_STOP;
            enqueue_inject(st, ev);
        }
        pthread_join(st->thread, NULL);
    }
    pthread_mutex_lock(&st->window_mutex);
    if (st->window) {
        ANativeWindow_release(st->window);
        st->window = NULL;
    }
    pthread_mutex_unlock(&st->window_mutex);
    close(st->inject_efd);
    pthread_mutex_destroy(&st->inject_mutex);
    pthread_mutex_destroy(&st->window_mutex);
    pthread_mutex_destroy(&st->init_mutex);
    pthread_cond_destroy(&st->init_cond);
    struct inject_event *ev = st->inject_head;
    while (ev) {
        struct inject_event *next = ev->next;
        free(ev);
        ev = next;
    }
    free(st->last_frame);
    free(st);
    g_state = NULL;
}

JNIEXPORT jboolean JNICALL
Java_dev_fervflow_brazonative_DisplayServer_nativeAttachSurface(
    JNIEnv *env, jclass clazz, jobject surface, jint width, jint height) {
    (void)clazz;
    struct brazo_display *st = g_state;
    if (!st || !surface) return JNI_FALSE;
    ANativeWindow *window = ANativeWindow_fromSurface(env, surface);
    if (!window) {
        LOGE("ANativeWindow_fromSurface failed");
        return JNI_FALSE;
    }
    pthread_mutex_lock(&st->window_mutex);
    if (st->window) ANativeWindow_release(st->window);
    st->window = window;
    st->win_width = 0;
    st->win_height = 0;
    if (width > 0 && height > 0)
        ANativeWindow_setBuffersGeometry(window, width, height,
                                         ANATIVE_WINDOW_FORMAT_RGBA_8888);
    st->win_width = width;
    st->win_height = height;
    pthread_mutex_unlock(&st->window_mutex);
    struct inject_event *ev = calloc(1, sizeof(*ev));
    if (ev) {
        ev->type = INJ_REPAINT;
        enqueue_inject(st, ev);
    }
    LOGI("attached SurfaceView surface %dx%d", width, height);
    return JNI_TRUE;
}

JNIEXPORT void JNICALL
Java_dev_fervflow_brazonative_DisplayServer_nativeDetachSurface(
    JNIEnv *env, jclass clazz) {
    (void)env;
    (void)clazz;
    struct brazo_display *st = g_state;
    if (!st) return;
    pthread_mutex_lock(&st->window_mutex);
    if (st->window) {
        ANativeWindow_release(st->window);
        st->window = NULL;
    }
    st->win_width = 0;
    st->win_height = 0;
    pthread_mutex_unlock(&st->window_mutex);
    LOGI("detached SurfaceView surface");
}

JNIEXPORT void JNICALL
Java_dev_fervflow_brazonative_DisplayServer_nativeResize(
    JNIEnv *env, jclass clazz, jint width, jint height) {
    (void)env;
    (void)clazz;
    struct brazo_display *st = g_state;
    if (!st || width <= 0 || height <= 0) return;
    struct inject_event *ev = calloc(1, sizeof(*ev));
    if (!ev) return;
    ev->type = INJ_RESIZE;
    ev->a = width;
    ev->b = height;
    enqueue_inject(st, ev);
}

JNIEXPORT void JNICALL
Java_dev_fervflow_brazonative_DisplayServer_nativeKey(
    JNIEnv *env, jclass clazz, jint evdev, jboolean pressed, jlong time_ms) {
    (void)env;
    (void)clazz;
    struct brazo_display *st = g_state;
    if (!st) return;
    struct inject_event *ev = calloc(1, sizeof(*ev));
    if (!ev) return;
    ev->type = INJ_KEY;
    ev->a = evdev;
    ev->b = pressed ? 1 : 0;
    ev->time_ms = time_ms;
    enqueue_inject(st, ev);
}

JNIEXPORT void JNICALL
Java_dev_fervflow_brazonative_DisplayServer_nativeTouchDown(
    JNIEnv *env, jclass clazz, jint id, jfloat x, jfloat y, jlong time_ms) {
    (void)env;
    (void)clazz;
    struct brazo_display *st = g_state;
    if (!st) return;
    struct inject_event *ev = calloc(1, sizeof(*ev));
    if (!ev) return;
    ev->type = INJ_TOUCH_DOWN;
    ev->a = id;
    ev->x = x;
    ev->y = y;
    ev->time_ms = time_ms;
    enqueue_inject(st, ev);
}

JNIEXPORT void JNICALL
Java_dev_fervflow_brazonative_DisplayServer_nativeTouchMove(
    JNIEnv *env, jclass clazz, jint id, jfloat x, jfloat y, jlong time_ms) {
    (void)env;
    (void)clazz;
    struct brazo_display *st = g_state;
    if (!st) return;
    struct inject_event *ev = calloc(1, sizeof(*ev));
    if (!ev) return;
    ev->type = INJ_TOUCH_MOVE;
    ev->a = id;
    ev->x = x;
    ev->y = y;
    ev->time_ms = time_ms;
    enqueue_inject(st, ev);
}

JNIEXPORT void JNICALL
Java_dev_fervflow_brazonative_DisplayServer_nativeTouchUp(
    JNIEnv *env, jclass clazz, jint id, jfloat x, jfloat y, jlong time_ms) {
    (void)env;
    (void)clazz;
    struct brazo_display *st = g_state;
    if (!st) return;
    struct inject_event *ev = calloc(1, sizeof(*ev));
    if (!ev) return;
    ev->type = INJ_TOUCH_UP;
    ev->a = id;
    ev->x = x;
    ev->y = y;
    ev->time_ms = time_ms;
    enqueue_inject(st, ev);
}

JNIEXPORT void JNICALL
Java_dev_fervflow_brazonative_DisplayServer_nativeTouchCancel(
    JNIEnv *env, jclass clazz, jlong time_ms) {
    (void)env;
    (void)clazz;
    struct brazo_display *st = g_state;
    if (!st) return;
    struct inject_event *ev = calloc(1, sizeof(*ev));
    if (!ev) return;
    ev->type = INJ_TOUCH_CANCEL;
    ev->time_ms = time_ms;
    enqueue_inject(st, ev);
}
