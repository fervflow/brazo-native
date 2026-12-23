// SPDX-License-Identifier: GPL-3.0-only
// Gate 4 ScreenCast portal handshake probe.
// Runs CreateSession -> SelectSources(types=monitor) -> Start -> Close from a
// single D-Bus connection (portal sessions are bound to the caller unique name)
// and prints the returned stream node ids/properties.
#include <gio/gio.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

typedef struct {
    GMainLoop *loop;
    gboolean got;
    guint32 response;
    GVariant *results;
} Waiter;

static void on_response(GDBusConnection *conn, const gchar *sender,
                        const gchar *object_path, const gchar *interface,
                        const gchar *signal, GVariant *params,
                        gpointer user_data) {
    (void)conn; (void)sender; (void)object_path; (void)interface; (void)signal;
    Waiter *w = user_data;
    if (w->got)
        return;
    g_variant_get(params, "(u@a{sv})", &w->response, &w->results);
    w->got = TRUE;
    g_main_loop_quit(w->loop);
}

static gboolean on_timeout(gpointer user_data) {
    Waiter *w = user_data;
    if (!w->got)
        g_main_loop_quit(w->loop);
    return G_SOURCE_REMOVE;
}

static gchar *request_path_for(GDBusConnection *conn, const char *token) {
    const char *unique = g_dbus_connection_get_unique_name(conn);
    GString *s = g_string_new("/org/freedesktop/portal/desktop/request/");
    for (const char *p = unique; *p; p++) {
        if (*p == ':')
            continue;
        g_string_append_c(s, *p == '.' ? '_' : *p);
    }
    g_string_append_c(s, '/');
    g_string_append(s, token);
    return g_string_free(s, FALSE);
}

static GVariant *make_dict(const char *handle_token, guint32 types,
                           gboolean multiple, const char *session_token) {
    GVariantBuilder b;
    g_variant_builder_init(&b, G_VARIANT_TYPE_VARDICT);
    if (handle_token)
        g_variant_builder_add(&b, "{sv}", "handle_token",
                              g_variant_new_string(handle_token));
    if (session_token)
        g_variant_builder_add(&b, "{sv}", "session_handle_token",
                              g_variant_new_string(session_token));
    g_variant_builder_add(&b, "{sv}", "types", g_variant_new_uint32(types));
    g_variant_builder_add(&b, "{sv}", "multiple", g_variant_new_boolean(multiple));
    return g_variant_builder_end(&b);
}

static gboolean portal_request(GDBusConnection *conn, const char *method,
                               const char *token, GVariant *params,
                               guint32 *out_response, GVariant **out_results,
                               GError **error) {
    gchar *req_path = request_path_for(conn, token);
    Waiter w = { g_main_loop_new(NULL, FALSE), FALSE, 0, NULL };
    guint sub = g_dbus_connection_signal_subscribe(
        conn, "org.freedesktop.portal.Desktop", "org.freedesktop.portal.Request",
        "Response", req_path, NULL, G_DBUS_SIGNAL_FLAGS_NONE, on_response, &w, NULL);
    GVariant *reply = g_dbus_connection_call_sync(
        conn, "org.freedesktop.portal.Desktop", "/org/freedesktop/portal/desktop",
        "org.freedesktop.portal.ScreenCast", method, params,
        G_VARIANT_TYPE("(o)"), G_DBUS_CALL_FLAGS_NONE, 30000, NULL, error);
    gboolean ok = FALSE;
    if (reply) {
        const gchar *returned = NULL;
        g_variant_get(reply, "(&o)", &returned);
        if (returned && strcmp(returned, req_path) != 0)
            fprintf(stderr, "request_path_mismatch=%s expected=%s\n", returned, req_path);
        g_variant_unref(reply);
        guint timeout = g_timeout_add_seconds(30, on_timeout, &w);
        g_main_loop_run(w.loop);
        g_source_remove(timeout);
        if (w.got) {
            *out_response = w.response;
            *out_results = w.results;
            ok = TRUE;
        } else if (error && !*error) {
            g_set_error(error, G_IO_ERROR, G_IO_ERROR_TIMED_OUT,
                        "portal response timeout for %s", method);
        }
    }
    g_dbus_connection_signal_unsubscribe(conn, sub);
    g_main_loop_unref(w.loop);
    g_free(req_path);
    return ok;
}

