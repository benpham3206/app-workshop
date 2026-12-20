// With no simulator booted there is no display. The first time UIKit asks for its screens, QuartzCore asks again and
// again for five seconds before it goes on without one (Xcode 27.3, iOS 27.2, seen 2026-12-15). `ask_for_screens` asks
// that question once, first, while a sleep here returns at once and moves the clock on by the time it did not sleep. So
// the five seconds pass in none. Then both functions are the system's own again. They belong to this process alone.
#include <mach/mach_time.h>
#include <objc/message.h>
#include <objc/runtime.h>
#include <stdatomic.h>
#include <unistd.h>

static _Atomic int asking;
static _Atomic uint64_t skipped;

static int sleep_or_skip(useconds_t time) {
    if (!atomic_load(&asking)) return usleep(time);
    mach_timebase_info_data_t base;
    mach_timebase_info(&base);
    atomic_fetch_add(&skipped, (uint64_t)time * 1000 * base.denom / base.numer);
    return 0;
}

static uint64_t now(void) { return mach_continuous_time() + atomic_load(&skipped); }

__attribute__((used, section("__DATA,__interpose"))) static const struct { const void *with, *replace; } parts[] = {
    { (const void *)sleep_or_skip, (const void *)usleep },
    { (const void *)now, (const void *)mach_continuous_time },
};

__attribute__((visibility("default"))) void ask_for_screens(void) {
    Class screen = objc_getClass("UIScreen");
    if (!screen) return;
    atomic_store(&asking, 1);
    ((id(*)(Class, SEL))objc_msgSend)(screen, sel_registerName("mainScreen"));
    atomic_store(&asking, 0);
    atomic_store(&skipped, 0);
}
