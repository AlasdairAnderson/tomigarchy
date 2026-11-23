#include <wayland-client.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include "virtual-pointer.h"
static struct zwlr_virtual_pointer_manager_v1 *manager;
static void add(void *data, struct wl_registry *registry, uint32_t name, const char *interface, uint32_t version) {
    if (!strcmp(interface, "zwlr_virtual_pointer_manager_v1"))
        manager = wl_registry_bind(registry, name, &zwlr_virtual_pointer_manager_v1_interface, version > 2 ? 2 : version);
}
static void remove_global(void *data, struct wl_registry *registry, uint32_t name) {}
static const struct wl_registry_listener listener = {add, remove_global};
int main(int argc, char **argv) {
    if (argc < 3) { fprintf(stderr,"usage: pointer X Y [click]\n"); return 2; }
    struct wl_display *display = wl_display_connect(NULL);
    if (!display) { perror("Wayland connect"); return 1; }
    struct wl_registry *registry = wl_display_get_registry(display);
    wl_registry_add_listener(registry, &listener, NULL);
    wl_display_roundtrip(display);
    if (!manager) { fprintf(stderr,"No virtual pointer protocol\n"); return 1; }
    struct zwlr_virtual_pointer_v1 *pointer = zwlr_virtual_pointer_manager_v1_create_virtual_pointer(manager, NULL);
    struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t);
    uint32_t now = t.tv_sec * 1000 + t.tv_nsec / 1000000;
    zwlr_virtual_pointer_v1_motion_absolute(pointer, now, atoi(argv[1]), atoi(argv[2]), 2560, 800);
    zwlr_virtual_pointer_v1_frame(pointer);
    wl_display_roundtrip(display); usleep(100000);
    if (argc > 3) {
        zwlr_virtual_pointer_v1_button(pointer, now+100, 0x110, WL_POINTER_BUTTON_STATE_PRESSED);
        zwlr_virtual_pointer_v1_frame(pointer);
        wl_display_roundtrip(display); usleep(70000);
        zwlr_virtual_pointer_v1_button(pointer, now+170, 0x110, WL_POINTER_BUTTON_STATE_RELEASED);
        zwlr_virtual_pointer_v1_frame(pointer);
        wl_display_roundtrip(display); usleep(100000);
    }
    zwlr_virtual_pointer_v1_destroy(pointer);
    wl_display_roundtrip(display); wl_display_disconnect(display); return 0;
}