int main(void) {
    GError *error = NULL;
    GDBusConnection *conn = g_bus_get_sync(G_BUS_TYPE_SESSION, NULL, &error);
    if (!conn) {
        fprintf(stderr, "dbus_connect_failed=%s\n", error->message);
        return 1;
    }
    pid_t pid = getpid();
    char t1[64], t2[64], t3[64], st[64];
    snprintf(t1, sizeof(t1), "g4probe%dp1", (int)pid);
    snprintf(t2, sizeof(t2), "g4probe%dp2", (int)pid);
    snprintf(t3, sizeof(t3), "g4probe%dp3", (int)pid);
    snprintf(st, sizeof(st), "g4probes%d", (int)pid);

    guint32 resp = 99;
    GVariant *results = NULL;
    GVariant *opts = make_dict(t1, 0, FALSE, st);
    GVariant *params = g_variant_new("(@a{sv})", opts);
    if (!portal_request(conn, "CreateSession", t1, params, &resp, &results, &error)) {
        fprintf(stderr, "create_failed=%s\n", error ? error->message : "unknown");
        return 1;
    }
    printf("create_response=%u\n", resp);
    if (resp != 0 || !results) {
        fprintf(stderr, "create_refused\n");
        return 1;
    }
    GVariant *session_var = g_variant_lookup_value(results, "session_handle", NULL);
    if (!session_var) {
        fprintf(stderr, "create_no_session\n");
        return 1;
    }
    const gchar *session = g_variant_get_string(session_var, NULL);
    gchar *session_copy = g_strdup(session);
    printf("session=%s\n", session_copy);
    g_variant_unref(session_var);
    g_variant_unref(results);
    results = NULL;

    opts = make_dict(t2, 1, FALSE, NULL);
    params = g_variant_new("(o@a{sv})", session_copy, opts);
    if (!portal_request(conn, "SelectSources", t2, params, &resp, &results, &error)) {
        fprintf(stderr, "select_failed=%s\n", error ? error->message : "unknown");
        return 1;
    }
    printf("select_response=%u\n", resp);
    if (results)
        g_variant_unref(results);
    results = NULL;
    if (resp != 0) {
        fprintf(stderr, "select_refused\n");
        return 1;
    }

    opts = make_dict(t3, 0, FALSE, NULL);
    params = g_variant_new("(os@a{sv})", session_copy, "", opts);
    if (!portal_request(conn, "Start", t3, params, &resp, &results, &error)) {
        fprintf(stderr, "start_failed=%s\n", error ? error->message : "unknown");
        return 1;
    }
    printf("start_response=%u\n", resp);
    gboolean ok = resp == 0;
    if (results) {
        GVariant *streams = g_variant_lookup_value(
            results, "streams", G_VARIANT_TYPE("a(ua{sv})"));
        if (streams) {
            gsize n = g_variant_n_children(streams);
            printf("streams=%zu\n", n);
            if (n == 0)
                ok = FALSE;
            for (gsize i = 0; i < n; i++) {
                guint32 node = 0;
                GVariant *props = NULL;
                g_variant_get_child(streams, i, "(u@a{sv})", &node, &props);
                printf("stream%zu_node=%u\n", i, node);
                GVariant *size = g_variant_lookup_value(props, "size", NULL);
                if (size) {
                    gint32 w = 0, h = 0;
                    g_variant_get(size, "(ii)", &w, &h);
                    printf("stream%zu_size=%dx%d\n", i, w, h);
                    g_variant_unref(size);
                }
                if (props)
                    g_variant_unref(props);
            }
            g_variant_unref(streams);
        } else {
            printf("streams=0\n");
            ok = FALSE;
        }
        g_variant_unref(results);
    } else {
        ok = FALSE;
    }

    GError *close_err = NULL;
    GVariant *close_reply = g_dbus_connection_call_sync(
        conn, "org.freedesktop.portal.Desktop", session_copy,
        "org.freedesktop.portal.Session", "Close", NULL, NULL,
        G_DBUS_CALL_FLAGS_NONE, 10000, NULL, &close_err);
    if (close_reply)
        g_variant_unref(close_reply);
    if (close_err) {
        printf("close_error=%s\n", close_err->message);
        g_error_free(close_err);
    } else {
        printf("close=ok\n");
    }
    g_free(session_copy);
    g_object_unref(conn);
    if (ok)
        printf("SCREENCAST_OK\n");
    return ok ? 0 : 1;
}
