// MultitouchSupport has no public header. The declarations below come from:
//   https://github.com/calftrail/Touch/blob/master/TouchSynthesis/MultitouchSupport.h
//   https://github.com/INRIA/libpointing/blob/master/pointing/input/osx/osxPrivateMultitouchSupport.h
//   https://github.com/Kyome22/OpenMultitouchSupport (OpenMTInternal.h)
// and were compared with the macOS 27.3 arm64e framework using
// `dyld_info -disassemble`. That confirmed the function arguments, the 96-byte
// record, the 32-record limit, the state and position offsets, and the
// zero-count frame sent after the last contact. The axis directions come from
// https://github.com/jsluvdog/rim (MultitouchSupportBridge.swift).

#include "TrackpadBridge.h"

#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <math.h>
#include <pthread.h>
#include <stdbool.h>
#include <stddef.h>

typedef CFTypeRef MTDeviceRef;

typedef struct { float x, y; } MTPoint;
typedef struct { MTPoint position, velocity; } MTVector;

enum { MTStateMakeTouch = 3, MTStateTouching = 4, MTStateLast = 7 };
enum { kMaxTouches = 32 };

typedef struct {
    int32_t frame;
    double timestamp;
    int32_t pathIndex;
    int32_t state;
    int32_t fingerID;
    int32_t handID;
    MTVector normalized;
    float size;
    int32_t zero1;
    float angle, majorAxis, minorAxis;
    MTVector absolute;
    int32_t zero2, zero3;
    float density;
} MTTouch;

_Static_assert(sizeof(MTTouch) == 0x60, "MTTouch size");
_Static_assert(offsetof(MTTouch, state) == 0x14, "MTTouch state offset");
_Static_assert(offsetof(MTTouch, normalized) == 0x20, "MTTouch position offset");

typedef void (*MTFrameCallback)(MTDeviceRef, const MTTouch *, int32_t count,
                                double timestamp, int32_t frame);

static struct {
    CFArrayRef (*createList)(void);
    MTDeviceRef (*createDefault)(void);
    bool (*isBuiltIn)(MTDeviceRef);
    bool (*registerCallback)(MTDeviceRef, MTFrameCallback);
    bool (*unregisterCallback)(MTDeviceRef, MTFrameCallback);
    int32_t (*start)(MTDeviceRef, int32_t mode);
    int32_t (*stop)(MTDeviceRef);
    // Optional: without these, there are just no ticks.
    int32_t (*getDeviceID)(MTDeviceRef, uint64_t *);
    CFTypeRef (*createActuator)(uint64_t deviceID);
    int32_t (*openActuator)(CFTypeRef);
    int32_t (*closeActuator)(CFTypeRef);
    int32_t (*actuate)(CFTypeRef, int32_t click, uint32_t, float, float);
} mt;

// Lock order: lifecycleLock, then deliveryLock. MTDeviceStop waits for the
// framework's callback thread, so never hold deliveryLock while calling it.
static pthread_mutex_t lifecycleLock = PTHREAD_MUTEX_INITIALIZER;
static MTDeviceRef openDevice;  // Owned. Guarded by lifecycleLock.
static CFTypeRef actuator;      // Owned. Guarded by lifecycleLock.

static pthread_mutex_t deliveryLock = PTHREAD_MUTEX_INITIALIZER;
static struct {
    MTDeviceRef device;  // Not owned; only compared.
    TEVFrameCallback callback;
    void *context;
} session;  // Guarded by deliveryLock.

static _Thread_local bool insideCallback;

static void setSession(MTDeviceRef device, TEVFrameCallback callback, void *context) {
    pthread_mutex_lock(&deliveryLock);
    session.device = device;
    session.callback = callback;
    session.context = context;
    pthread_mutex_unlock(&deliveryLock);
}

// Edge contacts may round slightly past the pad, so allow a little and clamp.
static bool normalize(float *value) {
    if (!isfinite(*value) || *value < -0.05f || *value > 1.05f) return false;
    *value = fminf(fmaxf(*value, 0.0f), 1.0f);
    return true;
}

// Returns the number of touching fingers, or -1 if the frame looks wrong.
static int32_t readFrame(const MTTouch *touches, int32_t count,
                         int32_t *contactID, float *x, float *y) {
    if (count < 0 || count > kMaxTouches || (count > 0 && !touches)) return -1;

    const MTTouch *finger = NULL;
    int32_t active = 0;
    for (int32_t i = 0; i < count; i++) {
        int32_t state = touches[i].state;
        if (state < 0 || state > MTStateLast) return -1;
        // Other states are hovering, lifting or gone.
        if (state == MTStateMakeTouch || state == MTStateTouching) {
            finger = &touches[i];
            active++;
        }
    }
    if (active != 1) return active;

    float px = finger->normalized.position.x;
    float py = finger->normalized.position.y;
    if (!normalize(&px) || !normalize(&py)) return -1;
    *contactID = finger->pathIndex;
    *x = px;
    *y = py;
    return 1;
}

static void onFrame(MTDeviceRef device, const MTTouch *touches, int32_t count,
                    double timestamp, int32_t frame) {
    (void)timestamp;
    (void)frame;
    int32_t contactID = 0;
    float x = 0, y = 0;
    int32_t active = readFrame(touches, count, &contactID, &x, &y);

    // Held during the callback so that TEVStop can wait for it to finish.
    pthread_mutex_lock(&deliveryLock);
    if (session.callback && session.device == device) {
        insideCallback = true;
        session.callback(active, contactID, x, y, session.context);
        insideCallback = false;
    }
    pthread_mutex_unlock(&deliveryLock);
}

