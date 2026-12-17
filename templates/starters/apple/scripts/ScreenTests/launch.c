// Loads the app's test bundle into a process with no simulator booted, and draws the app's screens there in one look.
// The arguments are the bundle's binary, the folder for the pictures, the device, and the number of the look. See
// AppTests/ScreenDrawing.swift.
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>

int main(int count, char **arguments) {
    if (count != 5) { fprintf(stderr, "usage: launch TEST_BUNDLE FOLDER DEVICE LOOK\n"); return 2; }
    void *bundle = dlopen(arguments[1], RTLD_NOW);
    void (*draw)(const char *, const char *, int) = bundle ? (void (*)(const char *, const char *, int))dlsym(bundle, "draw_screens") : NULL;
    if (!draw) { fprintf(stderr, "NOT DRAWN: %s\n", dlerror()); return 1; }
    void (*ask_for_screens)(void) = (void (*)(void))dlsym(RTLD_DEFAULT, "ask_for_screens");  // no_display.c
    if (ask_for_screens) ask_for_screens();
    draw(arguments[2], arguments[3], atoi(arguments[4]));
    return 1;  // draw_screens ends the process itself, with its own status.
}
