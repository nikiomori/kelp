// The keychain a test writes to is its process's own, kept in memory, never the user's: each write to the login
// keychain writes that whole file again (over a second once earlier runs had left 22,000 items in it), and a test that
// ended midway left its items there for good. The linker takes these four for the code built into a test bundle, before
// those of Security.framework. Only what Kelp asks of them is here: generic passwords, by service and account.
// A service that ends in ".real" goes to the user's keychain, for the one test that holds these to it.
// Limit: a program a test starts (kelpd, kelp) has the real one, under the tests' own service name.
#include <CoreFoundation/CoreFoundation.h>
#include <Security/Security.h>
#include <dlfcn.h>
#include <pthread.h>

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static CFMutableArrayRef items;   // each a dictionary of its attributes and its data

static int is_real(CFDictionaryRef query) {
    CFStringRef service = CFDictionaryGetValue(query, kSecAttrService);
    return service && CFStringHasSuffix(service, CFSTR(".real"));
}
#define REAL(name) ((typeof(&name))dlsym(RTLD_NEXT, #name))

static int asks(CFDictionaryRef query, CFStringRef key) {
    CFTypeRef value = CFDictionaryGetValue(query, key);
    return value && CFEqual(value, kCFBooleanTrue);
}
static int wants_all(CFDictionaryRef query) {
    CFTypeRef limit = CFDictionaryGetValue(query, kSecMatchLimit);
    return limit && CFEqual(limit, kSecMatchLimitAll);
}
static int matches(CFDictionaryRef item, CFDictionaryRef query) {
    CFStringRef keys[] = {kSecClass, kSecAttrService, kSecAttrAccount};
    for (int i = 0; i < 3; i++) {
        CFTypeRef wanted = CFDictionaryGetValue(query, keys[i]), has = CFDictionaryGetValue(item, keys[i]);
        if (wanted && !(has && CFEqual(wanted, has))) return 0;
    }
    return 1;
}
/// The index of the next item from `at` on that `query` names, or -1.
static CFIndex next(CFDictionaryRef query, CFIndex at) {
    for (; items && at < CFArrayGetCount(items); at++)
        if (matches(CFArrayGetValueAtIndex(items, at), query)) return at;
    return -1;
}
static void take(const void *key, const void *value, void *item) { CFDictionarySetValue(item, key, value); }
static void stamp(CFMutableDictionaryRef item, CFStringRef key) {
    CFDateRef now = CFDateCreate(NULL, CFAbsoluteTimeGetCurrent());
    CFDictionarySetValue(item, key, now);
    CFRelease(now);
}
/// What `query` asks to be given of `item`: its data, or its attributes (with the data, if it asks for both).
static CFTypeRef given(CFDictionaryRef item, CFDictionaryRef query) {
    if (!asks(query, kSecReturnAttributes)) return CFRetain(CFDictionaryGetValue(item, kSecValueData));
    CFMutableDictionaryRef copy = CFDictionaryCreateMutableCopy(NULL, 0, item);
    if (!asks(query, kSecReturnData)) CFDictionaryRemoveValue(copy, kSecValueData);
    return copy;
}

OSStatus SecItemAdd(CFDictionaryRef fields, CFTypeRef *result) {
    if (is_real(fields)) return REAL(SecItemAdd)(fields, result);
    pthread_mutex_lock(&lock);
    if (!items) items = CFArrayCreateMutable(NULL, 0, &kCFTypeArrayCallBacks);
    OSStatus status = next(fields, 0) < 0 ? errSecSuccess : errSecDuplicateItem;
    if (status == errSecSuccess) {
        CFMutableDictionaryRef item = CFDictionaryCreateMutableCopy(NULL, 0, fields);
        stamp(item, kSecAttrCreationDate);
        stamp(item, kSecAttrModificationDate);
        CFArrayAppendValue(items, item);
        CFRelease(item);
    }
    pthread_mutex_unlock(&lock);
    return status;
}

OSStatus SecItemUpdate(CFDictionaryRef query, CFDictionaryRef fields) {
    if (is_real(query)) return REAL(SecItemUpdate)(query, fields);
    pthread_mutex_lock(&lock);
    OSStatus status = errSecItemNotFound;
    for (CFIndex i = next(query, 0); i >= 0; i = next(query, i + 1)) {
        CFMutableDictionaryRef item = (CFMutableDictionaryRef)CFArrayGetValueAtIndex(items, i);
        CFDictionaryApplyFunction(fields, take, item);
        stamp(item, kSecAttrModificationDate);
        status = errSecSuccess;
    }
    pthread_mutex_unlock(&lock);
    return status;
}

OSStatus SecItemCopyMatching(CFDictionaryRef query, CFTypeRef *result) {
    if (is_real(query)) return REAL(SecItemCopyMatching)(query, result);
    pthread_mutex_lock(&lock);
    CFIndex i = next(query, 0);
    OSStatus status = i < 0 ? errSecItemNotFound : errSecSuccess;
    if (status == errSecSuccess && result) {
        if (wants_all(query)) {
            CFMutableArrayRef all = CFArrayCreateMutable(NULL, 0, &kCFTypeArrayCallBacks);
            for (; i >= 0; i = next(query, i + 1)) {
                CFTypeRef one = given(CFArrayGetValueAtIndex(items, i), query);
                CFArrayAppendValue(all, one);
                CFRelease(one);
            }
            *result = all;
        } else {
            *result = given(CFArrayGetValueAtIndex(items, i), query);
        }
    }
    pthread_mutex_unlock(&lock);
    return status;
}

OSStatus SecItemDelete(CFDictionaryRef query) {
    if (is_real(query)) return REAL(SecItemDelete)(query);
    pthread_mutex_lock(&lock);
    OSStatus status = errSecItemNotFound;
    // As the login keychain does: one of them, unless the query says all.
    for (CFIndex i = next(query, 0); i >= 0; i = wants_all(query) ? next(query, i) : -1) {
        CFArrayRemoveValueAtIndex(items, i);
        status = errSecSuccess;
    }
    pthread_mutex_unlock(&lock);
    return status;
}
