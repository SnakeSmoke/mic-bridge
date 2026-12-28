// A Core Audio driver with one device: a 48 kHz mono microphone that plays back what `micbridge receive`
// hands it. Taking audio through a property, not an output stream, keeps it out of system audio captures
// such as Screen Sharing's, so the person speaking doesn't hear themselves.

#include "Driver.h"
#include "Timeline.h"

#include <mach/mach_time.h>
#include <os/lock.h>
#include <string.h>

enum { kPlugIn = kAudioObjectPlugInObject, kDevice = 2, kStream = 3 };

static const Float64 kSampleRate = 48000;
static const UInt32 kPeriod = 16384;
static const int64_t kTargetFrames = 4800;
static const int64_t kLimitFrames = 19200;

static os_unfair_lock gLock = OS_UNFAIR_LOCK_INIT;
static MBTimeline gTimeline;
static UInt32 gRunning;
static UInt64 gAnchor;
static Float64 gTicksPerFrame;

static AudioServerPlugInDriverInterface gInterface;
static AudioServerPlugInDriverInterface *gInterfacePointer = &gInterface;

#pragma mark - Properties

static AudioStreamBasicDescription format(void) {
    return (AudioStreamBasicDescription){
        .mSampleRate = kSampleRate, .mFormatID = kAudioFormatLinearPCM,
        .mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagsNativeEndian | kAudioFormatFlagIsPacked,
        .mBytesPerPacket = 4, .mFramesPerPacket = 1, .mBytesPerFrame = 4,
        .mChannelsPerFrame = 1, .mBitsPerChannel = 32,
    };
}

/// Large enough for every property value below.
typedef union {
    UInt32 words[32];
    Float64 rate;
    CFTypeRef object;
    AudioValueRange range;
    AudioStreamBasicDescription format;
    AudioStreamRangedDescription rangedFormat;
    AudioServerPlugInCustomPropertyInfo custom[2];
} Value;

typedef struct {
    bool known;
    UInt32 size;
    Value value;
} Property;

#define PROPERTY(field, ...) \
    (Property) { .known = true, .size = sizeof(((Value *)0)->field), .value.field = __VA_ARGS__ }

static Property word(UInt32 value) {
    return (Property){.known = true, .size = sizeof value, .value.words = {value}};
}

static Property nothing(void) { return (Property){.known = true}; }

static Property text(CFStringRef value) { return PROPERTY(object, value); }

static Property plugInProperty(AudioObjectPropertySelector selector) {
    switch (selector) {
        case kAudioObjectPropertyBaseClass: return word(kAudioObjectClassID);
        case kAudioObjectPropertyClass: return word(kAudioPlugInClassID);
        case kAudioObjectPropertyOwner: return word(kAudioObjectUnknown);
        case kAudioObjectPropertyManufacturer: return text(CFSTR("Mic Bridge"));
        case kAudioObjectPropertyOwnedObjects:
        case kAudioPlugInPropertyDeviceList:
        case kAudioPlugInPropertyTranslateUIDToDevice: return word(kDevice);
        case kAudioPlugInPropertyResourceBundle: return text(CFSTR(""));
        default: return (Property){0};
    }
}

