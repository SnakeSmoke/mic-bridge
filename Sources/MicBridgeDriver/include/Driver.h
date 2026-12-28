#ifndef MIC_BRIDGE_DRIVER_H
#define MIC_BRIDGE_DRIVER_H

#include <CoreAudio/AudioServerPlugIn.h>

#define kMicBridgeDeviceUID "MicBridge_UID"

enum {
    /// Write-only CFData: 48 kHz mono 16-bit samples for the microphone.
    kMicBridgePropertyAudio = 'mbpc',
    /// Read-only CFDictionary: "gaps" and "skippedFrames" since recording started.
    kMicBridgePropertyStats = 'mbst',
};

/// Entry point named in the driver bundle's Info.plist.
void *_Nullable MicBridge_Create(CFAllocatorRef _Nullable allocator, CFUUIDRef _Nonnull type);

#endif