// Call with lifecycleLock held.
static const char *loadFramework(void) {
    static bool loaded;
    if (loaded) return NULL;

    // Never unloaded: the framework owns threads that may outlive a session.
    void *lib = dlopen("/System/Library/PrivateFrameworks/"
                       "MultitouchSupport.framework/MultitouchSupport",
                       RTLD_LAZY | RTLD_LOCAL);
    if (!lib) return "Could not load Apple's MultitouchSupport framework.";

#define LOAD(field, name) \
    if (!(mt.field = (__typeof__(mt.field))dlsym(lib, name))) \
        return "This macOS version's MultitouchSupport lacks " name "."
    LOAD(createList, "MTDeviceCreateList");
    LOAD(createDefault, "MTDeviceCreateDefault");
    LOAD(isBuiltIn, "MTDeviceIsBuiltIn");
    LOAD(registerCallback, "MTRegisterContactFrameCallback");
    LOAD(unregisterCallback, "MTUnregisterContactFrameCallback");
    LOAD(start, "MTDeviceStart");
    LOAD(stop, "MTDeviceStop");
#undef LOAD
#define LOAD_OPTIONAL(field, name) mt.field = (__typeof__(mt.field))dlsym(lib, name)
    LOAD_OPTIONAL(getDeviceID, "MTDeviceGetDeviceID");
    LOAD_OPTIONAL(createActuator, "MTActuatorCreateFromDeviceID");
    LOAD_OPTIONAL(openActuator, "MTActuatorOpen");
    LOAD_OPTIONAL(closeActuator, "MTActuatorClose");
    LOAD_OPTIONAL(actuate, "MTActuatorActuate");
#undef LOAD_OPTIONAL

    loaded = true;
    return NULL;
}

// Prefers the default device, which can be an external trackpad. Returns a
// retained device, or NULL. Devices are CF objects: MTDeviceRelease only calls
// CFRelease.
static MTDeviceRef copyBuiltInDevice(void) {
    MTDeviceRef device = mt.createDefault();
    if (device && mt.isBuiltIn(device)) return device;
    if (device) CFRelease(device);

    device = NULL;
    CFArrayRef list = mt.createList();
    if (!list) return NULL;
    for (CFIndex i = 0; i < CFArrayGetCount(list) && !device; i++) {
        MTDeviceRef candidate = CFArrayGetValueAtIndex(list, i);
        if (mt.isBuiltIn(candidate)) device = CFRetain(candidate);
    }
    CFRelease(list);
    return device;
}

// Call with lifecycleLock held.
static void openTicks(void) {
    uint64_t deviceID = 0;
    if (!mt.getDeviceID || !mt.createActuator || !mt.openActuator || !mt.closeActuator || !mt.actuate) return;
    if (mt.getDeviceID(openDevice, &deviceID) != 0) return;
    actuator = mt.createActuator(deviceID);
    if (actuator && mt.openActuator(actuator) != 0) {
        CFRelease(actuator);
        actuator = NULL;
    }
}

// Call with lifecycleLock held, and not from the callback.
static void closeDevice(void) {
    setSession(NULL, NULL, NULL);
    if (actuator) {
        mt.closeActuator(actuator);
        CFRelease(actuator);
        actuator = NULL;
    }
    if (!openDevice) return;
    mt.stop(openDevice);
    mt.unregisterCallback(openDevice, onFrame);
    CFRelease(openDevice);
    openDevice = NULL;
}

// Call with lifecycleLock held.
static const char *startLocked(TEVFrameCallback callback, void *context) {
    pthread_mutex_lock(&deliveryLock);
    bool running = session.callback != NULL;
    pthread_mutex_unlock(&deliveryLock);
    if (running) return "Trackpad input is already running.";
    closeDevice();  // Finishes a TEVStop made from inside the callback.

    const char *error = loadFramework();
    if (error) return error;

    MTDeviceRef device = copyBuiltInDevice();
    if (!device) return "No built-in trackpad was found.";
    if (!mt.registerCallback(device, onFrame)) {
        CFRelease(device);
        return "Could not register for trackpad frames.";
    }

    openDevice = device;
    setSession(device, callback, context);
    // Mode 0 is the plain mode: the framework runs its own callback thread.
    if (mt.start(device, 0) != 0) {
        closeDevice();
        return "macOS refused to start the built-in trackpad input.";
    }
    openTicks();
    return NULL;
}

const char *TEVStart(TEVFrameCallback callback, void *context) {
    if (!callback) return "No trackpad callback was provided.";
    if (insideCallback) return "Trackpad input cannot be started from its own callback.";
    pthread_mutex_lock(&lifecycleLock);
    const char *error = startLocked(callback, context);
    pthread_mutex_unlock(&lifecycleLock);
    return error;
}

void TEVStop(void) {
    if (insideCallback) {
        // This thread already holds deliveryLock, and closing the device here
        // would tear it down underneath the framework's own stack frames.
        session.device = NULL;
        session.callback = NULL;
        session.context = NULL;
        return;
    }
    pthread_mutex_lock(&lifecycleLock);
    closeDevice();
    pthread_mutex_unlock(&lifecycleLock);
}

void TEVTick(int32_t click) {
    pthread_mutex_lock(&lifecycleLock);
    if (actuator) mt.actuate(actuator, click, 0, 0, 0);
    pthread_mutex_unlock(&lifecycleLock);
}