static Property deviceProperty(AudioObjectPropertySelector selector, AudioObjectPropertyScope scope) {
    const bool isOutput = scope == kAudioObjectPropertyScopeOutput;
    switch (selector) {
        case kAudioObjectPropertyBaseClass: return word(kAudioObjectClassID);
        case kAudioObjectPropertyClass: return word(kAudioDeviceClassID);
        case kAudioObjectPropertyOwner: return word(kPlugIn);
        case kAudioObjectPropertyName: return text(CFSTR("Mic Bridge"));
        case kAudioObjectPropertyManufacturer: return text(CFSTR("Mic Bridge"));
        case kAudioDevicePropertyDeviceUID: return text(CFSTR(kMicBridgeDeviceUID));
        case kAudioDevicePropertyModelUID: return text(CFSTR("MicBridge_Model"));
        case kAudioDevicePropertyTransportType: return word(kAudioDeviceTransportTypeVirtual);
        case kAudioDevicePropertyRelatedDevices: return word(kDevice);
        case kAudioDevicePropertyClockDomain: return word(0);
        case kAudioDevicePropertyDeviceIsAlive: return word(1);
        case kAudioDevicePropertyDeviceCanBeDefaultDevice: return word(isOutput ? 0 : 1);
        case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice: return word(0);
        case kAudioDevicePropertyLatency: return word(0);
        case kAudioDevicePropertySafetyOffset: return word(0);
        case kAudioDevicePropertyIsHidden: return word(0);
        case kAudioDevicePropertyZeroTimeStampPeriod: return word(kPeriod);
        case kAudioObjectPropertyControlList: return nothing();
        case kAudioObjectPropertyOwnedObjects:
        case kAudioDevicePropertyStreams: return isOutput ? nothing() : word(kStream);
        case kAudioDevicePropertyNominalSampleRate: return PROPERTY(rate, kSampleRate);
        case kAudioDevicePropertyAvailableNominalSampleRates:
            return PROPERTY(range, {kSampleRate, kSampleRate});
        case kAudioObjectPropertyCustomPropertyInfoList:
            return PROPERTY(custom, {
                {kMicBridgePropertyAudio, kAudioServerPlugInCustomPropertyDataTypeCFPropertyList, 0},
                {kMicBridgePropertyStats, kAudioServerPlugInCustomPropertyDataTypeCFPropertyList, 0},
            });
        case kMicBridgePropertyAudio:
        case kMicBridgePropertyStats: return PROPERTY(object, NULL);
        case kAudioDevicePropertyDeviceIsRunning: {
            os_unfair_lock_lock(&gLock);
            const UInt32 running = gRunning > 0;
            os_unfair_lock_unlock(&gLock);
            return word(running);
        }
        default: return (Property){0};
    }
}

static Property streamProperty(AudioObjectPropertySelector selector) {
    switch (selector) {
        case kAudioObjectPropertyBaseClass: return word(kAudioObjectClassID);
        case kAudioObjectPropertyClass: return word(kAudioStreamClassID);
        case kAudioObjectPropertyOwner: return word(kDevice);
        case kAudioObjectPropertyOwnedObjects: return nothing();
        case kAudioStreamPropertyIsActive: return word(1);
        case kAudioStreamPropertyDirection: return word(1);
        case kAudioStreamPropertyTerminalType: return word(kAudioStreamTerminalTypeMicrophone);
        case kAudioStreamPropertyStartingChannel: return word(1);
        case kAudioStreamPropertyLatency: return word(0);
        case kAudioStreamPropertyVirtualFormat:
        case kAudioStreamPropertyPhysicalFormat: return PROPERTY(format, format());
        case kAudioStreamPropertyAvailableVirtualFormats:
        case kAudioStreamPropertyAvailablePhysicalFormats:
            return PROPERTY(rangedFormat, {format(), {kSampleRate, kSampleRate}});
        default: return (Property){0};
    }
}

static Property property(AudioObjectID object, const AudioObjectPropertyAddress *address) {
    switch (object) {
        case kPlugIn: return plugInProperty(address->mSelector);
        case kDevice: return deviceProperty(address->mSelector, address->mScope);
        case kStream: return streamProperty(address->mSelector);
        default: return (Property){0};
    }
}

