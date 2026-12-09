/* A minimal Wayland client for testing ishwl's pointer input without GTK.
 * Maps one xdg_toplevel with a plain shm buffer and prints every pointer event it
 * receives, one per line, so a driver can assert what the compositor delivered:
 *   enter SX SY | motion SX SY | button CODE pressed|released | axis ... | leave
 * Build in the guest (same recipe as dnd-test.c):
 *   wayland-scanner client-header $XDG xdg-shell-client.h
 *   wayland-scanner private-code $XDG xdg-shell.c
 *   cc -o pointer-test tools/pointer-test.c xdg-shell.c -I. $(pkg-config --cflags --libs wayland-client) */
#define _GNU_SOURCE
#include <stdarg.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>
#include <wayland-client.h>
#include "xdg-shell-client.h"

static struct wl_compositor *compositor;
static struct wl_shm *shm;
static struct xdg_wm_base *wm_base;
static struct wl_seat *seat;
static struct wl_surface *surface;
static struct wl_buffer *buffer;
static struct wl_subcompositor *subcompositor;
static struct wl_surface *child;
static bool configured;
/* "plain" (one surface) or "subsurface": content in a subsurface with an empty input
 * region on the parent, the shape GTK and Firefox actually use. compositor.c calls that
 * case out by name, and surface_at has to recurse into the child to find the hit. */
static const char *mode = "plain";

#define W 400
#define H 300

