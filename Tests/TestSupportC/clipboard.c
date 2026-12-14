// The clipboard a test copies to is its process's own, never the Mac's: test processes run side by side
// (scripts/test-bundles.sh), and one's copy would be what another pastes; a run on someone's Mac leaves what they
// copied alone. Only where AppKit is loaded. Limit: a copy WebKit itself makes goes to the Mac's, by its name.
#include <CoreFoundation/CoreFoundation.h>
#include <objc/message.h>
#include <objc/runtime.h>
#include <unistd.h>

static CFStringRef name;

static id own(id self, SEL cmd) {
    return ((id (*)(id, SEL, CFStringRef))objc_msgSend)(self, sel_registerName("pasteboardWithName:"), name);
}

__attribute__((constructor)) static void kelp_own_clipboard(void) {
    Class pasteboard = objc_getClass("NSPasteboard");
    if (!pasteboard) return;
    name = CFStringCreateWithFormat(NULL, NULL, CFSTR("dev.kelp.tests.%d"), (int)getpid());
    method_setImplementation(class_getClassMethod(pasteboard, sel_registerName("generalPasteboard")), (IMP)own);
}