static CFDictionaryRef copyStats(void) {
    os_unfair_lock_lock(&gLock);
    const SInt64 counts[] = {(SInt64)gTimeline.gaps, (SInt64)gTimeline.skippedFrames};
    os_unfair_lock_unlock(&gLock);
    const void *keys[] = {CFSTR("gaps"), CFSTR("skippedFrames")};
    const void *values[] = {CFNumberCreate(NULL, kCFNumberSInt64Type, &counts[0]),
                            CFNumberCreate(NULL, kCFNumberSInt64Type, &counts[1])};
    CFDictionaryRef stats = CFDictionaryCreate(
        NULL, keys, values, 2, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFRelease(values[0]);
    CFRelease(values[1]);
    return stats;
}

static Boolean HasProperty(AudioServerPlugInDriverRef driver, AudioObjectID object, pid_t client,
                           const AudioObjectPropertyAddress *address) {
    return property(object, address).known;
}

static OSStatus IsPropertySettable(AudioServerPlugInDriverRef driver, AudioObjectID object, pid_t client,
                                   const AudioObjectPropertyAddress *address, Boolean *settable) {
    if (!property(object, address).known) return kAudioHardwareUnknownPropertyError;
    *settable = object == kDevice && address->mSelector == kMicBridgePropertyAudio;
    return noErr;
}

static OSStatus GetPropertyDataSize(AudioServerPlugInDriverRef driver, AudioObjectID object, pid_t client,
                                    const AudioObjectPropertyAddress *address, UInt32 qualifierSize,
                                    const void *qualifier, UInt32 *size) {
    const Property found = property(object, address);
    if (!found.known) return kAudioHardwareUnknownPropertyError;
    *size = found.size;
    return noErr;
}

static OSStatus GetPropertyData(AudioServerPlugInDriverRef driver, AudioObjectID object, pid_t client,
                                const AudioObjectPropertyAddress *address, UInt32 qualifierSize,
                                const void *qualifier, UInt32 capacity, UInt32 *size, void *data) {
    Property found = property(object, address);
    if (!found.known) return kAudioHardwareUnknownPropertyError;
    // Callers may ask for only the first items of a list; everything else has to fit.
    const bool isList = address->mSelector == kAudioObjectPropertyCustomPropertyInfoList;
    if (capacity < found.size && !isList) {
        if (capacity > 0) return kAudioHardwareBadPropertySizeError;
        found.size = 0;
    }
    if (isList && capacity < found.size) {
        found.size = capacity - capacity % sizeof(AudioServerPlugInCustomPropertyInfo);
    }
    if (object == kPlugIn && address->mSelector == kAudioPlugInPropertyTranslateUIDToDevice) {
        if (qualifierSize != sizeof(CFStringRef) || qualifier == NULL) return kAudioHardwareBadPropertySizeError;
        const CFStringRef uid = *(const CFStringRef *)qualifier;
        if (!CFEqual(uid, CFSTR(kMicBridgeDeviceUID))) found.value.words[0] = kAudioObjectUnknown;
    }
    if (object == kDevice && found.size > 0 && address->mSelector == kMicBridgePropertyStats) {
        found.value.object = copyStats();
    }
    memcpy(data, &found.value, found.size);
    *size = found.size;
    return noErr;
}

#pragma mark - Audio

static int64_t currentFrame(void) { return (int64_t)((mach_absolute_time() - gAnchor) / gTicksPerFrame); }

static OSStatus SetPropertyData(AudioServerPlugInDriverRef driver, AudioObjectID object, pid_t client,
                                const AudioObjectPropertyAddress *address, UInt32 qualifierSize,
                                const void *qualifier, UInt32 size, const void *data) {
    if (!property(object, address).known) return kAudioHardwareUnknownPropertyError;
    if (object != kDevice || address->mSelector != kMicBridgePropertyAudio) {
        return kAudioHardwareUnsupportedOperationError;
    }
    if (size != sizeof(CFTypeRef)) return kAudioHardwareBadPropertySizeError;
    const CFTypeRef audio = *(const CFTypeRef *)data;
    if (audio == NULL || CFGetTypeID(audio) != CFDataGetTypeID()) return kAudioHardwareIllegalOperationError;

    os_unfair_lock_lock(&gLock);
    if (gRunning > 0) {
        MBTimelineWrite(&gTimeline, currentFrame(), (const int16_t *)CFDataGetBytePtr(audio),
                        CFDataGetLength(audio) / sizeof(int16_t));
    }
    os_unfair_lock_unlock(&gLock);
    return noErr;
}

static OSStatus StartIO(AudioServerPlugInDriverRef driver, AudioObjectID device, UInt32 client) {
    if (device != kDevice) return kAudioHardwareBadObjectError;
    os_unfair_lock_lock(&gLock);
    if (gRunning++ == 0) {
        gAnchor = mach_absolute_time();
        MBTimelineReset(&gTimeline, kTargetFrames, kLimitFrames);
    }
    os_unfair_lock_unlock(&gLock);
    return noErr;
}

static OSStatus StopIO(AudioServerPlugInDriverRef driver, AudioObjectID device, UInt32 client) {
    if (device != kDevice) return kAudioHardwareBadObjectError;
    os_unfair_lock_lock(&gLock);
    if (gRunning > 0) gRunning--;
    os_unfair_lock_unlock(&gLock);
    return noErr;
}

static OSStatus GetZeroTimeStamp(AudioServerPlugInDriverRef driver, AudioObjectID device, UInt32 client,
                                 Float64 *sampleTime, UInt64 *hostTime, UInt64 *seed) {
    if (device != kDevice) return kAudioHardwareBadObjectError;
    os_unfair_lock_lock(&gLock);
    const int64_t frame = currentFrame() / kPeriod * kPeriod;
    *sampleTime = frame;
    *hostTime = gAnchor + (UInt64)(frame * gTicksPerFrame);
    *seed = 1;
    os_unfair_lock_unlock(&gLock);
    return noErr;
}

static OSStatus WillDoIOOperation(AudioServerPlugInDriverRef driver, AudioObjectID device, UInt32 client,
                                  UInt32 operation, Boolean *willDo, Boolean *inPlace) {
    *willDo = operation == kAudioServerPlugInIOOperationReadInput;
    *inPlace = true;
    return noErr;
}

static OSStatus IOOperationBoundary(AudioServerPlugInDriverRef driver, AudioObjectID device, UInt32 client,
                                    UInt32 operation, UInt32 frames, const AudioServerPlugInIOCycleInfo *cycle) {
    return noErr;
}

static OSStatus DoIOOperation(AudioServerPlugInDriverRef driver, AudioObjectID device, AudioObjectID stream,
                              UInt32 client, UInt32 operation, UInt32 frames,
                              const AudioServerPlugInIOCycleInfo *cycle, void *mainBuffer, void *secondaryBuffer) {
    if (operation == kAudioServerPlugInIOOperationReadInput) {
        os_unfair_lock_lock(&gLock);
        MBTimelineRead(&gTimeline, (int64_t)cycle->mInputTime.mSampleTime, mainBuffer, frames);
        os_unfair_lock_unlock(&gLock);
    }
    return noErr;
}

#pragma mark - Plug-in

static HRESULT QueryInterface(void *driver, REFIID uuidBytes, LPVOID *interface) {
    CFUUIDRef requested = CFUUIDCreateFromUUIDBytes(NULL, uuidBytes);
    const bool supported = CFEqual(requested, IUnknownUUID) || CFEqual(requested, kAudioServerPlugInDriverInterfaceUUID);
    CFRelease(requested);
    *interface = supported ? &gInterfacePointer : NULL;
    return supported ? S_OK : E_NOINTERFACE;
}

// The driver lives as long as its process, so references aren't counted.
static ULONG Retain(void *driver) { return 1; }
static ULONG Release(void *driver) { return 1; }

static OSStatus Initialize(AudioServerPlugInDriverRef driver, AudioServerPlugInHostRef host) { return noErr; }

static OSStatus CreateDevice(AudioServerPlugInDriverRef driver, CFDictionaryRef description,
                             const AudioServerPlugInClientInfo *client, AudioObjectID *device) {
    return kAudioHardwareUnsupportedOperationError;
}

static OSStatus DestroyDevice(AudioServerPlugInDriverRef driver, AudioObjectID device) {
    return kAudioHardwareUnsupportedOperationError;
}

static OSStatus DeviceClientChanged(AudioServerPlugInDriverRef driver, AudioObjectID device,
                                    const AudioServerPlugInClientInfo *client) {
    return noErr;
}

static OSStatus ConfigurationChange(AudioServerPlugInDriverRef driver, AudioObjectID device, UInt64 action,
                                    void *info) {
    return noErr;
}

static AudioServerPlugInDriverInterface gInterface = {
    .QueryInterface = QueryInterface,
    .AddRef = Retain,
    .Release = Release,
    .Initialize = Initialize,
    .CreateDevice = CreateDevice,
    .DestroyDevice = DestroyDevice,
    .AddDeviceClient = DeviceClientChanged,
    .RemoveDeviceClient = DeviceClientChanged,
    .PerformDeviceConfigurationChange = ConfigurationChange,
    .AbortDeviceConfigurationChange = ConfigurationChange,
    .HasProperty = HasProperty,
    .IsPropertySettable = IsPropertySettable,
    .GetPropertyDataSize = GetPropertyDataSize,
    .GetPropertyData = GetPropertyData,
    .SetPropertyData = SetPropertyData,
    .StartIO = StartIO,
    .StopIO = StopIO,
    .GetZeroTimeStamp = GetZeroTimeStamp,
    .WillDoIOOperation = WillDoIOOperation,
    .BeginIOOperation = IOOperationBoundary,
    .DoIOOperation = DoIOOperation,
    .EndIOOperation = IOOperationBoundary,
};

void *MicBridge_Create(CFAllocatorRef allocator, CFUUIDRef type) {
    if (!CFEqual(type, kAudioServerPlugInTypeUUID)) return NULL;
    mach_timebase_info_data_t timebase;
    mach_timebase_info(&timebase);
    gTicksPerFrame = 1e9 / kSampleRate * timebase.denom / timebase.numer;
    return &gInterfacePointer;
}