static void say(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
static void say(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    vprintf(fmt, ap);
    va_end(ap);
    putchar('\n');
    fflush(stdout);
}

/* --- pointer: the whole point of this tool --- */

static void p_enter(void *d, struct wl_pointer *p, uint32_t serial, struct wl_surface *s,
                    wl_fixed_t sx, wl_fixed_t sy) {
    say("enter %.1f %.1f", wl_fixed_to_double(sx), wl_fixed_to_double(sy));
}
static void p_leave(void *d, struct wl_pointer *p, uint32_t serial, struct wl_surface *s) {
    say("leave");
}
static void p_motion(void *d, struct wl_pointer *p, uint32_t t, wl_fixed_t sx, wl_fixed_t sy) {
    say("motion %.1f %.1f", wl_fixed_to_double(sx), wl_fixed_to_double(sy));
}
static void p_button(void *d, struct wl_pointer *p, uint32_t serial, uint32_t t,
                     uint32_t button, uint32_t state) {
    say("button %u %s", button, state == WL_POINTER_BUTTON_STATE_PRESSED ? "pressed" : "released");
}
static void p_axis(void *d, struct wl_pointer *p, uint32_t t, uint32_t axis, wl_fixed_t value) {
    say("axis %u %.1f", axis, wl_fixed_to_double(value));
}
static void p_frame(void *d, struct wl_pointer *p) { say("frame"); }
static void p_axis_source(void *d, struct wl_pointer *p, uint32_t s) {}
static void p_axis_stop(void *d, struct wl_pointer *p, uint32_t t, uint32_t axis) { say("axis_stop"); }
static void p_axis_discrete(void *d, struct wl_pointer *p, uint32_t axis, int32_t v) {}
static void p_axis_value120(void *d, struct wl_pointer *p, uint32_t axis, int32_t v) {}
static void p_axis_relative_direction(void *d, struct wl_pointer *p, uint32_t axis, uint32_t dir) {}

static const struct wl_pointer_listener pointer_listener = {
    p_enter, p_leave, p_motion, p_button, p_axis, p_frame,
    p_axis_source, p_axis_stop, p_axis_discrete, p_axis_value120, p_axis_relative_direction,
};

/* --- seat --- */

static void seat_caps(void *d, struct wl_seat *s, uint32_t caps) {
    say("caps%s%s", caps & WL_SEAT_CAPABILITY_POINTER ? " pointer" : "",
        caps & WL_SEAT_CAPABILITY_KEYBOARD ? " keyboard" : "");
    if (caps & WL_SEAT_CAPABILITY_POINTER)
        wl_pointer_add_listener(wl_seat_get_pointer(s), &pointer_listener, NULL);
}
static void seat_name(void *d, struct wl_seat *s, const char *name) {}
static const struct wl_seat_listener seat_listener = {seat_caps, seat_name};

/* --- xdg --- */

static void ping(void *d, struct xdg_wm_base *b, uint32_t serial) { xdg_wm_base_pong(b, serial); }
static const struct xdg_wm_base_listener wm_base_listener = {ping};

static void surface_configure(void *d, struct xdg_surface *xs, uint32_t serial) {
    xdg_surface_ack_configure(xs, serial);
    wl_surface_attach(surface, buffer, 0, 0);
    wl_surface_damage(surface, 0, 0, W, H);
    wl_surface_commit(surface);
    if (!configured) { configured = true; say("mapped"); }
}
static const struct xdg_surface_listener xdg_surface_listener = {surface_configure};

static void top_configure(void *d, struct xdg_toplevel *t, int32_t w, int32_t h, struct wl_array *a) {}
static void top_close(void *d, struct xdg_toplevel *t) { exit(0); }
static const struct xdg_toplevel_listener toplevel_listener = {top_configure, top_close};

/* --- registry --- */

static void global(void *d, struct wl_registry *r, uint32_t name, const char *iface, uint32_t ver) {
    if (!strcmp(iface, wl_compositor_interface.name))
        compositor = wl_registry_bind(r, name, &wl_compositor_interface, 4);
    else if (!strcmp(iface, wl_shm_interface.name))
        shm = wl_registry_bind(r, name, &wl_shm_interface, 1);
    else if (!strcmp(iface, xdg_wm_base_interface.name))
        wm_base = wl_registry_bind(r, name, &xdg_wm_base_interface, 1);
    else if (!strcmp(iface, wl_subcompositor_interface.name))
        subcompositor = wl_registry_bind(r, name, &wl_subcompositor_interface, 1);
    else if (!strcmp(iface, wl_seat_interface.name))
        seat = wl_registry_bind(r, name, &wl_seat_interface, ver < 5 ? ver : 5);
}
static void global_remove(void *d, struct wl_registry *r, uint32_t name) {}
static const struct wl_registry_listener registry_listener = {global, global_remove};

int main(int argc, char **argv) {
    if (argc > 1) mode = argv[1];
    struct wl_display *display = wl_display_connect(NULL);
    if (!display) { say("error no display"); return 1; }
    struct wl_registry *registry = wl_display_get_registry(display);
    wl_registry_add_listener(registry, &registry_listener, NULL);
    wl_display_roundtrip(display);
    if (!compositor || !shm || !wm_base) { say("error missing globals"); return 1; }
    if (seat) wl_seat_add_listener(seat, &seat_listener, NULL);

    int stride = W * 4, size = stride * H;
    int fd = memfd_create("pointer-test", 0);
    if (fd < 0 || ftruncate(fd, size) < 0) { say("error no buffer"); return 1; }
    uint32_t *px = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    for (int i = 0; i < W * H; i++) px[i] = 0xff303030;
    struct wl_shm_pool *pool = wl_shm_create_pool(shm, fd, size);
    buffer = wl_shm_pool_create_buffer(pool, 0, W, H, stride, WL_SHM_FORMAT_ARGB8888);

    xdg_wm_base_add_listener(wm_base, &wm_base_listener, NULL);
    surface = wl_compositor_create_surface(compositor);
    struct xdg_surface *xs = xdg_wm_base_get_xdg_surface(wm_base, surface);
    xdg_surface_add_listener(xs, &xdg_surface_listener, NULL);
    struct xdg_toplevel *top = xdg_surface_get_toplevel(xs);
    xdg_toplevel_add_listener(top, &toplevel_listener, NULL);
    xdg_toplevel_set_title(top, "pointer-test");
    xdg_toplevel_set_app_id(top, "pointer-test");
    if (!strcmp(mode, "subsurface")) {
        if (!subcompositor) { say("error no subcompositor"); return 1; }
        /* Parent takes no input at all; every click has to be resolved on the child. */
        struct wl_region *empty = wl_compositor_create_region(compositor);
        wl_surface_set_input_region(surface, empty);
        wl_region_destroy(empty);
        child = wl_compositor_create_surface(compositor);
        struct wl_subsurface *sub =
            wl_subcompositor_get_subsurface(subcompositor, child, surface);
        wl_subsurface_set_desync(sub);
        wl_subsurface_set_position(sub, 0, 0);
        wl_surface_attach(child, buffer, 0, 0);
        wl_surface_damage(child, 0, 0, W, H);
        wl_surface_commit(child);
        say("subsurface");
    }
    wl_surface_commit(surface);

    while (wl_display_dispatch(display) != -1) {}
    return 0;
}
